import Foundation
import Models
import AVFoundation
import CoreGraphics
import QuartzCore
import CoreImage
import ImageIO
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif

/// 익스포트 진행 중 외부로 흘려보내는 이벤트.
public typealias ExportEvent = FilmExportEvent

public enum ExportError: LocalizedError {
    case noVideoClips
    case unavailableClip(number: Int)
    case sessionSetupFailed
    case trackCreationFailed
    case unexpectedOutputSize
    case unexpectedAudio
    case exportFailed(String)

    public var errorDescription: String? {
        switch self {
        case .noVideoClips:
            return String(localized: "합성 가능한 영상이 없어요. 영상 또는 Live Photo를 골라주세요.", bundle: AppLocalization.bundle, locale: AppLocalization.locale)
        case .unavailableClip(let number):
            return String(localized: "\(number)번째 클립을 불러올 수 없어요. 편집으로 돌아가 이 클립을 삭제하거나 원본을 다시 선택해 주세요.", bundle: AppLocalization.bundle, locale: AppLocalization.locale)
        case .sessionSetupFailed:
            return String(localized: "내보내기 세션을 준비하지 못했어요.", bundle: AppLocalization.bundle, locale: AppLocalization.locale)
        case .trackCreationFailed:
            return String(localized: "비디오 트랙을 만들 수 없어요.", bundle: AppLocalization.bundle, locale: AppLocalization.locale)
        case .unexpectedOutputSize:
            return String(localized: "선택한 해상도로 저장하지 못했어요.", bundle: AppLocalization.bundle, locale: AppLocalization.locale)
        case .unexpectedAudio:
            return String(localized: "선택한 소리 설정으로 저장하지 못했어요. 다시 시도해 주세요.", bundle: AppLocalization.bundle, locale: AppLocalization.locale)
        case .exportFailed(let msg):
            return String(localized: "저장 중 문제가 생겼어요: \(msg)", bundle: AppLocalization.bundle, locale: AppLocalization.locale)
        }
    }
}

public typealias CompositionServicing = FilmComposing

public extension CompositionServicing {
    /// 사용자 라벨 없는 호출 → 빈 라벨(현행 동작).
    func export(clips: [Clip], rotations: [Clip.ID: ClipRotation]) -> AsyncStream<ExportEvent> {
        export(clips: clips, rotations: rotations, transforms: [:], clipLabels: [:])
    }
    /// 회전 없는 호출.
    func export(clips: [Clip]) -> AsyncStream<ExportEvent> {
        export(clips: clips, rotations: [:], transforms: [:], clipLabels: [:])
    }
}

/// AVFoundation 기반 실 구현체. PhotosPicker에서 받아온 videoURL들을 이어 붙여 mp4로 내보낸다.
public actor AVFoundationCompositionService: CompositionServicing {
    public init() {}

    /// 첫 클립의 트림 시작점에 본편과 같은 구도·문자·가사를 적용한다. 영상 파일은 만들지 않는다.
    public func firstFrame(
        clip: Clip,
        rotations: [Clip.ID: ClipRotation],
        transforms: [Clip.ID: ClipTransform],
        clipLabels: [Clip.ID: ClipLabel],
        lyrics: FilmLyrics?,
        aspect: FilmOutputAspect,
        grade: FilmGrade = FilmGrade(),
        stamp: FilmStamp = .dateAndTime
    ) async -> Data? {
        // 첫 화면을 그릴 때는 음성 트랙을 읽지 않는다.
        let output = FilmVideoOutput(resolution: .hd, aspect: aspect, grade: grade, stamp: stamp, audio: .muted)
        guard let built = try? await buildComposition(clips: [clip], rotations: rotations, transforms: transforms,
                                                     clipLabels: clipLabels, lyrics: lyrics, output: output),
              !Task.isCancelled else { return nil }
        return await FirstFrameDecoder(built).jpeg()
    }

    /// actor 메서드인데 `nonisolated` — actor 잠금을
    /// 기다리지 않고 즉시 실행된다. "이벤트가 흘러나올 통로(AsyncStream)"만 곧바로 만들어
    /// 돌려주고, 실제 무거운 작업은 그 안쪽 Task에서 비동기로 시작한다.
    public nonisolated func export(
        clips: [Clip],                          // 이어붙일 클립들(이미 촬영순 정렬)
        rotations: [Clip.ID: ClipRotation],     // 클립별 사용자 회전(없으면 0°)
        transforms: [Clip.ID: ClipTransform],   // 클립별 확대·이동(없으면 .fill = 센터 크롭)
        clipLabels: [Clip.ID: ClipLabel],       // 클립별 사용자 자막
        lyrics: FilmLyrics? = nil,
        output: FilmVideoOutput
    ) -> AsyncStream<ExportEvent> {             // 반환값 = 이벤트가 흘러나오는 통로
        AsyncStream { continuation in
            // continuation = 이 통로에 이벤트를 밀어 넣는 손잡이.
            // 스트림만 보관하는 호출자도 반드시 완료 또는 실패를 받도록 작업이 서비스를 소유한다.
            let task = Task {
                await self.run(clips: clips, rotations: rotations, transforms: transforms, clipLabels: clipLabels,
                               lyrics: lyrics, output: output, continuation: continuation)
            }
            // 구독자가 통로를 버리면(화면 이탈 등) 굽기 Task도 취소된다.
            // 안 보이는 영상을 계속 굽느라 배터리·발열을 낭비하지 않기 위함.
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Pipeline

    /// 전체 파이프라인을 지휘하는 곳. 재료 준비 → 세션 준비 → 진행률 폴링 →
    /// 굽기 → 이벤트 발행 → 에러 처리까지 한 흐름으로 진행한다.
    private func run(
        clips: [Clip],
        rotations: [Clip.ID: ClipRotation],
        transforms: [Clip.ID: ClipTransform],
        clipLabels: [Clip.ID: ClipLabel],
        lyrics: FilmLyrics?,
        output: FilmVideoOutput,
        continuation: AsyncStream<ExportEvent>.Continuation
    ) async {
        do {
            // [1·2·3단계] 트랙 잇기 + 클립별 변환·라벨 instruction 만들기.
            let built = try await buildComposition(clips: clips, rotations: rotations, transforms: transforms,
                                                   clipLabels: clipLabels, lyrics: lyrics, output: output)
            try Task.checkCancellation()
            let outputURL = Self.makeOutputURL()                // 임시폴더/chalNa-<UUID>.mp4
            var keepsOutput = false
            defer {
                if !keepsOutput { try? FileManager.default.removeItem(at: outputURL) }
            }

            // [5단계] 굽는 기계 준비 — 최고 화질 프리셋.
            guard let session = AVAssetExportSession(
                asset: built.composition,
                presetName: AVAssetExportPresetHighestQuality
            ) else {
                throw ExportError.sessionSetupFailed
            }
            session.shouldOptimizeForNetworkUse = true          // 재생 시작 빠르게(moov atom 앞으로).
            session.videoComposition = built.videoComposition   // 우리 플레이팅 방법(커스텀 컴포지터)을 등록.
            if let track = built.audioTrack, output.audio != .original {
                // 모든 클립을 잇는 단일 트랙에 일정한 선형 배율을 적용한다.
                let parameters = AVMutableAudioMixInputParameters(track: track)
                parameters.setVolume(output.audio.gain, at: .zero)
                let mix = AVMutableAudioMix()
                mix.inputParameters = [parameters]
                session.audioMix = mix
            }

            // 진행률 관찰은 별도 Task로 동시 진행 — 0.15초마다 session.progress 를 폴링.
            let progressTask = Task { [session] in
                while !Task.isCancelled {
                    let progress = Double(session.progress)
                    if progress.isFinite {
                        // 0.99로 캡 — "다 됐다"고 먼저 말해놓고 파일이 아직 없는 상태를 막는다.
                        continuation.yield(.progress(min(max(progress, 0), 0.99)))
                    }
                    try? await Task.sleep(nanoseconds: 150_000_000)   // 150ms
                }
            }

            do {
                defer { progressTask.cancel() }
                try await session.export(to: outputURL, as: .mp4)     // iOS 18 async 굽기.
            } catch {
                throw ExportError.exportFailed(error.localizedDescription)
            }

            let movie = AVURLAsset(url: outputURL)
            let videoTracks = try await movie.loadTracks(withMediaType: .video)
            guard let videoTrack = videoTracks.first,
                  try await videoTrack.load(.naturalSize) == output.resolution.outputSize(for: output.aspect) else {
                throw ExportError.unexpectedOutputSize
            }
            // 무음 요청에서 대화가 남거나 요청한 소리가 누락된 파일은 전달하지 않는다.
            let audioTracks = try await movie.loadTracks(withMediaType: .audio)
            let expectsAudio = output.audio != .muted && built.audioTrack != nil
            guard audioTracks.count == (expectsAudio ? 1 : 0) else { throw ExportError.unexpectedAudio }
            if let track = audioTracks.first {
                let range = try await track.load(.timeRange)
                guard range.duration.isNumeric, range.duration > .zero else { throw ExportError.unexpectedAudio }
            }
            try Task.checkCancellation()
            keepsOutput = true
            continuation.yield(.progress(1.0))          // 진짜 끝났을 때만 100%.
            continuation.yield(.completed(outputURL))   // 완성 파일 위치 전달.
        } catch let err as ExportError {
            // 도메인 에러든 그 외 에러든, 사용자에겐 한국어 메시지 하나(.failed)로만 수렴시킨다.
            continuation.yield(.failed(err.errorDescription ?? String(localized: "알 수 없는 오류", bundle: AppLocalization.bundle, locale: AppLocalization.locale)))
        } catch {
            continuation.yield(.failed(error.localizedDescription))
        }
        continuation.finish()   // 성공이든 실패든 마지막엔 반드시 통로를 닫는다.
    }

    // MARK: - Build

    private struct BuiltComposition {
        let composition: AVMutableComposition
        let videoComposition: AVMutableVideoComposition
        let audioTrack: AVMutableCompositionTrack?
    }

    /// 요청별 생성기의 설정은 초기화 시 고정하고, 취소만 다른 스레드에서 허용한다.
    private struct FirstFrameDecoder: @unchecked Sendable {
        private let generator: AVAssetImageGenerator

        init(_ built: BuiltComposition) {
            generator = AVAssetImageGenerator(asset: built.composition)
            generator.videoComposition = built.videoComposition
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
        }

        func jpeg() async -> Data? {
            await withTaskCancellationHandler {
                guard !Task.isCancelled, let frame = try? await generator.image(at: .zero).image,
                      !Task.isCancelled else { return nil }
                let data = NSMutableData()
                guard let destination = CGImageDestinationCreateWithData(
                    data, UTType.jpeg.identifier as CFString, 1, nil
                ) else { return nil }
                let options = [kCGImageDestinationLossyCompressionQuality as String: 0.86] as CFDictionary
                CGImageDestinationAddImage(destination, frame, options)
                guard CGImageDestinationFinalize(destination), !Task.isCancelled else { return nil }
                return data as Data
            } onCancel: {
                generator.cancelAllCGImageGeneration()
            }
        }
    }

    /// [1·2·3단계] 클립을 한 트랙에 시간순으로 이어 붙이며(1단계), 클립마다 배치 변환
    /// (센터 크롭, 2단계)과 라벨 도장(3단계)을 준비하고, 우리만의 VideoComposition을 조립한다.
    private func buildComposition(
        clips: [Clip],
        rotations: [Clip.ID: ClipRotation],
        transforms: [Clip.ID: ClipTransform],
        clipLabels: [Clip.ID: ClipLabel],
        lyrics: FilmLyrics?,
        output: FilmVideoOutput
    ) async throws -> BuiltComposition {
        guard !clips.isEmpty else { throw ExportError.noVideoClips }
        let renderSize = output.resolution.renderSize
        // [1단계] 빈 필름 릴 + 비디오 트랙 1줄.
        let composition = AVMutableComposition()
        guard let compVideoTrack = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw ExportError.trackCreationFailed
        }
        var compAudioTrack: AVMutableCompositionTrack?   // 오디오는 첫 소리를 만날 때 lazy 생성.

        // 2) 시간순으로 트랙을 채우면서 클립별 layerInstruction 누적.
        //    cursor = "지금까지 채운 시간"(빨래집게). 클립 하나 붙일 때마다 그 길이만큼 전진.
        var cursor = CMTime.zero
        var layerInstructions: [(timeRange: CMTimeRange, transform: CGAffineTransform, capturedAt: Date, stamp: FilmStamp, clipID: Clip.ID)] = []

        let frameDuration = CMTime(value: 1, timescale: FilmVideoOutput.framesPerSecond)
        for (index, clip) in clips.enumerated() {
            try Task.checkCancellation()
            // 한 장면이라도 빠지면 이후 가사 시점과 보관할 필름 길이가 모두 어긋난다.
            let unavailable = ExportError.unavailableClip(number: index + 1)
            guard let videoURL = clip.videoURL, videoURL.isFileURL else { throw unavailable }
            let asset = AVURLAsset(url: videoURL, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            guard let assetVideoTrack = (try? await asset.loadTracks(withMediaType: .video))?.first,
                  let assetDuration = try? await asset.load(.duration),
                  let trackRange = try? await assetVideoTrack.load(.timeRange),
                  let videoRange = Clip.playableVideoRange(fileDuration: assetDuration, trackRange: trackRange)
            else { throw unavailable }

            // 편집 구간에 소스 시작점을 한 번만 적용한다. 트랙과 일치하는 양 끝은 원래 유리수를 보존한다.
            let fileRange = clip.fileTrimRange
            let scale = max(60_000, assetDuration.timescale, trackRange.duration.timescale)
            let start = fileRange.lowerBound == videoRange.start.seconds ? videoRange.start
                : CMTime(seconds: fileRange.lowerBound, preferredTimescale: scale)
            let end = fileRange.upperBound == videoRange.end.seconds ? videoRange.end
                : CMTime(seconds: fileRange.upperBound, preferredTimescale: scale)
            guard start.isNumeric, end.isNumeric, start < min(end, assetDuration) else { throw unavailable }
            let requested = CMTimeRange(start: start, end: min(end, assetDuration))
            let timeRange = CMTimeRangeGetIntersection(requested, otherRange: videoRange)
            let clipDuration = timeRange.duration
            // 오디오 끝점과 비디오 끝점의 한 프레임 이내 차이는 허용한다.
            // 원본 길이 미상일 때의 3초는 편집기의 임시값이므로 실제 영상 길이에 맞춘다.
            guard clipDuration.isNumeric, clipDuration > .zero,
                  clip.sourceDuration == 0 || (end - start) - clipDuration <= frameDuration
            else { throw unavailable }

            do {
                try compVideoTrack.insertTimeRange(timeRange, of: assetVideoTrack, at: cursor)
                if output.audio != .muted, let source = try await asset.loadTracks(withMediaType: .audio).first {
                    let available = try await source.load(.timeRange)
                    guard available.start.isNumeric, available.duration.isNumeric, available.duration >= .zero
                    else { throw unavailable }
                    // 소리가 늦게 시작하거나 일찍 끝나면 빈 구간을 보존한다.
                    let lower = max(timeRange.start, available.start)
                    let upper = min(timeRange.end, available.end)
                    if lower < upper {
                        guard let track = compAudioTrack ?? composition.addMutableTrack(
                            withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid
                        ) else { throw unavailable }
                        let audible = CMTimeRange(start: lower, end: upper)
                        try track.insertTimeRange(audible, of: source, at: cursor + (lower - timeRange.start))
                        compAudioTrack = track
                    }
                }
            } catch {
                // 트랙 자체가 없는 클립은 허용하고, 읽기나 삽입에 실패한 클립은 번호를 안내한다.
                try Task.checkCancellation()
                throw unavailable
            }

            // [2단계] 트랙 메타로 이 클립의 배치 변환 2개를 계산.
            // preferredTransform = 카메라가 남긴 "누운 영상 세우기" 회전 메모. 모든 크기 계산의 기준.
            let preferredTransform = (try? await assetVideoTrack.load(.preferredTransform)) ?? .identity
            let naturalSize = (try? await assetVideoTrack.load(.naturalSize)) ?? renderSize
            let userRotation = rotations[clip.id] ?? .r0

            // 전경: aspectFill(센터 크롭) + 사용자 확대·이동. 캔버스를 항상 꽉 덮는다.
            let transform = Self.transform(
                naturalSize: naturalSize,
                preferredTransform: preferredTransform,
                rotation: userRotation,
                renderSize: renderSize,
                framing: transforms[clip.id] ?? .fill
            )

            // 한 클립 구간의 합성 재료를 모아둔다(컴포지터가 나중에 읽음).
            let placedRange = CMTimeRange(start: cursor, duration: clipDuration)
            let stamp = clip.hasCaptureDate ? output.stamp : .hidden
            layerInstructions.append((placedRange, transform, clip.capturedAt, stamp, clip.id))

            cursor = CMTimeAdd(cursor, clipDuration)   // 집게를 오른쪽으로 전진.
        }

        // 구도·문자 위치는 9:16 편집 캔버스(renderSize) 기준이다.
        // 인코더의 출력 크기만 바꾸고 컴포지터에서 한 번에 완성한다.
        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = output.resolution.outputSize(for: output.aspect)
        videoComposition.frameDuration = frameDuration
        videoComposition.customVideoCompositorClass = ChalNaVideoCompositor.self  // 우리 플레이팅 담당을 끼운다.
        // 같은 "시각 문자열 + 날짜 문자열 + 자막" 조합은 완전히 같은 그림이다. 한 편의 vlog 는
        // 같은 분(分)에 찍힌 클립이 흔해서 이 캐시가 실제로 듣는다 — 그림 하나를 여러 instruction 이
        // 공유하면 그만큼 동시 생존 비트맵이 준다. 이 딕셔너리는 buildComposition 호출 범위에서만 산다.
        var overlayCache: [OverlayKey: (image: CGImage, origin: CGPoint)] = [:]

        videoComposition.instructions = layerInstructions.map { entry in
            // 클립별 라벨(시간/날짜/커스텀)을 정적 CGImage 로 미리 렌더해 컴포지터가 전경 위에 합성.
            // 라벨은 구간 내내 안 움직이므로 "도장"처럼 한 번만 그려 둔다.
            var overlay: (image: CGImage, origin: CGPoint)?
            #if canImport(UIKit)
            let clipLabel = clipLabels[entry.clipID] ?? .default
            let key = OverlayKey(capturedAt: entry.capturedAt, stamp: entry.stamp, label: clipLabel)
            if let cached = overlayCache[key] {
                overlay = cached
            } else {
                overlay = Self.renderLabelOverlayImage(renderSize: renderSize, key: key)
                overlayCache[key] = overlay
            }
            #endif
            // 한 클립 구간의 "합성 설명서"를 만들어 넘긴다(전경 변환·라벨).
            return ChalNaCompositionInstruction(
                timeRange: entry.timeRange,
                trackID: compVideoTrack.trackID,
                canvasSize: renderSize,
                grade: output.grade,
                foreground: entry.transform,
                overlayImage: overlay?.image,
                overlayOrigin: overlay?.origin ?? .zero,
                lyrics: lyrics
            )
        }

        return BuiltComposition(composition: composition, videoComposition: videoComposition, audioTrack: compAudioTrack)
    }

    // MARK: - Date label overlay

    // 로케일 해석과 시각/날짜 포매터는 `Models.LabelText` 가 갖는다 —
    // 미리보기(`AutoLabelsOverlay`)와 여기가 같은 문자열을 만들어야 WYSIWYG 가 맞는데,
    // 예전엔 양쪽에 그대로 복제해 두고 주석으로만 동기화하고 있었다.

    #if canImport(UIKit)
    /// 한 클립 구간의 라벨(시간/날짜/커스텀)을 `renderSize` 의 투명 CALayer 트리로 쌓아 정적 CGImage 로 렌더한다.
    ///
    /// 자동 촬영 정보를 숨기고 사용자 자막도 없으면 비트맵을 만들지 않는다.
    /// 가사는 별도 프레임 합성 단계에서 처리한다.
    ///
    /// 좌표계: 라벨 origin 들은 CoreAnimation y-UP(좌하단 원점)으로 계산된다. 이를 top-left 원점
    /// CGContext 로 렌더하면 상하가 뒤집히므로 `parentLayer.isGeometryFlipped = true` 로 보정한다
    /// → y-up 으로 계산한 TOP 라벨이 이미지 위쪽에 실제로 그려진다.
    /// `internal`(테스트 도달용) — `ClipLabelRotationTests` 가 이 비트맵을 픽셀로 검사해
    /// 회전 부호의 **시각 방향**을 잠근다(`isGeometryFlipped` 와 회전이 겹치는 지점).
    static func renderLabelOverlayImage(
        renderSize: CGSize,
        capturedAt: Date,
        clipLabel: ClipLabel,
        stamp: FilmStamp = .dateAndTime
    ) -> (image: CGImage, origin: CGPoint)? {
        let key = OverlayKey(capturedAt: capturedAt, stamp: stamp, label: clipLabel)
        return renderLabelOverlayImage(renderSize: renderSize, key: key)
    }

    private static func renderLabelOverlayImage(
        renderSize: CGSize, key: OverlayKey
    ) -> (image: CGImage, origin: CGPoint)? {
        let clipLabel = key.label
        guard key.date != nil || clipLabel.isVisible else { return nil }

        var layers: [CALayer] = []
        if let date = key.date {
            let minDim = min(renderSize.width, renderSize.height)
            let padding = CGSize(width: renderSize.width * LabelLayout.paddingFraction,
                                 height: renderSize.height * LabelLayout.paddingFraction)
            // 날짜를 먼저 우측 하단에 고정해 시각을 꺼도 날짜가 움직이지 않게 한다.
            let dateLayer = makeOverlayTextLayer(text: date, fontSize: minDim * LabelLayout.dateFontFraction) {
                LabelLayout.origin(renderSize: renderSize, textSize: $0, padding: padding)
            }
            layers.append(dateLayer)
            if let time = key.time {
                let timeLayer = makeOverlayTextLayer(text: time, fontSize: minDim * LabelLayout.timeFontFraction) {
                    LabelLayout.stackedOrigins(timeSize: $0, dateSize: dateLayer.frame.size,
                                               gap: minDim * LabelLayout.stackGapFraction,
                                               renderSize: renderSize, padding: padding).time
                }
                layers.append(timeLayer)
            }
        }
        // 크롭 계산용 y-up 사각형. 자동 라벨은 항등 변환이라 frame 이 곧 바운딩이지만,
        // 박스 자막은 회전이 걸릴 수 있어 `customLabelStampRect` 로 명시 계산한다.
        var yUpRects: [CGRect] = layers.map(\.frame)
        if clipLabel.isVisible {
            // 자막 앵커는 크롭 상태와 무관하게 항상 캔버스 전체 기준이다 — placedRect 를
            // 늘 origin .zero, size renderSize(캔버스 전체)로 넘기기 때문이다(자유 크롭으로
            // 전경이 캔버스보다 작아져도 앵커는 그대로 캔버스 코너에 고정된다).
            let placedRect = CGRect(origin: .zero, size: renderSize)
            layers += makeCustomLabelLayers(
                label: clipLabel, placedRect: placedRect, renderSize: renderSize
            )
            yUpRects.append(customLabelStampRect(
                label: clipLabel, placedRect: placedRect, renderSize: renderSize
            ))
        }

        // 라벨이 실제로 덮는 사각형만 렌더한다. 캔버스 전체(1080×1920 RGBA ≈ 8MB)를 클립마다
        // 만들면 instructions 가 그걸 전부 붙들고 있어 30클립 vlog 가 ≈240MB 를 export 내내 유지한다.
        // 코너 스탬프만 있는 일반적인 경우 이 박스는 ≈200×121 (≈97KB) 로 두 자릿수 배 작다.
        guard let cropRect = stampBounds(yUpRects: yUpRects, renderSize: renderSize) else { return nil }

        // 서브렉트를 새 캔버스로 삼아 레이어 좌표를 평행이동한다.
        // **컨텍스트를 translate 하면 안 된다** — `isGeometryFlipped` 의 뒤집기 기준이
        // 레이어 bounds 가 아니라 그리기 컨텍스트를 따라가면서 전체가 화면 밖으로 나간다
        // (실측: 서브렉트 컨텍스트 + CTM translate 조합은 완전히 빈 이미지를 만들었다).
        // 좌표를 옮기면 원본과 같은 코드 경로 위에서 캔버스만 작아진다.
        // 좌표를 옮길 때 **frame 을 대입하지 않는다** — 회전이 걸린 레이어에 frame 대입은
        // 동작이 정의되지 않는다. `position` 이동은 transform 과 무관하게 정의돼 있고,
        // 항등 변환에서는 frame 평행이동과 결과가 같다.
        let yUpBottom = renderSize.height - cropRect.maxY
        for layer in layers {
            layer.position = CGPoint(x: layer.position.x - cropRect.minX,
                                     y: layer.position.y - yUpBottom)
        }

        let parentLayer = CALayer()
        parentLayer.frame = CGRect(origin: .zero, size: cropRect.size)
        parentLayer.backgroundColor = UIColor.clear.cgColor
        layers.forEach { parentLayer.addSublayer($0) }

        // 라벨 origin 은 CoreAnimation y-UP(좌하단). `isGeometryFlipped = true` 로 하면
        // sublayer 좌표가 시각상 올바르게(상단=상단) 그려지면서 글자 자체는 뒤집히지 않는다.
        // → 결과 CGImage 는 "정상 방향(top-left)" 스크린샷. 이후 컴포지터가 전경과 동일하게 다룬다.
        parentLayer.isGeometryFlipped = true

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: cropRect.size, format: format)
        let uiImage = renderer.image { ctx in
            parentLayer.render(in: ctx.cgContext)
        }
        guard let cg = uiImage.cgImage else { return nil }
        return (cg, cropRect.origin)
    }

    /// 라벨이 최종 이미지에서 덮는 영역(**top-left 원점**, 그림자 여유 포함, 캔버스로 클램프).
    ///
    /// 입력은 **y-up(좌하단)** 사각형들이고 `isGeometryFlipped` 가 렌더 시점에 뒤집으므로,
    /// top-left 로 환산할 때 `renderH - maxY` 를 쓴다 — `LabelText.stampRect` 가 테스트용으로
    /// 하는 환산과 같은 규칙이다. **`layer.frame` 을 직접 읽지 않고 사각형을 받는 이유**:
    /// 회전(비항등 transform)이 걸린 레이어의 `frame` 이 바운딩을 어떻게 반영하는지에
    /// 의존하면 안 되기 때문이다(모서리가 잘린다).
    private static func stampBounds(yUpRects: [CGRect], renderSize: CGSize) -> CGRect? {
        guard !yUpRects.isEmpty else { return nil }
        let union = yUpRects.reduce(CGRect.null) { acc, f in
            acc.union(CGRect(x: f.minX, y: renderSize.height - f.maxY, width: f.width, height: f.height))
        }
        guard !union.isNull else { return nil }
        let padded = union.insetBy(dx: -LabelText.shadowSlack, dy: -LabelText.shadowSlack).integral
        let clamped = padded.intersection(CGRect(origin: .zero, size: renderSize))
        return clamped.isEmpty ? nil : clamped
    }

    #endif

    /// 흰색 시스템 bold 텍스트에 검은 그림자를 입혀 만든 `CATextLayer`.
    /// `placement` 클로저는 실측 텍스트 사이즈를 받아 좌하단 원점(CoreAnimation) 기준 좌측 하단 좌표를 반환한다.
    /// 불투명도는 `LabelLayout.opacity` 로 고정한다(클립 구간 동안만 컴포지터가 합성하므로 per-frame gating 불필요).
    private static func makeOverlayTextLayer(
        text: String,
        fontSize: CGFloat,
        placement: (CGSize) -> CGPoint
    ) -> CATextLayer {
        let textLayer = CATextLayer()
        let textSize = LabelText.measure(text, px: fontSize)

        // CATextLayer.font 에 CGFont 를 직접 할당하는 패턴은 Swift에서 wrapping 이슈로
        // 무시되는 사례가 있어, NSAttributedString의 .font attribute 로 적용한다.
        #if canImport(UIKit)
        textLayer.string = NSAttributedString(
            string: text,
            attributes: [
                .font: LabelText.uiFont(px: fontSize),
                .foregroundColor: UIColor.white,
            ]
        )
        #else
        textLayer.string = text
        textLayer.fontSize = fontSize
        #endif

        textLayer.contentsScale = 2.0
        textLayer.isWrapped = false
        // CoreAnimation 좌표계는 좌하단 원점. 아래쪽으로 떨어지는 그림자는 -y 오프셋.
        textLayer.shadowColor = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
        textLayer.shadowOpacity = 0.5
        textLayer.shadowOffset = CGSize(width: 0, height: -2)
        textLayer.shadowRadius = 4

        let origin = placement(textSize)
        textLayer.frame = CGRect(origin: origin, size: textSize)
        textLayer.opacity = Float(LabelLayout.opacity)

        return textLayer
    }

    #if canImport(UIKit)
    // 박스 자막의 폰트·실측·자동 축소는 `Models.ClipLabelMetrics` 가 단일 출처다.
    // 예전엔 이 파일에 `overlayCustomUIFont`/`measureCustomText` 로 복제돼 있었고,
    // 프리뷰(`ClipLabelText`)·에디터(`LabelAnchorMath`)에도 같은 코드가 또 있었다 —
    // 한쪽만 고치면 미리보기와 출력이 다른 폭을 갖는데 컴파일도 테스트도 조용했다.

    /// 박스 자막 라벨 한 개를 그릴 레이어들.
    ///
    /// - `label.hasBackground == true`  → `[배경 박스, 텍스트]` (흰 면 · 검정 테두리 · 검정 글씨)
    /// - `label.hasBackground == false` → `[텍스트]` (흰 글씨, 장식 없음)
    ///
    /// **두 경우 `textLayer.frame` 은 동일하다** — 패딩을 유지하므로 토글이 위치를 움직이지 않는다.
    /// 프리뷰의 `BoxSubtitleStyle`/`ClipLabelBoxPalette` 가 같은 규칙·같은 색을 쓴다(WYSIWYG).
    /// `internal`(테스트 도달용) — `CustomLabelLayoutTests` 가 레이어 구성과 글자 프레임을 잠근다.
    static func makeCustomLabelLayers(
        label: ClipLabel,
        placedRect: CGRect,
        renderSize: CGSize
    ) -> [CALayer] {
        // 문구가 길면 가용폭(캔버스 폭 92%)에 맞춰 자동 축소된다. 하한(8px)도 SSOT 안에 있으므로
        // 여기서 `max(8, …)` 를 따로 걸지 않는다 — 걸면 축소 규칙이 두 곳으로 갈라진다.
        let fontSize = ClipLabelMetrics.fontPx(
            text: label.text,
            userSizeFraction: label.clampedSizeFraction,
            canvasHeight: placedRect.height
        )
        let textSize = ClipLabelMetrics.textSize(label.text, fontPx: fontSize)
        let origin = customLabelOrigin(placedRect: placedRect, position: label.position, textSize: textSize, renderSize: renderSize)

        let textLayer = CATextLayer()
        textLayer.string = NSAttributedString(
            string: label.text,
            attributes: [
                .font: ClipLabelMetrics.uiFont(px: fontSize),
                // 흰 박스 위면 검정, 영상 위에 직접 올리면 흰색. 프리뷰의 ClipLabelBoxPalette 와 같은 규칙.
                .foregroundColor: label.hasBackground ? UIColor.black : UIColor.white,
                .kern: ClipLabel.BoxStyle.letterSpacing(for: fontSize),
            ]
        )
        textLayer.contentsScale = 2.0
        textLayer.isWrapped = false
        textLayer.alignmentMode = .center
        textLayer.frame = CGRect(origin: origin, size: textSize)
        textLayer.opacity = 1

        // 배경 OFF: 장식 없이 텍스트만. (패딩은 계산에 쓰지 않으므로 frame 은 위와 동일하게 유지된다.)
        var result: [CALayer] = [textLayer]
        if label.hasBackground {
            // 흰 배경 + 검정 테두리 박스. (프리뷰 ClipLabelText 와 동일한 ClipLabel.BoxStyle 사용)
            let padX = fontSize * ClipLabel.BoxStyle.horizontalPaddingFraction
            let padY = fontSize * ClipLabel.BoxStyle.verticalPaddingFraction
            let bgLayer = CALayer()
            bgLayer.frame = CGRect(
                x: origin.x - padX,
                y: origin.y - padY,
                width: textSize.width + padX * 2,
                height: textSize.height + padY * 2
            )
            bgLayer.backgroundColor = UIColor.white.cgColor
            bgLayer.borderColor = UIColor.black.cgColor
            bgLayer.borderWidth = fontSize * ClipLabel.BoxStyle.borderWidthFraction
            bgLayer.opacity = 1
            result.insert(bgLayer, at: 0)
        }

        // 회전은 **frame 을 모두 세팅한 뒤** 마지막에 건다 — 비항등 transform 이 걸린 레이어에
        // frame 을 대입하는 것은 동작이 정의되지 않는다.
        //
        // 컨테이너 레이어로 감싸지 않는 이유: `bgLayer` 중심 = origin − pad + paddedSize/2
        // = origin + textSize/2 = `textLayer` 중심 이 **항등식으로** 성립하고, CALayer 변환은
        // 자기 anchorPoint(기본 중심) 기준이므로 두 레이어에 같은 아핀을 걸면 컨테이너와 결과가
        // 같다. 중심 일치는 `ClipLabelRotationTests.rotatedBackgroundAndTextShareCenter` 가 잠근다.
        let rotation = label.layerRotationTransform
        for layer in result { layer.setAffineTransform(rotation) }
        return result
    }

    /// 박스 자막이 캔버스에서 덮는 사각형(**CoreAnimation y-up**, 회전 반영).
    ///
    /// `layer.frame` 이 비항등 transform 을 어떻게 반영하는지에 의존하지 않고 회전 바운딩을
    /// 직접 계산한다 — 이걸 빼먹으면 오버레이 비트맵 크롭이 회전된 라벨 **모서리를 잘라낸다.**
    /// 배경 OFF 라도 패딩 포함 박스를 쓴다(패딩을 ON/OFF 동일하게 두는 규칙과 같은 근거이고,
    /// 여유가 큰 쪽이 안전하다). `internal`(테스트 도달용).
    static func customLabelStampRect(label: ClipLabel, placedRect: CGRect, renderSize: CGSize) -> CGRect {
        let fontPx = ClipLabelMetrics.fontPx(
            text: label.text, userSizeFraction: label.clampedSizeFraction, canvasHeight: placedRect.height
        )
        let textSize = ClipLabelMetrics.textSize(label.text, fontPx: fontPx)
        let padded = ClipLabelMetrics.paddedBoxSize(label.text, fontPx: fontPx)
        let origin = customLabelOrigin(
            placedRect: placedRect, position: label.position, textSize: textSize, renderSize: renderSize
        )
        // 박스 중심 = 텍스트 중심(패딩이 대칭이므로).
        let center = CGPoint(x: origin.x + textSize.width / 2, y: origin.y + textSize.height / 2)
        let rotated = CGRect(origin: CGPoint(x: -padded.width / 2, y: -padded.height / 2), size: padded)
            .applying(label.layerRotationTransform)
        return rotated.offsetBy(dx: center.x, dy: center.y)
    }
    #endif

    // MARK: - RenderSize

    /// 기본 9:16 출력 캔버스.
    public static let outputSize = FilmOutputResolution.fullHD.renderSize

    /// 기본 출력 캔버스는 입력 클립과 무관하게 `outputSize`(1080×1920)다.
    /// 기존 호출부와의 호환을 위해 시그니처를 유지한다.
    public static func resolveRenderSize(
        clips: [Clip],
        rotations: [Clip.ID: ClipRotation]
    ) async -> CGSize {
        outputSize
    }

    // MARK: - Transform helper

    /// 한 클립을 renderSize 에 aspectFill(=센터 크롭)로 배치하고, 사용자 변환(scale·offset)을 추가 적용한 affine transform.
    /// framing == .fill 이면 추가 조작 없는 기본 센터 크롭.
    /// scale·offset 에 제약은 없다 — 전경이 캔버스를 못 덮으면 남는 영역은 컴포지터의 검정 베이스가 받는다.
    public static func transform(
        naturalSize: CGSize,
        preferredTransform: CGAffineTransform,
        rotation: ClipRotation,
        renderSize: CGSize,
        framing: ClipTransform
    ) -> CGAffineTransform {
        // ① 회전 메모(preferredTransform)를 적용했을 때 영상이 실제로 보이는 사각형/크기.
        let displayRect = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        let displaySize = CGSize(width: abs(displayRect.width), height: abs(displayRect.height))
        let postRotationSize: CGSize = rotation.swapsAxes   // 90·270°면 가로·세로 swap.
            ? CGSize(width: displaySize.height, height: displaySize.width)
            : displaySize

        // ② preferredTransform이 원점을 음수로 밀었으면 (0,0)으로 당기는 보정.
        let normalizeAfterPreferred = CGAffineTransform(translationX: -displayRect.minX, y: -displayRect.minY)

        // ③ 사용자가 누른 회전 + 회전 후 원점 정리.
        let rotationMatrix = rotation.transform
        let rotatedRect = CGRect(origin: .zero, size: displaySize).applying(rotationMatrix)
        let rotationNormalize = CGAffineTransform(translationX: -rotatedRect.minX, y: -rotatedRect.minY)

        // ④ fill(센터 크롭) 배율은 ClipFraming 과 공유. 사용자 배율에는 UX 제약이 없고
        //    `sanitized` 의 산술 안전 가드([0.1, 10] + non-finite 방어)만 적용된다 —
        //    1 미만이면 캔버스에 검정 여백이 드러난다(컴포지터의 검정 베이스가 받는다).
        let safeFraming = framing.sanitized
        let fillScale = ClipFraming.fillScale(display: displaySize, rotation: rotation, render: renderSize)
        let totalScale = fillScale * safeFraming.scale

        let scaledSize = CGSize(width: postRotationSize.width * totalScale,
                                height: postRotationSize.height * totalScale)
        let scaleMatrix = CGAffineTransform(scaleX: totalScale, y: totalScale)
        // ⑤ 캔버스 한가운데로.
        let centerTranslate = CGAffineTransform(translationX: (renderSize.width - scaledSize.width) / 2,
                                                y: (renderSize.height - scaledSize.height) / 2)

        // ⑥ 사용자 이동(정규화 비율 → 픽셀). clamp 없음 — 전경이 캔버스 밖으로 나갈 수 있다.
        let offsetTranslate = CGAffineTransform(translationX: safeFraming.offset.x * renderSize.width,
                                                y: safeFraming.offset.y * renderSize.height)

        // 순서대로 곱한다 — 이 순서가 곧 의미(①보정 → ③회전 → ④배율 → ⑤중앙 → ⑥이동).
        return preferredTransform
            .concatenating(normalizeAfterPreferred)
            .concatenating(rotationMatrix)
            .concatenating(rotationNormalize)
            .concatenating(scaleMatrix)
            .concatenating(centerTranslate)
            .concatenating(offsetTranslate)
    }

    /// 클립 이미지 사각형 기준 정규화 위치(라벨 중심, y=위→아래)를
    /// CoreAnimation 좌하단 origin 으로 변환. 텍스트 박스의 좌측 하단 좌표를 돌려준다.
    public static func customLabelOrigin(
        placedRect: CGRect,
        position: CGPoint,
        textSize: CGSize,
        renderSize: CGSize
    ) -> CGPoint {
        let nx = min(max(position.x, 0), 1)
        let ny = min(max(position.y, 0), 1)
        let centerXTopDown = placedRect.minX + nx * placedRect.width
        let centerYTopDown = placedRect.minY + ny * placedRect.height
        let centerYUp = renderSize.height - centerYTopDown
        return CGPoint(x: centerXTopDown - textSize.width / 2, y: centerYUp - textSize.height / 2)
    }

    // MARK: - Output URL

    private static func makeOutputURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("chalNa-\(UUID().uuidString).mp4")
    }
}

/// 라벨 오버레이 비트맵의 내용 식별자. 이 셋이 같으면 렌더 결과가 픽셀 단위로 같다
/// (renderSize 는 한 export 안에서 고정이라 키에 넣지 않는다 — 캐시 수명이 `buildComposition`
/// 한 번의 호출로 한정되기 때문).
private struct OverlayKey: Hashable {
    let time: String?
    let date: String?
    let label: ClipLabel

    init(capturedAt: Date, stamp: FilmStamp, label: ClipLabel) {
        let locale = LabelText.locale()
        time = stamp == .dateAndTime ? LabelText.timeString(capturedAt, locale: locale) : nil
        date = stamp == .hidden ? nil : LabelText.dateString(capturedAt, locale: locale)
        self.label = label
    }
}

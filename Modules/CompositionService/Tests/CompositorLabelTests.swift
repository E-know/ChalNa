import Foundation
import CoreGraphics
import AVFoundation
import ImageIO
import Testing
import Models
@testable import CompositionService

#if canImport(UIKit)
import UIKit
#endif

/// 커스텀 컴포지터(`ChalNaVideoCompositor`)가 클립별 라벨 오버레이(정적 CGImage)를 전경 위에 올바르게,
/// 그리고 상하 뒤집힘 없이 합성하는지 차분(differential) 픽셀 테스트로 검증한다.
struct CompositorLabelTests {

    /// 회색 영상에 흰색 박스 커스텀 라벨을 올렸을 때, 라벨 ON 이 OFF 보다 클립 영역에 흰색 픽셀이
    /// 확연히 더 많아야 한다. 또한 자동 시각/날짜 라벨은 우측 하단에 나타나야 한다(뒤집힘·정렬 가드).
    @Test func testCompositor_OverlaysLabel_WhiteBoxVisible_AndAutoLabelsAtBottomRight() async throws {
        let srcURL = try await makeSolidGrayVideo(width: 640, height: 360, seconds: 0.5, fps: 24)
        defer { try? FileManager.default.removeItem(at: srcURL) }

        let clip = Clip(
            kind: .video,
            capturedAt: Date(),
            duration: 0.5,
            preset: .jejuSea,
            thumbnailData: nil,
            videoURL: srcURL,
            displaySize: CGSize(width: 640, height: 360)
        )

        // 화면(클립) 정중앙에 큰 박스 라벨. 자동 시각/날짜 라벨은 이제 끌 수 없지만
        // 우측 하단이라 아래 중앙 샘플 영역과 겹치지 않는다 (겹침 여부는 아래에서 계산으로 확인).
        let label = ClipLabel(text: "TEST", sizeFraction: 0.12, position: CGPoint(x: 0.5, y: 0.5))

        // 1) WITH 커스텀 라벨
        let samplerWith = try await exportAndSample(clip: clip, clipLabels: [clip.id: label])
        // 2) WITHOUT 커스텀 라벨 (자동 시각/날짜 라벨만 있는 상태)
        let samplerWithout = try await exportAndSample(clip: clip, clipLabels: [:])

        // 640×360(16:9) → 1080×1920 aspectFit: 클립 rect y ∈ [656.25, 1263.75], 세로 중앙 ≈ 960.
        // 클립 정중앙 ±100px 영역에서 near-white(>220) 픽셀 카운트.
        let region = CGRect(x: 440, y: 860, width: 200, height: 200)
        // 중앙 샘플 영역과 비라벨 sanity 지점이 자동 라벨 스탬프 밖인지 확인.
        expectClearOfAutoLabelStamp(
            [(Int(region.minX), Int(region.minY)), (Int(region.maxX), Int(region.maxY)), (200, 720)],
            capturedAt: clip.capturedAt
        )
        let whiteWith = samplerWith.countNearWhite(in: region, threshold: 220)
        let whiteWithout = samplerWithout.countNearWhite(in: region, threshold: 220)

        print("[CompositorLabelTests] whiteWith=\(whiteWith) whiteWithout=\(whiteWithout)")

        // WITH 라벨: 흰 박스가 검출돼야 함.
        #expect(whiteWith > 200, "커스텀 라벨 ON 시 클립 중앙에 흰 박스 픽셀이 충분해야 함: \(whiteWith)")
        // WITHOUT: 회색 클립이라 near-white 거의 없음(자동 라벨은 우측 하단이라 이 영역에 없다).
        #expect(whiteWithout < 50, "커스텀 라벨 없을 때 클립 중앙에 near-white 픽셀이 거의 없어야 함: \(whiteWithout)")
        // 차분: 커스텀 라벨이 명확히 흰 박스를 더한다.
        #expect(whiteWith > whiteWithout + 200, "커스텀 라벨 ON 이 OFF 보다 흰 픽셀이 확연히 많아야 함: with=\(whiteWith) without=\(whiteWithout)")

        // Sanity: 비-라벨 영역(클립 좌상단 근처)은 두 케이스 모두 회색 클립이 보여야 함.
        let grayWith = samplerWith.rgb(x: 200, y: 720)
        let grayWithout = samplerWithout.rgb(x: 200, y: 720)
        #expect(isGrayish(grayWith), "커스텀 라벨 ON 시 비라벨 영역은 회색이어야 함: \(grayWith)")
        #expect(isGrayish(grayWithout), "커스텀 라벨 OFF 시 비라벨 영역은 회색이어야 함: \(grayWithout)")

        // 3) 뒤집힘·정렬 가드: 자동 시각/날짜 라벨은 우측 하단 고정이다.
        //    검사 영역을 손계산 주석이 아니라 실제 기하(`LabelText.stampRect`)에서 뽑는다 —
        //    LabelLayout 의 padding/폰트 분수를 조정하면 이 가드가 같이 움직인다.
        let canvas = CGSize(width: 1080, height: 1920)
        let stamp = LabelText.stampRect(renderSize: canvas, capturedAt: clip.capturedAt)

        //    임계값도 토큰에서 유도한다: 흰 글자를 `LabelLayout.opacity` 로 회색(128) 위에 올리면
        //    코어 픽셀 ≈ 128 + 127×opacity (0.75 → ≈223). 불투명도를 바꾸면 가드가 따라간다 —
        //    이게 "두 렌더 경로가 같은 불투명도를 쓰는가"를 픽셀로 붙잡는 유일한 지점이다.
        let expectedCore = 128.0 + 127.0 * LabelLayout.opacity
        let threshold = Int(expectedCore) - 24
        #expect(threshold > 128, "라벨 불투명도가 회색 배경과 구분 불가할 만큼 낮다: \(LabelLayout.opacity)")

        let bottomRightRegion = stamp
        // 상하 뒤집힘: 같은 x, y 만 캔버스 기준으로 반사.
        let topRightRegion = CGRect(x: stamp.minX, y: canvas.height - stamp.maxY,
                                    width: stamp.width, height: stamp.height)
        // 좌우 정렬 어긋남: 같은 y, x 만 반사.
        let bottomLeftRegion = CGRect(x: canvas.width - stamp.maxX, y: stamp.minY,
                                      width: stamp.width, height: stamp.height)
        let brWhite = samplerWithout.countNearWhite(in: bottomRightRegion, threshold: threshold)
        let trWhite = samplerWithout.countNearWhite(in: topRightRegion, threshold: threshold)
        let blWhite = samplerWithout.countNearWhite(in: bottomLeftRegion, threshold: threshold)
        print("[CompositorLabelTests] auto-label br=\(brWhite) tr=\(trWhite) bl=\(blWhite)")
        #expect(brWhite > 100, "자동 라벨이 우측 하단에 흰 글자로 나타나야 함: \(brWhite)")
        #expect(brWhite > trWhite, "라벨이 (뒤집히지 않고) 아래쪽에 있어야 함: br=\(brWhite) tr=\(trWhite)")
        #expect(brWhite > blWhite, "라벨이 우측 정렬이어야 함: br=\(brWhite) bl=\(blWhite)")
    }

    /// 배경 OFF 라벨: 흰 **박스**가 아니라 흰 **글자**만 올라간다.
    /// 회색 영상 중앙 200×200 영역의 near-white 픽셀 수가
    /// 배경 ON 보다 확연히 적어야 한다(박스 면적이 사라졌으므로).
    @Test func testCompositor_BackgroundOffLabel_NoWhiteBox() async throws {
        let srcURL = try await makeSolidGrayVideo(width: 640, height: 360, seconds: 0.5, fps: 24)
        defer { try? FileManager.default.removeItem(at: srcURL) }

        let clip = Clip(
            kind: .video,
            capturedAt: Date(),
            duration: 0.5,
            preset: .jejuSea,
            thumbnailData: nil,
            videoURL: srcURL,
            displaySize: CGSize(width: 640, height: 360)
        )

        let on = ClipLabel(text: "TEST", sizeFraction: 0.12,
                           position: CGPoint(x: 0.5, y: 0.5), hasBackground: true)
        let off = ClipLabel(text: "TEST", sizeFraction: 0.12,
                            position: CGPoint(x: 0.5, y: 0.5), hasBackground: false)

        let samplerOn = try await exportAndSample(clip: clip, clipLabels: [clip.id: on])
        let samplerOff = try await exportAndSample(clip: clip, clipLabels: [clip.id: off])

        let region = CGRect(x: 440, y: 860, width: 200, height: 200)
        expectClearOfAutoLabelStamp(
            [(Int(region.minX), Int(region.minY)), (Int(region.maxX), Int(region.maxY))],
            capturedAt: clip.capturedAt
        )
        let whiteOn = samplerOn.countNearWhite(in: region, threshold: 220)
        let whiteOff = samplerOff.countNearWhite(in: region, threshold: 220)

        print("[CompositorLabelTests] whiteOn=\(whiteOn) whiteOff=\(whiteOff)")

        // 흰 글자만 남으므로 near-white 픽셀은 있지만(글리프), 박스 면적만큼은 없다.
        #expect(whiteOff > 0, "배경 OFF 도 흰 글자는 보여야 함: \(whiteOff)")
        #expect(whiteOff < whiteOn / 2,
                "배경 OFF 는 박스 면적만큼 흰 픽셀이 줄어야 함: on=\(whiteOn) off=\(whiteOff)")
    }

    /// 회전된 라벨이 오버레이 비트맵 크롭에서 **잘리지 않는지** 실제 export 프레임으로 확인한다.
    ///
    /// 판정 기준은 "고정 사각형 안의 흰 픽셀"이 아니라 **면적 보존**이다 — 45° 회전은 축 정렬
    /// 영역을 벗어나므로 좁은 사각형으로 재면 잘림이 없어도 수가 줄어든다. 회전은 박스 면적을
    /// 보존하므로, 두 박스를 모두 감싸는 넓은 영역에서 흰 픽셀 총량이 거의 같아야 한다.
    /// 크롭이 회전 바운딩을 반영하지 않으면 모서리가 날아가 총량이 뚝 떨어진다.
    @Test func testCompositor_RotatedLabel_AreaPreserved_NotClipped() async throws {
        let srcURL = try await makeSolidGrayVideo(width: 640, height: 360, seconds: 0.5, fps: 24)
        defer { try? FileManager.default.removeItem(at: srcURL) }

        let clip = Clip(
            kind: .video,
            capturedAt: Date(),
            duration: 0.5,
            preset: .jejuSea,
            thumbnailData: nil,
            videoURL: srcURL,
            displaySize: CGSize(width: 640, height: 360)
        )

        let upright = ClipLabel(text: "TEST", sizeFraction: 0.12, position: CGPoint(x: 0.5, y: 0.5))
        var tilted = upright
        tilted.rotationRadians = .pi / 4

        let samplerUpright = try await exportAndSample(clip: clip, clipLabels: [clip.id: upright])
        let samplerTilted = try await exportAndSample(clip: clip, clipLabels: [clip.id: tilted])

        // 두 박스(축 정렬 ≈721×376, 45° 바운딩 ≈776×776)를 모두 감싸는 영역.
        let region = CGRect(x: 80, y: 480, width: 920, height: 960)
        expectClearOfAutoLabelStamp(
            [(Int(region.minX), Int(region.minY)), (Int(region.maxX), Int(region.minY)),
             (Int(region.minX), Int(region.maxY)), (Int(region.maxX), Int(region.maxY))],
            capturedAt: clip.capturedAt
        )
        let whiteUpright = samplerUpright.countNearWhite(in: region, threshold: 220)
        let whiteTilted = samplerTilted.countNearWhite(in: region, threshold: 220)
        print("[CompositorLabelTests] rotated=\(whiteTilted) upright=\(whiteUpright)")

        #expect(whiteUpright > 1000, "기준(비회전) 라벨이 검출되지 않았다: \(whiteUpright)")
        #expect(whiteTilted > Int(Double(whiteUpright) * 0.9),
                "회전된 라벨이 잘린 것으로 보인다(면적 미보존): rotated=\(whiteTilted) upright=\(whiteUpright)")
    }

    @Test func lyricsWrapAboveDateAtEveryResolution() throws {
        for resolution in FilmOutputResolution.allCases {
            let size = resolution.renderSize
            let single = try #require(LyricsStamp(text: "첫 소절", renderSize: size))
            let wrapped = try #require(LyricsStamp(text: String(repeating: "아주 긴 소절 ", count: 6), renderSize: size))
            let date = LabelText.stampRect(renderSize: size, capturedAt: Date())
            #expect(wrapped.frame.height > single.frame.height)
            #expect(wrapped.frame.maxY == single.frame.maxY)
            #expect(wrapped.frame.maxY < date.minY)
            #expect(abs(wrapped.frame.midX - size.width / 2) <= 1)
            #expect(CGRect(origin: .zero, size: size).contains(wrapped.frame))
        }
    }

    @Test(.serialized, arguments: FilmOutputAspect.allCases)
    func lyricsFollowFilmTimeAcrossTrimmedClips(aspect: FilmOutputAspect) async throws {
        let srcURL = try await makeSolidGrayVideo(width: 640, height: 360, seconds: 1.5, fps: 30)
        defer { try? FileManager.default.removeItem(at: srcURL) }
        func clip(start: TimeInterval) -> Clip {
            var clip = Clip(kind: .video, capturedAt: Date(), duration: 1.5, preset: .jejuSea, videoURL: srcURL)
            clip.setTrimRange(start...(start + 1))
            return clip
        }
        let track = try #require(LyricsTrack(
            id: 1, title: "Test", artist: "Test", album: "", duration: 11.6,
            syncedLyrics: """
            [00:10.20] I
            [00:10.60] LLLLLLLL
            [00:11.20]
            [00:11.40] MM
            """
        ))
        let lyrics = try #require(FilmLyrics(track: track, startSeconds: 10))
        let first = clip(start: 0.4)
        let label = aspect == .feed
            ? ClipLabel(text: "I", sizeFraction: 0.1, position: CGPoint(x: 0.12, y: 0.5))
            : ClipLabel(text: "BOX")
        let url = try await export(clips: [first, clip(start: 0.2)],
                                   clipLabels: [first.id: label], lyrics: lyrics, aspect: aspect)
        defer { try? FileManager.default.removeItem(at: url) }

        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let size = FilmOutputResolution.fullHD.renderSize
        let scale: CGFloat = aspect == .feed ? 1350.0 / 1920 : 1
        let fit = CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: size.width * (1 - scale) / 2, ty: 0)
        let region = try #require(LyricsStamp(text: "LLLLLLLL", renderSize: size)).frame.applying(fit)
        var counts: [Int] = []
        for second in [0.1, 0.3, 0.8, 1.1, 1.3, 1.5, 1.8] {
            let frame = try await generator.image(at: CMTime(seconds: second, preferredTimescale: 600)).image
            let sample = try PixelSampler(cgImage: frame, width: frame.width, height: frame.height)
            counts.append(sample.countNearWhite(in: region, threshold: 210))
            if second == 0.8 {
                // L의 가로획이 아래에 있어야 글자가 상하 반전되지 않은 것이다.
                let (top, bottom) = region.divided(atDistance: region.height / 2, from: .minYEdge)
                #expect(sample.countNearWhite(in: bottom, threshold: 210) > sample.countNearWhite(in: top, threshold: 210))
                let date = LabelText.stampRect(renderSize: size, capturedAt: first.capturedAt).applying(fit)
                #expect(sample.countNearWhite(in: date, threshold: 190) > 100)
                let box = CGRect(x: label.position.x * size.width - 100, y: 860, width: 200, height: 200)
                #expect(sample.countNearWhite(in: box.applying(fit), threshold: 210) > 200)
                if aspect == .feed {
                    // 왼쪽 여백의 확대된 장면에 흰 박스가 번져 보이면 안 된다.
                    let side = CGRect(x: 12, y: 550, width: 130, height: 250)
                    #expect(sample.countNearWhite(in: side, threshold: 165) < 10)
                }
            }
        }
        #expect(counts[0] < 10) // 첫 줄 전
        #expect(counts[1] > 50)
        #expect(counts[2] > counts[1] * 3) // I → LLLLLLLL
        #expect(counts[3] > counts[2] * 9 / 10) // 두 번째 클립에서도 같은 줄
        #expect(counts[4] < 10) // 빈 줄
        #expect(counts[5] > 100)
        #expect(counts[6] < 10) // 곡 종료 후
    }

    @Test func stampDefaultsToBothAndDropsUnusedLayers() throws {
        #expect(FilmVideoOutput().stamp == .dateAndTime)
        let captured = Date(timeIntervalSince1970: 1_732_101_000)
        for resolution in FilmOutputResolution.allCases {
            let size = resolution.renderSize
            let both = try #require(AVFoundationCompositionService.renderLabelOverlayImage(
                renderSize: size, capturedAt: captured, clipLabel: .default
            ))
            let date = try #require(AVFoundationCompositionService.renderLabelOverlayImage(
                renderSize: size, capturedAt: captured, clipLabel: .default, stamp: .dateOnly
            ))
            let hidden = AVFoundationCompositionService.renderLabelOverlayImage(
                renderSize: size, capturedAt: captured, clipLabel: .default, stamp: .hidden
            )
            #expect(hidden == nil)
            #expect(date.image.height < both.image.height)
            #expect(date.origin.y + CGFloat(date.image.height) == both.origin.y + CGFloat(both.image.height))
            #expect(date.origin.x + CGFloat(date.image.width) == both.origin.x + CGFloat(both.image.width))
        }
    }

    @Test(.serialized, arguments: FilmOutputAspect.allCases, FilmStamp.allCases)
    func stampMatchesPreviewAndBothScenes(aspect: FilmOutputAspect, stamp: FilmStamp) async throws {
        let sourceURL = try await makeSolidGrayVideo(width: 320, height: 180, seconds: 0.5, fps: 30)
        defer { try? FileManager.default.removeItem(at: sourceURL) }
        let captured = Date(timeIntervalSince1970: 1_732_101_000)
        let first = Clip(kind: .video, capturedAt: captured, duration: 0.5, preset: .jejuSea, videoURL: sourceURL)
        let second = Clip(kind: .live, capturedAt: captured.addingTimeInterval(86_400),
                          duration: 0.5, preset: .jejuSea, videoURL: sourceURL)
        let labels = [first.id: ClipLabel(text: "BOX")]
        let track = try #require(LyricsTrack(id: 1, title: "Test", artist: "Test", album: "",
                                              duration: 2, syncedLyrics: "[00:00.00] FILM"))
        let lyrics = try #require(FilmLyrics(track: track, startSeconds: 0))
        let grade = FilmGrade(style: .tide, intensity: 70)
        let output = FilmVideoOutput(resolution: .hd, aspect: aspect, grade: grade, stamp: stamp)
        let service: any FilmComposing = CompositionClient.liveValue
        let preview = await service.firstFrame(clip: first, rotations: [:], transforms: [:], clipLabels: labels,
                                               lyrics: lyrics, aspect: aspect, grade: grade, stamp: stamp)
        let jpeg = try #require(preview)
        let source = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        try verifyStamp(image, clip: first, hasCaption: true, output: output)

        let url = try await export(clips: [first, second], clipLabels: labels, lyrics: lyrics,
                                   aspect: aspect, resolution: .hd, grade: grade, stamp: stamp)
        defer { try? FileManager.default.removeItem(at: url) }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        for (time, clip) in [(0.0, first), (0.8, second)] {
            let frame = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
            try verifyStamp(frame, clip: clip, hasCaption: clip.id == first.id, output: output)
        }
    }

    @Test(.serialized, arguments: FilmOutputAspect.allCases)
    func photoWithoutDateOmitsOnlyItsAutomaticStamp(aspect: FilmOutputAspect) async throws {
        let source = try await makeSolidGrayVideo(width: 320, height: 180, seconds: 0.5, fps: 30)
        defer { try? FileManager.default.removeItem(at: source) }
        let photo = Clip(kind: .photo, capturedAt: .distantPast, duration: 0.5, preset: .jejuSea,
                         videoURL: source, hasCaptureDate: false)
        let video = Clip(kind: .video, capturedAt: .now, duration: 0.5, preset: .jejuSea, videoURL: source)
        let labels = [photo.id: ClipLabel(text: "BOX")]
        let track = try #require(LyricsTrack(id: 1, title: "Test", artist: "Test", album: "",
                                              duration: 2, syncedLyrics: "[00:00.00] FILM"))
        let lyrics = try #require(FilmLyrics(track: track, startSeconds: 0))
        let grade = FilmGrade(style: .tide, intensity: 70)
        let hidden = FilmVideoOutput(resolution: .hd, aspect: aspect, grade: grade, stamp: .hidden)
        let dated = FilmVideoOutput(resolution: .hd, aspect: aspect, grade: grade)
        let preview = await CompositionClient.liveValue.firstFrame(clip: photo, rotations: [:], transforms: [:],
            clipLabels: labels, lyrics: lyrics, aspect: aspect, grade: grade, stamp: .dateAndTime)
        let data = try #require(preview)
        let jpeg = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        try verifyStamp(try #require(CGImageSourceCreateImageAtIndex(jpeg, 0, nil)),
                        clip: photo, hasCaption: true, output: hidden)
        let output = try await export(clips: [photo, video], clipLabels: labels, lyrics: lyrics, aspect: aspect,
                                      resolution: .hd, grade: grade, stamp: .dateAndTime)
        defer { try? FileManager.default.removeItem(at: output) }
        let reader = AVAssetImageGenerator(asset: AVURLAsset(url: output))
        reader.requestedTimeToleranceAfter = .zero
        reader.requestedTimeToleranceBefore = .zero
        let first = try await reader.image(at: .zero).image
        let second = try await reader.image(at: CMTime(seconds: 0.8, preferredTimescale: 600)).image
        try verifyStamp(first, clip: photo, hasCaption: true, output: hidden)
        try verifyStamp(second, clip: video, hasCaption: false, output: dated)
    }

    private func verifyStamp(_ image: CGImage, clip: Clip, hasCaption: Bool, output: FilmVideoOutput) throws {
        let canvas = output.resolution.renderSize
        let size = output.resolution.outputSize(for: output.aspect)
        try #require(image.width == Int(size.width) && image.height == Int(size.height))
        let sample = try PixelSampler(cgImage: image, width: image.width, height: image.height)
        let scale = size.height / canvas.height
        let fit = CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: size.width * (1 - scale) / 2, ty: 0)
        // 두 줄을 모두 표시했을 때의 고정 좌표를 각각 검사한다.
        let date = LabelText.measure(LabelText.dateString(clip.capturedAt), px: canvas.width * LabelLayout.dateFontFraction)
        let time = LabelText.measure(LabelText.timeString(clip.capturedAt), px: canvas.width * LabelLayout.timeFontFraction)
        let padding = CGSize(width: canvas.width * LabelLayout.paddingFraction,
                             height: canvas.height * LabelLayout.paddingFraction)
        let origins = LabelLayout.stackedOrigins(timeSize: time, dateSize: date,
                                                  gap: canvas.width * LabelLayout.stackGapFraction,
                                                  renderSize: canvas, padding: padding)
        func count(_ origin: CGPoint, _ box: CGSize) -> Int {
            let rect = CGRect(x: origin.x, y: canvas.height - origin.y - box.height,
                              width: box.width, height: box.height)
            return sample.countNearWhite(in: rect.applying(fit), threshold: 180)
        }
        let datePixels = count(origins.date, date)
        let timePixels = count(origins.time, time)
        #expect(output.stamp == .hidden ? datePixels < 5 : datePixels > 60)
        #expect(output.stamp == .dateAndTime ? timePixels > 60 : timePixels < 5)
        let lyric = try #require(LyricsStamp(text: "FILM", renderSize: canvas))
        #expect(sample.countNearWhite(in: lyric.frame.applying(fit), threshold: 200) > 50)
        let center = CGRect(x: canvas.width / 2 - 80, y: canvas.height / 2 - 80, width: 160, height: 160)
        let caption = sample.countNearWhite(in: center.applying(fit), threshold: 210)
        #expect(hasCaption ? caption > 200 : caption < 5)
        let color = sample.rgb(x: image.width / 3, y: image.height / 4)
        #expect(color.b > color.r + 10)
    }

    // MARK: - Export + sample

    private func export(
        clips: [Clip],
        clipLabels: [Clip.ID: ClipLabel],
        lyrics: FilmLyrics? = nil,
        aspect: FilmOutputAspect = .story,
        resolution: FilmOutputResolution = .fullHD,
        grade: FilmGrade = FilmGrade(),
        stamp: FilmStamp = .dateAndTime
    ) async throws -> URL {
        let service = AVFoundationCompositionService()
        var outURL: URL?
        let output = FilmVideoOutput(resolution: resolution, aspect: aspect, grade: grade, stamp: stamp)
        for await event in service.export(clips: clips, rotations: [:], transforms: [:], clipLabels: clipLabels,
                                          lyrics: lyrics, output: output) {
            switch event {
            case .completed(let url): outURL = url
            case .failed(let msg):
                throw NSError(domain: "CompositorLabelTests", code: 10, userInfo: [NSLocalizedDescriptionKey: "export failed: \(msg)"])
            case .progress: break
            }
        }
        guard let exportedURL = outURL else {
            throw NSError(domain: "CompositorLabelTests", code: 11, userInfo: [NSLocalizedDescriptionKey: "export never completed"])
        }
        return exportedURL
    }

    private func exportAndSample(
        clip: Clip,
        clipLabels: [Clip.ID: ClipLabel]
    ) async throws -> PixelSampler {
        let exportedURL = try await export(clips: [clip], clipLabels: clipLabels)
        defer { try? FileManager.default.removeItem(at: exportedURL) }

        let asset = AVURLAsset(url: exportedURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = false
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let cgImage = try await generator.image(at: CMTime(seconds: 0.25, preferredTimescale: 600)).image
        return try PixelSampler(cgImage: cgImage, width: 1080, height: 1920)
    }

    private func isGrayish(_ c: (r: Int, g: Int, b: Int)) -> Bool {
        let maxC = max(c.r, c.g, c.b)
        let minC = min(c.r, c.g, c.b)
        // 채널 간 차이가 작고(=무채색) 중간 밝기 근방.
        return (maxC - minC) < 40 && c.r > 60 && c.r < 200
    }

    // MARK: - Solid gray source video

    /// 단색 중간 회색 클린 H.264 가로 영상을 만들어 temp URL 반환.
    private func makeSolidGrayVideo(width: Int, height: Int, seconds: Double, fps: Int) async throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("compositor-label-test-\(UUID().uuidString).mp4")
        try? FileManager.default.removeItem(at: url)

        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptorAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: adaptorAttrs)
        writer.add(input)

        guard writer.startWriting() else {
            throw NSError(domain: "CompositorLabelTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "startWriting failed: \(String(describing: writer.error))"])
        }
        writer.startSession(atSourceTime: .zero)

        let frameCount = max(1, Int(seconds * Double(fps)))
        for frameIndex in 0..<frameCount {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 1_000_000)
            }
            let buffer = try makeGrayBuffer(pool: adaptor.pixelBufferPool, width: width, height: height)
            let pts = CMTime(value: CMTimeValue(frameIndex), timescale: CMTimeScale(fps))
            if !adaptor.append(buffer, withPresentationTime: pts) {
                throw NSError(domain: "CompositorLabelTests", code: 2, userInfo: [NSLocalizedDescriptionKey: "append failed: \(String(describing: writer.error))"])
            }
        }

        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed {
            throw NSError(domain: "CompositorLabelTests", code: 3, userInfo: [NSLocalizedDescriptionKey: "finishWriting failed: \(String(describing: writer.error))"])
        }
        return url
    }

    /// 단색 회색(128,128,128) BGRA 픽셀 버퍼.
    private func makeGrayBuffer(pool: CVPixelBufferPool?, width: Int, height: Int) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        if let pool {
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer)
        }
        if buffer == nil {
            let attrs: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)]
            CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &buffer)
        }
        guard let pb = buffer else {
            throw NSError(domain: "CompositorLabelTests", code: 4, userInfo: [NSLocalizedDescriptionKey: "pixel buffer create failed"])
        }
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else {
            throw NSError(domain: "CompositorLabelTests", code: 5, userInfo: [NSLocalizedDescriptionKey: "base address nil"])
        }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pb)
        let ptr = base.assumingMemoryBound(to: UInt8.self)
        let gray: UInt8 = 128
        for y in 0..<height {
            for x in 0..<width {
                let offset = y * bytesPerRow + x * 4
                ptr[offset + 0] = gray // B
                ptr[offset + 1] = gray // G
                ptr[offset + 2] = gray // R
                ptr[offset + 3] = 255  // A
            }
        }
        return pb
    }

    /// CGImage 를 고정 크기 RGBA8 비트맵에 그려 픽셀(top-down)을 샘플.
    private struct PixelSampler {
        let pixels: [UInt8]
        let width: Int
        let height: Int

        init(cgImage: CGImage, width: Int, height: Int) throws {
            self.width = width
            self.height = height
            let bytesPerRow = width * 4
            var buffer = [UInt8](repeating: 0, count: bytesPerRow * height)
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            guard let ctx = buffer.withUnsafeMutableBytes({ raw -> CGContext? in
                CGContext(
                    data: raw.baseAddress,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: bytesPerRow,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                )
            }) else {
                throw NSError(domain: "CompositorLabelTests", code: 6, userInfo: [NSLocalizedDescriptionKey: "CGContext create failed"])
            }
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            self.pixels = buffer
        }

        /// top-down 좌표(y=0 이 화면 위쪽)로 RGB 샘플. `ctx.draw` 후 메모리 row 0 = 시각상 위쪽이므로 `cy = y`.
        func rgb(x: Int, y: Int) -> (r: Int, g: Int, b: Int) {
            let cx = min(max(x, 0), width - 1)
            let cy = min(max(y, 0), height - 1)
            let offset = cy * width * 4 + cx * 4
            return (Int(pixels[offset + 0]), Int(pixels[offset + 1]), Int(pixels[offset + 2]))
        }

        /// top-down 사각형 영역에서 r,g,b 모두 threshold 초과인 near-white 픽셀 수.
        func countNearWhite(in rect: CGRect, threshold: Int) -> Int {
            var count = 0
            let x0 = max(0, Int(rect.minX)), x1 = min(width, Int(rect.maxX))
            let y0 = max(0, Int(rect.minY)), y1 = min(height, Int(rect.maxY))
            var y = y0
            while y < y1 {
                var x = x0
                while x < x1 {
                    let c = rgb(x: x, y: y)
                    if c.r > threshold && c.g > threshold && c.b > threshold { count += 1 }
                    x += 1
                }
                y += 1
            }
            return count
        }
    }
}

private extension AVAssetImageGenerator {
    func image(at time: CMTime) async throws -> (image: CGImage, actualTime: CMTime) {
        try await withCheckedThrowingContinuation { continuation in
            generateCGImageAsynchronously(for: time) { image, actualTime, error in
                if let image {
                    continuation.resume(returning: (image, actualTime))
                } else {
                    continuation.resume(throwing: error ?? NSError(domain: "CompositorLabelTests", code: 7))
                }
            }
        }
    }
}

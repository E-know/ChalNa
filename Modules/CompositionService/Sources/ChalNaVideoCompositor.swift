import AVFoundation
import CoreImage
import CoreGraphics
import Models
import os

/// 한 클립 구간의 합성 파라미터. 전경(aspectFill 센터 크롭 + 사용자 변환)을 위한
/// y-down(natural→render) CGAffineTransform 을 담는다.
final class ChalNaCompositionInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange          // 이 설명서가 적용되는 시간 구간.
    let enablePostProcessing: Bool = false
    var containsTweening: Bool { lyrics != nil }  // 같은 소스 프레임에서도 가사가 바뀔 수 있다.
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID: CMPersistentTrackID = kCMPersistentTrackID_Invalid  // 통과(원본 그대로) 안 함 → 항상 합성.

    let trackID: CMPersistentTrackID    // 어느 트랙의 프레임을 읽을지.
    let canvasSize: CGSize              // 구도·라벨·가사의 원래 9:16 편집 좌표계.
    let grade: FilmGrade
    let foreground: CGAffineTransform   // natural→render, y-down (Self.transform 결과)
    /// 이 클립 구간에 전경 위로 올릴 정적 라벨 오버레이(정상 방향 = top-left, visual-top=row0).
    ///
    /// **캔버스 전체가 아니라 라벨이 실제로 덮는 사각형만** 담는다 — 1080×1920 RGBA 는 장당 ≈8MB 라
    /// 클립 수만큼 곱하면 export 내내 그대로 살아 있다(instructions 가 선반영되므로 스트리밍이 아니다).
    /// 그림이 놓일 위치는 `overlayOrigin` 이 알려준다.
    let overlayImage: CGImage?
    /// `overlayImage` 좌상단이 렌더 캔버스에서 놓일 좌표(top-left 원점).
    /// 캔버스 전체 오버레이면 `.zero` 라 기존 동작과 동일하다.
    let overlayOrigin: CGPoint
    let lyrics: FilmLyrics?

    init(timeRange: CMTimeRange, trackID: CMPersistentTrackID, canvasSize: CGSize,
         grade: FilmGrade, foreground: CGAffineTransform,
         overlayImage: CGImage? = nil, overlayOrigin: CGPoint = .zero, lyrics: FilmLyrics? = nil) {
        self.timeRange = timeRange
        self.trackID = trackID
        self.canvasSize = canvasSize
        self.grade = grade
        self.requiredSourceTrackIDs = [NSNumber(value: trackID)]
        self.foreground = foreground
        self.overlayImage = overlayImage
        self.overlayOrigin = overlayOrigin
        self.lyrics = lyrics
        super.init()
    }
}

/// 9:16 캔버스에 전경(aspectFill 센터 크롭 + 사용자 변환)을 배치하고 라벨 오버레이를 얹는 커스텀 컴포지터.
/// 전경은 캔버스를 **꽉 덮지 않을 수 있다** — 사용자가 fill 미만으로 축소하거나 캔버스 밖으로
/// 밀어낼 수 있기 때문이다(`ClipTransform` 참고). 드러나는 여백은 아래 불투명 검정 베이스가 받는다.
final class ChalNaVideoCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    let sourcePixelBufferAttributes: [String: any Sendable]? =
        [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)]
    let requiredPixelBufferAttributesForRenderContext: [String: any Sendable] =
        [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)]

    private let ciContext = CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])
    // 클립이 바뀌어도 같은 소절이면 재사용한다. 캐시는 가장 최근 한 장만 유지한다.
    private let lastLyric = OSAllocatedUnfairLock<(text: String, size: CGSize, image: CIImage)?>(initialState: nil)

    private func lyricImage(text: String, renderSize: CGSize) -> CIImage? {
        lastLyric.withLock { cached in
            if let cached, cached.text == text, cached.size == renderSize { return cached.image }
            guard let stamp = LyricsStamp(text: text, renderSize: renderSize) else { return nil }
            let place = CGAffineTransform(translationX: stamp.frame.minX, y: renderSize.height - stamp.frame.maxY)
            let image = CIImage(cgImage: stamp.image).transformed(by: place)
            cached = (text, renderSize, image)
            return image
        }
    }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        guard let instruction = request.videoCompositionInstruction as? ChalNaCompositionInstruction,
              let srcBuffer = request.sourceFrame(byTrackID: instruction.trackID),
              let dest = request.renderContext.newPixelBuffer() else {
            request.finish(with: NSError(domain: "ChalNaVideoCompositor", code: -1))
            return
        }
        let render = instruction.canvasSize
        let renderRect = CGRect(origin: .zero, size: render)
        let src = CIImage(cvPixelBuffer: srcBuffer)

        // y-down(natural→render) 변환을 CIImage(y-up) 에 적용하는 헬퍼.
        //
        // 입력 t 는 "소스의 좌상단 픽셀(y-down) → render 의 좌상단 기준(y-down)" 매핑이다
        // (`AVFoundationCompositionService.transform(...)` 결과). 이는 AVFoundation 의
        // layer-instruction `setTransform(t)` 가 기대하는 좌표계와 동일하다.
        // 그러나 CoreImage 는 y-up(좌하단 원점)이라, 이 y-down 변환을 그대로 쓰면 상하가 뒤집힌다.
        //
        // 올바른 변환은 두 번의 flip 으로 좌표계를 맞춰주는 것:
        //   combined = flipV(renderH) ∘ T ∘ flipV(srcH)
        //   1) flipV(srcH): CIImage(y-up) 소스를 t 가 기대하는 y-down 소스 공간으로 변환
        //   2) T:           y-down 소스 → y-down render
        //   3) flipV(renderH): y-down render 결과를 다시 CIImage(y-up) 출력 공간으로 변환
        // (source flip 누락 시 영상이 상하/좌우로 반전된다 — `CompositorOrientationTests` 가
        //  layer-instruction 정석 경로를 oracle 로 비교 검증.)
        func placeYDown(_ image: CIImage, _ t: CGAffineTransform) -> CIImage {
            let flipSrc = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: image.extent.height)
            let flipRender = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: render.height)
            let combined = flipSrc.concatenating(t).concatenating(flipRender)
            return image.transformed(by: combined)
        }

        // ① 전경: aspectFill(센터 크롭) + 사용자 변환. 불투명 검정 베이스 위에 얹는다 —
        //    서브픽셀 경계 틈뿐 아니라, 축소·캔버스 밖 이동으로 생기는 여백도 이 베이스가 채운다.
        //    (`CompositorRenderTests.testCompositor_ScaleBelowFill_LeavesBlackMargin` 가 픽셀로 잠근다.)
        let base = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 1)).cropped(to: renderRect)
        // 원본 장면에만 색감을 적용한다. 검정 여백·문자는 그대로 두고 피드 배경은 이 장면을 공유한다.
        let framed = placeYDown(src, instruction.foreground).cropped(to: renderRect)
        let foreground = instruction.grade.apply(to: framed)
        let scene = foreground.composited(over: base).cropped(to: renderRect)
        var output = scene

        // ② 라벨 오버레이: 미리 렌더한 "정상 방향(top-left, visual-top=row0)" 정적 이미지.
        // 전경은 `placeYDown` 의 두 flip 으로 "소스 visual-top → 출력 visual-top" 이 되도록 맞춰져 있다.
        // 반면 `CIImage(cgImage:)` 는 CGImage 의 visual-top 을 y-up CIImage 의 high-y 에 두므로, 그대로
        // 합성하면 전경과 상하가 반대로 놓인다(라벨이 아래로 감). 자기 높이 기준으로 한 번 flip 한 뒤
        // `overlayOrigin`(top-left) 이 가리키는 자리로 옮겨 전경과 정렬한다.
        // 캔버스 전체 오버레이(origin .zero, h = render.height)면 예전의 단일 flip 과 정확히 같은 식이다.
        // (`CompositorLabelTests` 의 라벨 위치 가드로 확정.)
        if let overlay = instruction.overlayImage {
            let h = CGFloat(overlay.height)
            let origin = instruction.overlayOrigin
            let flipOverlay = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h)
            let place = CGAffineTransform(translationX: origin.x, y: render.height - origin.y - h)
            let overlayCI = CIImage(cgImage: overlay).transformed(by: flipOverlay.concatenating(place))
            output = overlayCI.composited(over: output).cropped(to: renderRect)
        }

        // ③ 트림·클립 전환을 반영한 필름의 누적 시점으로 가사를 고른다.
        if let text = instruction.lyrics?.text(at: request.compositionTime.seconds),
           let lyric = lyricImage(text: text, renderSize: render) {
            output = lyric.composited(over: output).cropped(to: renderRect)
        }

        // ④ 스토리는 그대로 출력하고 피드에서는 모든 글자가 담긴 화면 전체를 축소한다.
        let outputSize = request.renderContext.size
        if outputSize != render {
            output = Self.feedFrame(film: output, scene: scene, size: outputSize)
        }
        ciContext.render(output, to: dest)
        request.finish(withComposedVideoFrame: dest)
    }

    private static func feedFrame(film: CIImage, scene: CIImage, size: CGSize) -> CIImage {
        let target = CGRect(origin: .zero, size: size)
        let scale = size.height / film.extent.height
        let fit = CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                    tx: target.midX - film.extent.midX * scale, ty: 0)
        // 폭이 소수 픽셀이어도 양쪽 경계에 반투명 선이 생기지 않게 끝 픽셀을 연장한다.
        let bounds = film.extent.applying(fit).integral.intersection(target)
        let center = film.clampedToExtent()
            .transformed(by: fit, highQualityDownsample: true)
            .cropped(to: bounds)

        // 글자가 없는 장면만 사용한다. 블러는 270×480 기준으로 계산해 4K에서도
        // 같은 비율로 흐려지게 하고, 중간 비트맵 없이 최종 픽셀 버퍼에 함께 렌더한다.
        let shrink = 270 / scene.extent.width
        let expand = size.width / 270
        let fill = CGAffineTransform(a: expand, b: 0, c: 0, d: expand,
                                     tx: 0, ty: target.midY - scene.extent.midY * shrink * expand)
        let background = scene.clampedToExtent()
            .transformed(by: CGAffineTransform(scaleX: shrink, y: shrink), highQualityDownsample: true)
            .applyingGaussianBlur(sigma: 10)
            .transformed(by: fill)
            .cropped(to: target)
        return center.composited(over: background).cropped(to: target)
    }
}

import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import Models

/// 움직이는 인화의 배치. 정지 인화의 모드와 같다. 한 컷과 따로 저장은 필름에만 있다.
enum MotionLayout: Equatable, Sendable {
    /// 한 컷. 필름의 재생 시점을 대표로 쓴다.
    case single(key: Double)
    case strip(FilmStripSelection)
    case series(FilmStripSelection)
}

struct MotionRequest: Equatable, Sendable {
    var layout: MotionLayout
    var format: FilmStillFormat
    var grade: FilmGrade
    var cover: PrintCover
    /// 사진 입력에서 사진 번호별 Live Photo 쌍 영상. 일반 사진과 필름 입력은 nil이다.
    var clips: [URL?] = []
    /// 사진 번호별로 반복할 쌍 영상 구간(영상 시작부터의 초). nil이면 영상 전체다(`길이 조절`).
    var trims: [ClosedRange<Double>?] = []
}

/// 저장·공유할 영상과 화면 표시에 쓰는 정보.
public struct MotionPrintOutput: Equatable, Sendable {
    public struct Page: Equatable, Sendable {
        let url: URL
        /// 0번 프레임과 같은 합성으로 만든 JPEG.
        let poster: Data
        /// 영상 한 바퀴의 프레임 수. 칸마다 자기 주기로 반복하고, 모든 칸이 이만큼 지나면 처음으로 돌아온다
        /// (칸 주기들의 최소공배수).
        let period: Int
        /// 저장 파일의 프레임 수. 한 바퀴를 5초 이상이 될 때까지 이어 붙인 길이다.
        let frames: Int

        var seconds: Double { Double(frames) / Double(MotionLoop.fps) }
    }

    let pages: [Page]
    /// 칸 순서(합본은 칸, 연작은 장)마다 원본 필름에서 읽은 구간(초). 멈춘 칸과 사진 입력은 nil이다.
    let windows: [ClosedRange<Double>?]
}

/// 임시 폴더 규칙. 편집기 세션마다 폴더 하나, 요청마다 하위 폴더 하나를 쓴다.
public enum MotionPrintFiles {
    static var root: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ChalNaMotion", isDirectory: true)
    }

    static func sessionDirectory() -> URL {
        root.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    /// 앱을 시작할 때 이전 실행에서 남은 파일을 지운다.
    public static func removeAll() {
        try? FileManager.default.removeItem(at: root)
    }
}

/// 움직임을 읽을 영상 한 편. 필름이나 Live Photo의 쌍 영상이다.
struct MotionClip {
    let asset: AVURLAsset
    let track: AVAssetTrack
    /// 영상 트랙의 시작 시각. 프레임 번호 0이다.
    let origin: CMTime
    let orientation: CGImagePropertyOrientation
    /// 찰나 피드 필름의 좌우 여백을 잘라 9:16 장면만 쓴다.
    let feedMargins: Bool
    /// 30fps 기준 프레임 수.
    let frameCount: Int

    static func orientation(_ transform: CGAffineTransform) -> CGImagePropertyOrientation {
        switch (transform.a, transform.b, transform.c, transform.d) {
        case (0, 1, -1, 0): .right
        case (0, -1, 1, 0): .left
        case (-1, 0, 0, -1): .down
        default: .up
        }
    }

    static func frameCount(duration: CMTime) -> Int {
        max(0, Int((duration.seconds * Double(MotionLoop.fps) + 1e-6).rounded(.down)))
    }

    static func frameIndex(seconds: Double, frameCount: Int) -> Int {
        min(max(0, Int((seconds * Double(MotionLoop.fps) + 1e-6).rounded(.down))), max(0, frameCount - 1))
    }

    /// `길이 조절` 구간(초)을 읽을 프레임으로 바꾼다. 구간이 없거나 영상 밖이면 전체를 쓴다.
    /// 끝은 그 시각 직전 프레임까지다. 반복 계획(`MotionLoop.plan`)이 이 안에서 창을 고른다.
    static func frames(trim: ClosedRange<Double>?, frameCount: Int) -> Range<Int> {
        let all = 0..<max(0, frameCount)
        guard let trim, trim.lowerBound.isFinite, trim.upperBound.isFinite else { return all }
        let fps = Double(MotionLoop.fps)
        let start = min(max(0, Int((trim.lowerBound * fps).rounded())), all.upperBound)
        let end = min(max(start, Int((trim.upperBound * fps).rounded())), all.upperBound)
        return end > start ? start..<end : all
    }

    /// 디코더가 내준 버퍼를 정지 인화와 같은 방향·잘라내기로 맞춘다.
    func image(from buffer: CVPixelBuffer) -> CIImage {
        var image = CIImage(cvPixelBuffer: buffer).oriented(orientation)
        image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        guard feedMargins else { return image }
        let width = Int(image.extent.width)
        let height = Int(image.extent.height)
        let inset = (width - height * 9 / 16 + 1) / 2
        guard inset > 0, width - 2 * inset > 0 else { return image }
        return image.cropped(to: CGRect(x: inset, y: 0, width: width - 2 * inset, height: height))
            .transformed(by: CGAffineTransform(translationX: CGFloat(-inset), y: 0))
    }
}

/// 30fps 출력 번호마다 그 시각에 보이는 원본 프레임을 차례로 읽는다.
/// 원본의 프레임률이 달라도 출력 시각 이하의 마지막 프레임을 쓴다.
final class MotionFrameReader {
    private let clip: MotionClip
    private let reader: AVAssetReader
    private let output: AVAssetReaderTrackOutput
    private var current: (time: Double, image: CIImage)?
    private var upcoming: (time: Double, image: CIImage)?
    private var ended = false

    init(clip: MotionClip, frames: Range<Int>) throws {
        self.clip = clip
        reader = try AVAssetReader(asset: clip.asset)
        // 앞뒤로 한 프레임씩 여유를 두어 경계 프레임을 놓치지 않는다.
        let fps = CMTimeScale(MotionLoop.fps)
        let start = clip.origin + CMTime(value: CMTimeValue(max(0, frames.lowerBound - 1)), timescale: fps)
        let end = clip.origin + CMTime(value: CMTimeValue(frames.upperBound + 1), timescale: fps)
        reader.timeRange = CMTimeRange(start: start, end: end)
        // HDR(HLG) 쌍 영상도 정지 인화와 같은 SDR 색으로 읽는다.
        output = AVAssetReaderTrackOutput(track: clip.track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ])
        guard reader.canAdd(output) else { throw CocoaError(.fileReadCorruptFile) }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
    }

    deinit {
        if reader.status == .reading { reader.cancelReading() }
    }

    /// 절대 프레임 번호. 같은 읽기에서는 커지는 순서로만 요청한다.
    func frame(_ index: Int) throws -> CIImage {
        let target = Double(index) / Double(MotionLoop.fps) + 0.001
        if current == nil { current = try next() }
        while true {
            if upcoming == nil, !ended { upcoming = try next() }
            guard let candidate = upcoming, candidate.time <= target else { break }
            current = candidate
            upcoming = nil
        }
        guard let current else { throw CocoaError(.fileReadCorruptFile) }
        return current.image
    }

    private func next() throws -> (time: Double, image: CIImage)? {
        while let sample = output.copyNextSampleBuffer() {
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            let time = (CMSampleBufferGetPresentationTimeStamp(sample) - clip.origin).seconds
            return (time, clip.image(from: buffer))
        }
        if reader.status == .failed { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
        ended = true
        return nil
    }
}

/// 칸 하나의 출력 프레임을 차례로 만든다. 원본 창 전체를 보관하지 않고 겹침 프레임만 보관한다.
/// 1) 대표 프레임부터 창 끝까지 읽으며 내보내고 마지막 겹침 길이만큼 보관한다.
/// 2) 창 처음부터 대표 프레임 앞까지 읽으며 앞쪽 겹침은 보관한 프레임과 섞는다.
/// 영상 한 바퀴가 칸의 주기보다 길면 주기마다 1)부터 다시 읽는다. 읽기는 앞으로만 진행한다.
/// 반복할 영상이 없는 칸은 `drift` 로 대표 원본을 천천히 확대했다 되돌린다.
final class MotionCellStream {
    private let still: CIImage
    private let clip: MotionClip?
    let plan: MotionLoopPlan?
    let drift: MotionDrift?
    private var index = 0
    private var head: MotionFrameReader?
    private var body: MotionFrameReader?
    private var tail: [CIImage] = []

    /// `still` 은 정지 인화의 대표 원본이다. 움직이는 프레임도 같은 크기로 맞춰 같은 구도를 쓴다.
    init(still: CIImage, clip: MotionClip?, plan: MotionLoopPlan?, drift: MotionDrift? = nil) {
        self.still = still
        self.clip = clip
        self.plan = clip == nil ? nil : plan
        self.drift = self.plan == nil ? drift : nil
    }

    var moves: Bool { plan != nil || drift != nil }

    func next() throws -> CIImage {
        guard let plan, let clip else { return drifted() }
        let cycle = (plan.key + index) % plan.period
        if index > 0, cycle == plan.key {
            head = nil
            body = nil
        }
        index += 1
        let frame = plan.cycleFrame(cycle)
        if cycle >= plan.key {
            let reader = try head ?? MotionFrameReader(
                clip: clip, frames: (plan.windowStart + plan.key)..<plan.windowRange.upperBound)
            head = reader
            return fitted(try reader.frame(plan.windowStart + frame.primary))
        }
        if body == nil {
            // 끝 겹침 프레임은 주기마다 같으므로 처음 한 번만 읽어 둔다.
            if tail.isEmpty {
                let reader = try head ?? MotionFrameReader(
                    clip: clip, frames: (plan.windowStart + plan.key)..<plan.windowRange.upperBound)
                tail = try (plan.period..<plan.windowCount).map { fitted(try reader.frame(plan.windowStart + $0)) }
            }
            head = nil
            body = try MotionFrameReader(clip: clip, frames: plan.windowStart..<(plan.windowStart + plan.key))
        }
        guard let body else { throw CocoaError(.fileReadCorruptFile) }
        let image = fitted(try body.frame(plan.windowStart + frame.primary))
        guard let blend = frame.blend else { return image }
        // 감마 부호화된 값에서 섞어야 밝기가 고르게 넘어간다. 선형광에서 섞으면 밝은 장면이 오래 남다가
        // 겹침 끝에서 한 번에 떨어진다.
        let filter = CIFilter.dissolveTransition()
        filter.inputImage = tail[blend - plan.period].applyingFilter("CILinearToSRGBToneCurve")
        filter.targetImage = image.applyingFilter("CILinearToSRGBToneCurve")
        filter.time = Float(frame.weight)
        guard let mixed = filter.outputImage else { return image }
        return mixed.applyingFilter("CISRGBToneCurveToLinear").cropped(to: still.extent)
    }

    /// 확대하지 않는 프레임은 대표 원본 그대로 내보내 정지 인화와 같은 픽셀이 되게 한다.
    private func drifted() -> CIImage {
        defer { index += 1 }
        guard let drift else { return still }
        let transform = drift.transform(frame: index)
        guard !transform.isIdentity else { return still }
        return still.clampedToExtent().transformed(by: transform, highQualityDownsample: true).cropped(to: still.extent)
    }

    /// 영상 프레임을 대표 원본의 범위에 채워 맞춘다. 비율이 같으면 크기만 바뀐다.
    private func fitted(_ image: CIImage) -> CIImage {
        let reference = still.extent
        guard image.extent != reference else { return image }
        let scale = max(reference.width / image.extent.width, reference.height / image.extent.height)
        let transform = CGAffineTransform(
            a: scale, b: 0, c: 0, d: scale,
            tx: reference.midX - image.extent.midX * scale,
            ty: reference.midY - image.extent.midY * scale
        )
        return image.clampedToExtent().transformed(by: transform, highQualityDownsample: true).cropped(to: reference)
    }
}

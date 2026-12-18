import CoreImage
import DesignSystem
import Models
import SwiftUI
import UIKit

/// 라이브 포토카드의 사진 한 장을 칸 안에서 옮기고 키우는 전체 화면. 필름의 `화면 조정`과 같은 손놀림이다 —
/// 한 손가락으로 밀고 두 손가락으로 벌리며, 3분할 격자가 보이고 칸 가운데에 붙고 두 번 탭하면 처음으로 돌아간다.
/// 칸은 항상 사진으로 꽉 찬다(1배보다 줄이거나 넘치는 양보다 밀 수 없다). 칸 밖으로 넘친 부분은 종이색으로
/// 흐리게 덮어 잘려 나갈 부분임을 보인다.
///
/// 손가락을 그대로 따라가도록 제스처 중에는 JPEG를 다시 만들지 않고 이 화면 안에서만 그린다. 변환 식이
/// 렌더러와 같아(`PrintPhotoAdjust.photoRect` ↔ `PrintCellFraming.transform`) 보이는 대로 저장된다.
/// `적용`을 누를 때 한 번만 편집기에 보낸다.
struct PrintPhotoAdjustView: View {
    let adjustment: FilmStillFeature.PhotoAdjustment
    let apply: (PrintCellFraming) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var framing: PrintCellFraming
    @State private var live: Live?
    @State private var image: CGImage
    @State private var feedback = UIImpactFeedbackGenerator(style: .light)

    /// 진행 중인 제스처. 시작 구도에 손가락의 누적 이동·배율을 더해 매번 새로 계산한다.
    private struct Live {
        var start: PrintCellFraming
        var translation: CGSize = .zero
        var magnification: CGFloat = 1
        var dragging = false
        var pinching = false
        var current: PrintCellFraming
        var snap = PrintPhotoAdjust.Snap()
    }

    init(adjustment: FilmStillFeature.PhotoAdjustment, apply: @escaping (PrintCellFraming) -> Void) {
        self.adjustment = adjustment
        self.apply = apply
        _framing = State(initialValue: adjustment.framing)
        _image = State(initialValue: adjustment.image)
    }

    private var shown: PrintCellFraming { live?.current ?? framing }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                GeometryReader { proxy in
                    canvas(area: proxy.size)
                }
                .padding(.horizontal, 24)
                controls
                    .padding(.horizontal, 24)
            }
            .padding(.vertical, 12)
            .chalNaScreen()
            .navigationTitle("위치 조정")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소", systemImage: "xmark") { dismiss() }
                        .tint(ChalNaColor.textPrimary)
                        .accessibilityIdentifier("photoAdjust.cancel")
                }
            }
        }
        .task {
            // 편집기의 색감을 입힌 사진으로 보여 준다. 그동안은 원본을 보인다.
            if let graded = await Self.graded(adjustment.image, grade: adjustment.grade) { image = graded }
        }
    }

    // MARK: - 캔버스

    private func canvas(area: CGSize) -> some View {
        let window = PrintPhotoAdjust.window(aspect: adjustment.cellAspect, in: area)
        let photo = PrintPhotoAdjust.photoRect(shown, aspect: adjustment.aspect, window: window.size)
            .offsetBy(dx: window.minX, dy: window.minY)
        return ZStack {
            Image(decorative: image, scale: 1)
                .resizable()
                .frame(width: photo.width, height: photo.height)
                .position(x: photo.midX, y: photo.midY)
            Path { path in
                path.addRect(CGRect(origin: .zero, size: area))
                path.addRect(window)
            }
            .fill(ChalNaColor.bg.opacity(0.8), style: FillStyle(eoFill: true))
            grid(window: window.size)
                .frame(width: window.width, height: window.height)
                .position(x: window.midX, y: window.midY)
                .opacity(live == nil ? 0.55 : 1)
                .animation(ChalNaMotion.fast, value: live == nil)
            Rectangle()
                .strokeBorder(ChalNaColor.textPrimary, lineWidth: 1)
                .frame(width: window.width, height: window.height)
                .position(x: window.midX, y: window.midY)
        }
        .frame(width: area.width, height: area.height)
        .clipped()
        .contentShape(Rectangle())
        .gesture(adjustGesture(window: window.size))
        .onTapGesture(count: 2) { reset() }
        .accessibilityElement()
        .accessibilityLabel(Text("사진 위치"))
        .accessibilityValue(value)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: commit(framing.zoomed(by: (framing.zoom + 0.25) / framing.zoom))
            case .decrement: commit(framing.zoomed(by: (framing.zoom - 0.25) / framing.zoom))
            @unknown default: break
            }
        }
        // 사진을 그 방향으로 옮긴다. 왼쪽으로 옮기면 사진의 오른쪽이 더 보인다.
        .accessibilityAction(named: Text("왼쪽으로 옮기기")) { commit(PrintPhotoAdjust.nudged(framing, dx: 0.1, dy: 0)) }
        .accessibilityAction(named: Text("오른쪽으로 옮기기")) { commit(PrintPhotoAdjust.nudged(framing, dx: -0.1, dy: 0)) }
        .accessibilityAction(named: Text("위로 옮기기")) { commit(PrintPhotoAdjust.nudged(framing, dx: 0, dy: 0.1)) }
        .accessibilityAction(named: Text("아래로 옮기기")) { commit(PrintPhotoAdjust.nudged(framing, dx: 0, dy: -0.1)) }
        .accessibilityAction(named: Text("가운데 맞추기")) { reset() }
        .accessibilityIdentifier("photoAdjust.canvas")
    }

    private var value: Text {
        let zoom = shown.zoom.formatted(.number.precision(.fractionLength(0...1))) + "×"
        return Text("확대 \(zoom) · 가로 \(Int((shown.x * 100).rounded()))% · 세로 \(Int((shown.y * 100).rounded()))%")
    }

    /// 3분할 격자. 밝은 사진과 어두운 사진 모두에서 보이게 어두운 밑선 위에 밝은 선을 겹친다(필름의 `화면 조정`과 같다).
    /// 가운데에 붙은 축은 강조색 선으로 알린다.
    private func grid(window: CGSize) -> some View {
        let snap = live?.snap ?? PrintPhotoAdjust.Snap()
        return Canvas { context, size in
            var path = Path()
            for i in 1...2 {
                let x = size.width * CGFloat(i) / 3
                let y = size.height * CGFloat(i) / 3
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(path, with: .color(ChalNaColor.onMediaDark.opacity(0.35)), lineWidth: 2.5)
            context.stroke(path, with: .color(ChalNaColor.onMedia.opacity(0.85)), lineWidth: 1)

            var center = Path()
            if snap.horizontal {
                center.move(to: CGPoint(x: size.width / 2, y: 0))
                center.addLine(to: CGPoint(x: size.width / 2, y: size.height))
            }
            if snap.vertical {
                center.move(to: CGPoint(x: 0, y: size.height / 2))
                center.addLine(to: CGPoint(x: size.width, y: size.height / 2))
            }
            context.stroke(center, with: .color(ChalNaColor.selection), lineWidth: 3)
            context.stroke(center, with: .color(ChalNaColor.accent), lineWidth: 1.5)
        }
        .allowsHitTesting(false)
    }

    // MARK: - 제스처

    private func adjustGesture(window: CGSize) -> some Gesture {
        SimultaneousGesture(
            DragGesture(minimumDistance: 2)
                .onChanged { value in
                    update(window: window) {
                        $0.translation = value.translation
                        $0.dragging = true
                    }
                }
                .onEnded { _ in
                    update(window: window) { $0.dragging = false }
                    finishIfIdle()
                },
            MagnifyGesture()
                .onChanged { value in
                    update(window: window) {
                        $0.magnification = value.magnification
                        $0.pinching = true
                    }
                }
                .onEnded { _ in
                    update(window: window) { $0.pinching = false }
                    finishIfIdle()
                }
        )
    }

    private func update(window: CGSize, _ change: (inout Live) -> Void) {
        if live == nil {
            feedback.prepare()
            live = Live(start: framing, current: framing)
        }
        guard var next = live else { return }
        change(&next)
        let result = PrintPhotoAdjust.adjusted(next.start, translation: next.translation,
                                               magnification: next.magnification,
                                               aspect: adjustment.aspect, window: window)
        let entered = (result.snap.horizontal && !next.snap.horizontal) || (result.snap.vertical && !next.snap.vertical)
        next.current = result.framing
        next.snap = result.snap
        live = next
        if entered { feedback.impactOccurred() }
    }

    /// 두 손가락을 모두 떼면 그때의 구도를 이 화면의 값으로 확정한다.
    private func finishIfIdle() {
        guard let current = live, !current.dragging, !current.pinching else { return }
        framing = current.current
        live = nil
    }

    private func commit(_ next: PrintCellFraming) {
        live = nil
        framing = next.clamped()
    }

    private func reset() {
        withAnimation(reduceMotion ? nil : ChalNaMotion.spring) {
            live = nil
            framing = PrintCellFraming()
        }
        feedback.impactOccurred()
    }

    // MARK: - 아래 버튼

    private var controls: some View {
        VStack(spacing: 12) {
            Text("드래그로 위치를 옮기고 두 손가락으로 크기를 조정해요.")
                .font(ChalNaTypography.caption)
                .foregroundStyle(ChalNaColor.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { buttons }
                VStack(spacing: 8) { buttons }
            }
        }
    }

    @ViewBuilder private var buttons: some View {
        Button { reset() } label: {
            HStack(spacing: 6) {
                ChalNaIcon(.move, size: 16, weight: .semibold)
                Text("초기화")
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.chalNa(.secondary, size: .lg, fillWidth: true))
        .disabled(shown.isCentered)
        .accessibilityIdentifier("photoAdjust.reset")

        Button("적용") {
            apply(framing)
            dismiss()
        }
        .buttonStyle(.chalNa(.primary, size: .lg, fillWidth: true))
        .disabled(live != nil)
        .accessibilityIdentifier("photoAdjust.apply")
    }

    // MARK: - 색감

    /// 편집기와 같은 색감을 입힌 화면용 사본. 긴 변 2048픽셀로 줄여 메모리와 시간을 아낀다.
    private nonisolated static func graded(_ image: CGImage, grade: FilmGrade) async -> CGImage? {
        guard grade.style != .original, grade.intensity > 0 else { return nil }
        return await Task.detached(priority: .userInitiated) { () -> CGImage? in
            let source = CIImage(cgImage: image)
            let longest = max(source.extent.width, source.extent.height)
            guard longest > 0 else { return nil }
            let scale = min(1, 2048 / longest)
            let resized = scale < 1
                ? source.transformed(by: CGAffineTransform(scaleX: scale, y: scale), highQualityDownsample: true)
                : source
            let graded = grade.apply(to: resized)
            let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            let context = CIContext(options: [.cacheIntermediates: false])
            return context.createCGImage(graded, from: resized.extent.integral, format: .RGBA8, colorSpace: space)
        }.value
    }
}

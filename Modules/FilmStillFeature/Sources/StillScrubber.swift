import DesignSystem
import SwiftUI

/// 손가락은 타임라인 어디든 바로 이동할 수 있고 VoiceOver는 한 프레임씩 조절한다.
struct StillScrubber: View {
    let seconds: Double
    let duration: Double
    let thumbnails: [Data]
    let isLoading: Bool
    var stripIndex: Int? = nil
    /// 움직이는 인화가 읽는 원본 구간(초). 화면에만 있고 출력에 그리지 않는다.
    var window: ClosedRange<Double>? = nil
    let seek: (Double) -> Void

    static func title(for index: Int?) -> LocalizedStringKey {
        switch index {
        case 0: "첫 번째 사진"
        case 1: "두 번째 사진"
        case 2: "세 번째 사진"
        default: "장면 고르기"
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text(Self.title(for: stripIndex)).font(ChalNaTypography.headline)
                Spacer(minLength: 8)
                Text(verbatim: "\(Self.timestamp(seconds)) / \(Self.timestamp(duration))")
                    .font(ChalNaTypography.label)
                    .monospacedDigit()
                    .foregroundStyle(ChalNaColor.textSecondary)
            }
            GeometryReader { proxy in
                let width = max(1, proxy.size.width)
                let position = min(1, max(0, seconds / max(0.001, duration))) * width
                ZStack(alignment: .leading) {
                    HStack(spacing: 0) {
                        ForEach(thumbnails.indices, id: \.self) { index in
                            if let image = UIImage(data: thumbnails[index]) {
                                Image(uiImage: image).resizable().scaledToFill()
                                    .frame(width: width / CGFloat(thumbnails.count), height: 52)
                                    .clipped()
                            }
                        }
                    }
                    .frame(width: width, height: 52)
                    .background {
                        if isLoading { ChalNaSkeleton(radius: ChalNaRadius.sm) }
                        else { ChalNaColor.surface }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: ChalNaRadius.sm))
                    if let window {
                        let start = min(1, max(0, window.lowerBound / max(0.001, duration))) * width
                        let end = min(1, max(0, window.upperBound / max(0.001, duration))) * width
                        RoundedRectangle(cornerRadius: ChalNaRadius.sm)
                            .fill(ChalNaColor.accent.opacity(0.18))
                            .overlay(RoundedRectangle(cornerRadius: ChalNaRadius.sm).stroke(ChalNaColor.accent, lineWidth: 2))
                            .frame(width: max(6, end - start), height: 58)
                            .offset(x: start)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    Capsule().fill(ChalNaColor.onMedia)
                        .overlay(Capsule().stroke(ChalNaColor.accent, lineWidth: 2))
                        .frame(width: 5, height: 60)
                        .offset(x: position - 2.5)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                    let fraction = min(1, max(0, event.location.x / width))
                    seek(duration * fraction)
                })
            }
            .frame(height: 60)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("filmStill.timeline")
        .accessibilityLabel(Text(Self.title(for: stripIndex)))
        .accessibilityValue(Text(verbatim: "\(Self.timestamp(seconds)) / \(Self.timestamp(duration))"))
        .accessibilityAdjustableAction { direction in
            let frame = 1.0 / 30
            switch direction {
            case .increment: seek(min(duration, seconds + frame))
            case .decrement: seek(max(0, seconds - frame))
            @unknown default: break
            }
        }
    }

    static func timestamp(_ time: Double) -> String {
        let hundredths = Int((max(0, time) * 100).rounded())
        return String(format: "%02d:%02d.%02d", hundredths / 6000, hundredths / 100 % 60, hundredths % 100)
    }
}

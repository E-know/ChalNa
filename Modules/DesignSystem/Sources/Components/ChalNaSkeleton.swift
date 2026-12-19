import SwiftUI

/// 상위 뷰가 실제 콘텐츠와 같은 크기를 지정하고, 여러 칸의 로딩 안내는 한 번만 읽는다.
public struct ChalNaSkeleton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    private let radius: CGFloat

    public init(radius: CGFloat = ChalNaRadius.xs) {
        self.radius = radius
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape.fill(ChalNaColor.surface)
            .overlay {
                if !reduceMotion && scenePhase == .active {
                    shape.fill(ChalNaColor.border)
                        .phaseAnimator([false, true]) { view, bright in
                            view.opacity(bright ? 0.08 : 0.44)
                        } animation: { _ in .easeInOut(duration: 0.8) }
                } else {
                    shape.fill(ChalNaColor.border.opacity(0.26))
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

public extension View {
    func chalNaLoading(_ label: LocalizedStringKey = "불러오는 중") -> some View {
        accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(label))
            .allowsHitTesting(false)
    }
}

/// 동영상 자르기와 Live Photo 길이 조절의 미리보기 및 필름띠.
public struct ChalNaTrimSkeleton: View {
    private let aspect: CGFloat
    private let horizontal: Bool

    public init(aspect: CGFloat, horizontal: Bool = false) {
        self.aspect = aspect
        self.horizontal = horizontal
    }

    public var body: some View {
        let layout = horizontal
            ? AnyLayout(HStackLayout(spacing: 24))
            : AnyLayout(VStackLayout(spacing: 16))
        layout {
            ChalNaSkeleton()
                .aspectRatio(aspect, contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            VStack(spacing: 16) {
                HStack(spacing: 12) {
                    ChalNaSkeleton(radius: 22).frame(width: 44, height: 44)
                    ChalNaSkeleton().frame(width: 72, height: 14)
                    Spacer()
                    ChalNaSkeleton().frame(width: 60, height: 20)
                }
                ChalNaSkeleton().frame(height: 48)
                ChalNaSkeleton().frame(height: 40)
            }
            .padding(.bottom, 8)
        }
        .padding(.vertical, 16)
        .chalNaLoading("영상 불러오는 중")
    }
}

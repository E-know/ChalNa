import ComposableArchitecture
import DesignSystem
import SwiftUI

/// 원본의 초과 너비 또는 높이를 화면 좌표로 바꾼다. 한 장을 확대할 때에도 같은 구도를 움직인다.
struct PanoramaCrop {
    let sourceAspect: CGFloat
    let count: Int
    let pageWidth: CGFloat

    var isHorizontal: Bool { sourceAspect > CGFloat(count) * 0.8 }

    var travel: CGFloat {
        guard sourceAspect.isFinite, sourceAspect > 0, (2...3).contains(count),
              pageWidth.isFinite, pageWidth > 0 else { return 0 }
        let width = pageWidth * CGFloat(count)
        let height = pageWidth * 1.25
        let overflow = isHorizontal ? height * sourceAspect - width : width / sourceAspect - height
        return overflow.isFinite && overflow > 0.5 ? overflow : 0
    }

    func position(from start: Double, translation: CGSize) -> Double {
        let offset = isHorizontal ? translation.width : translation.height
        guard travel > 0, offset.isFinite, start.isFinite else { return start }
        return min(1, max(0, start - Double(offset / travel)))
    }
}

struct PanoramaPreview: View {
    let store: StoreOf<FilmStillFeature>
    @State private var images: [UIImage] = []
    @State private var origin: Double?
    @State private var lastUpdate: ContinuousClock.Instant?
    @GestureState private var dragging = false

    private var count: Int { store.panoramaCount }
    private var allPages: Bool { store.panoramaPage == nil }
    private var visibleCount: Int { allPages ? count : 1 }
    private var canMove: Bool { !store.isGrading && store.saveStatus != .saving }

    var body: some View {
        VStack(spacing: 10) {
            GeometryReader { proxy in
                let pageWidth = proxy.size.width / CGFloat(visibleCount)
                let crop = PanoramaCrop(sourceAspect: store.photos?.aspects.first ?? 1, count: count,
                                        pageWidth: pageWidth)
                if crop.travel > 0 && canMove {
                    picture
                        .contentShape(Rectangle())
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("구도")
                        .accessibilityIdentifier("panorama.crop")
                        .accessibilityValue(Text(store.panoramaPosition, format: .percent.precision(.fractionLength(0))))
                        .accessibilityHint(crop.isHorizontal
                            ? Text("위아래로 쓸어 좌우 구도를 조절하세요.")
                            : Text("위아래로 쓸어 상하 구도를 조절하세요."))
                        .accessibilityAdjustableAction { direction in
                            switch direction {
                            case .increment: move(store.panoramaPosition + 0.05)
                            case .decrement: move(store.panoramaPosition - 0.05)
                            @unknown default: break
                            }
                        }
                        .accessibilityAction(named: Text("가운데 맞추기")) { move(0.5) }
                        .highPriorityGesture(drag(crop))
                } else {
                    picture
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(allPages ? "전체" : StillScrubber.title(for: store.panoramaPage)))
                }
            }
            .aspectRatio(CGFloat(visibleCount) * 0.8, contentMode: .fit)
            if allPages && canMove, let aspect = store.photos?.aspects.first,
               PanoramaCrop(sourceAspect: aspect, count: count, pageWidth: 160).travel > 0 {
                Text("사진을 밀어 구도를 바꿔 보세요")
                    .font(ChalNaTypography.label)
                    .foregroundStyle(ChalNaColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: store.seriesJPEGs, initial: true) { _, pages in
            // 구도 조절 중에는 직전의 온전한 완성본을 유지한다.
            if pages.count == count { images = pages.compactMap { UIImage(data: $0) } }
        }
        .onChange(of: dragging) { _, active in
            if !active {
                origin = nil
                lastUpdate = nil
            }
        }
    }

    @ViewBuilder private var picture: some View {
        if images.count == count {
            HStack(spacing: 0) {
                ForEach(0..<count, id: \.self) { index in
                    if allPages || index == store.panoramaPage {
                        Image(uiImage: images[index])
                            .resizable()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .overlay(alignment: .leading) {
                                if allPages && index > 0 {
                                    Rectangle().fill(ChalNaColor.onAccent).frame(width: 1)
                                }
                            }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: ChalNaRadius.xs))
        } else {
            Rectangle().fill(ChalNaColor.surface).overlay { ProgressView() }
        }
    }

    private func move(_ value: Double) {
        store.send(.panoramaPositionChanged(min(1, max(0, value))))
    }

    private func drag(_ crop: PanoramaCrop) -> some Gesture {
        DragGesture(minimumDistance: 5)
            .updating($dragging) { _, active, _ in active = true }
            .onChanged { value in
                let start = origin ?? store.panoramaPosition
                origin = start
                let now = ContinuousClock.now
                if let lastUpdate, now - lastUpdate < .milliseconds(80) { return }
                lastUpdate = now
                move(crop.position(from: start, translation: value.translation))
            }
            .onEnded { value in
                guard let origin else { return }
                move(crop.position(from: origin, translation: value.translation))
            }
    }
}

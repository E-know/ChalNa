import ComposableArchitecture
import DesignSystem
import SwiftUI

/// 선택선과 제스처 영역은 JPEG 바깥의 편집 화면에서만 사용한다.
struct FilmStripOverlay: View {
    let store: StoreOf<FilmStillFeature>

    var body: some View {
        GeometryReader { proxy in
            if let strip = store.strip {
                let geometry = FilmStripGeometry(format: store.format, paper: store.cover.paper)
                let scale = proxy.size.width / CGFloat(store.format.width)
                ForEach(strip.frames.indices, id: \.self) { index in
                    let rect = geometry.rect(for: index)
                    FilmStripCell(index: index, position: strip.frames[index].position,
                                  selected: store.selectedIndex == index,
                                  geometry: geometry, scale: scale,
                                  select: { store.send(.selectFrame(index)) },
                                  update: { store.send(.positionChanged(index: index, position: $0)) })
                        .frame(width: proxy.size.width, height: rect.height * scale)
                        .position(x: proxy.size.width / 2, y: rect.midY * scale)
                }
            }
        }
    }
}

private struct FilmStripCell: View {
    let index: Int
    let position: Double
    let selected: Bool
    let geometry: FilmStripGeometry
    let scale: CGFloat
    let select: () -> Void
    let update: (Double) -> Void
    @State private var dragOrigin: Double?
    @State private var lastUpdate: ContinuousClock.Instant?
    @GestureState private var dragging = false

    var body: some View {
        Button(action: select) {
            Color.clear
                .contentShape(Rectangle())
                .overlay(alignment: .leading) {
                    if selected {
                        Capsule().fill(ChalNaColor.accent)
                            .frame(width: 4)
                            .offset(x: -2)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(StillScrubber.title(for: index)))
        .accessibilityValue(Text(position, format: .percent.precision(.fractionLength(0))))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("filmStill.cell.\(index)")
        .accessibilityHint("두 번 탭해 장면을 고르거나 위아래로 쓸어 구도를 조절하세요.")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: update(min(position + 0.05, 1))
            case .decrement: update(max(position - 0.05, 0))
            @unknown default: break
            }
        }
        .accessibilityAction(named: Text("가운데 맞추기")) { update(0.5) }
        .highPriorityGesture(
            DragGesture(minimumDistance: 5)
                .updating($dragging) { _, value, _ in value = true }
                .onChanged { value in
                    let initial = dragOrigin ?? position
                    dragOrigin = initial
                    let now = ContinuousClock.now
                    // 이동 중에도 중간 결과를 보이되 손가락 이벤트마다 JPEG를 다시 만들지 않는다.
                    if let lastUpdate, now - lastUpdate < .milliseconds(80) { return }
                    lastUpdate = now
                    update(geometry.position(from: initial, translation: value.translation.height, scale: scale))
                }
                .onEnded { value in
                    guard let start = dragOrigin else { return }
                    update(geometry.position(from: start, translation: value.translation.height, scale: scale))
                }
        )
        .onChange(of: dragging) { _, active in
            if !active {
                dragOrigin = nil
                lastUpdate = nil
            }
        }
    }
}

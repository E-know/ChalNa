import DesignSystem
import SwiftUI

struct MediaPreparationGrid: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var shimmerStartedAt = Date.now

    let progress: PreparingPickedMediaProgress

    var body: some View {
        let layout = MediaPreparationGridLayout(total: progress.total)
        GeometryReader { proxy in
            let size = proxy.size
            let columns = CGFloat(max(1, layout.columns))
            let rows = CGFloat(max(1, layout.rows))
            let gap = min(2, size.width / (columns * 2), size.height / (rows * 2))
            let cellWidth = (size.width - (columns - 1) * gap) / columns
            let cellHeight = (size.height - (rows - 1) * gap) / rows
            let rect = { (tile: MediaPreparationGridLayout.Tile) in
                let span = CGFloat(tile.span)
                return CGRect(
                    x: CGFloat(tile.column) * (cellWidth + gap),
                    y: CGFloat(tile.row) * (cellHeight + gap),
                    width: span * cellWidth + (span - 1) * gap,
                    height: span * cellHeight + (span - 1) * gap
                )
            }

            ZStack(alignment: .topLeading) {
                ChalNaColor.bg
                ForEach(layout.tiles, id: \.index) { tile in
                    let bounds = rect(tile)
                    let isReady = progress.completed[tile.index] != nil
                    MediaPreparationTile(thumbnail: progress.thumbnail(at: tile.index), isReady: isReady)
                        .equatable()
                        .frame(width: bounds.width, height: bounds.height)
                        .offset(x: bounds.minX, y: bounds.minY)
                }
                if !reduceMotion && scenePhase == .active && progress.done < progress.total {
                    let pending = layout.tiles
                        .filter { progress.completed[$0.index] == nil }
                        .map(rect)
                    shimmer(in: pending, size: size)
                        .allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: ChalNaRadius.md, style: .continuous))
        }
    }

    private func shimmer(in pending: [CGRect], size: CGSize) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
            let duration = 1.6
            let elapsed = max(0, timeline.date.timeIntervalSince(shimmerStartedAt))
            let phase = elapsed.truncatingRemainder(dividingBy: duration) / duration
            ZStack(alignment: .topLeading) {
                ForEach(pending.indices, id: \.self) { index in
                    let bounds = pending[index]
                    Rectangle()
                        .fill(ShaderLibrary.mediaPreparationShimmer(
                            .float2(bounds.size),
                            .float(phase),
                            .color(ChalNaColor.surfaceRaised.opacity(0.55))
                        ))
                        .frame(width: bounds.width, height: bounds.height)
                        .offset(x: bounds.minX, y: bounds.minY)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
        .onAppear { shimmerStartedAt = .now }
    }
}

private struct MediaPreparationTile: View, Equatable {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let thumbnail: Data?
    let isReady: Bool

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.thumbnail == rhs.thumbnail && lhs.isReady == rhs.isReady
    }

    var body: some View {
        Rectangle().fill(ChalNaColor.surface)
            .overlay {
                if let thumbnail, let image = UIImage(data: thumbnail) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                } else if isReady {
                    ChalNaIcon(.film, size: 20)
                        .foregroundStyle(ChalNaColor.textSecondary)
                        .transition(.opacity)
                }
            }
            .clipped()
            .animation(reduceMotion ? nil : ChalNaMotion.fast, value: isReady)
    }
}

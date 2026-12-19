import ComposableArchitecture
import DesignSystem
import ImageIO
import SwiftUI

/// 각 JPEG와 같은 구도를 보여 주고, 편집 순번은 사진 바깥에 둔다.
struct FilmSeriesPreview: View {
    let store: StoreOf<FilmStillFeature>
    let image: UIImage?
    @State private var thumbnails: [CGImage] = []

    var body: some View {
        HStack(spacing: 14) {
            Group {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .overlay { if let page = store.motionPage { MotionPrintPlayer(page: page) } }
                        .clipShape(RoundedRectangle(cornerRadius: ChalNaRadius.xs))
                        .accessibilityLabel(Text(StillScrubber.title(for: store.selectedIndex)))
                        .accessibilityIdentifier("filmStill.seriesPreview")
                        .overlay(alignment: .topLeading) { MotionChip(store: store) }
                } else {
                    ChalNaSkeleton()
                        .aspectRatio(CGFloat(store.format.width) / CGFloat(store.format.height), contentMode: .fit)
                        .chalNaLoading("사진 만드는 중")
                }
            }
            VStack(spacing: 12) {
                ForEach(0..<3, id: \.self) { index in
                    slot(index)
                }
            }
            .frame(width: 54)
            .disabled(store.isRendering || store.saveStatus == .saving)
        }
        .task(id: store.seriesJPEGs) {
            let images = store.seriesJPEGs
            guard images.count == 3 else { return }
            let samples = await Self.downsample(images)
            if !Task.isCancelled { thumbnails = samples }
        }
    }

    private func slot(_ index: Int) -> some View {
        let active = store.selectedIndex == index
        let outline = RoundedRectangle(cornerRadius: ChalNaRadius.xs)
        return Button {
            store.send(.selectFrame(index))
        } label: {
            outline.fill(ChalNaColor.surface)
                .frame(minHeight: 44, maxHeight: 74)
                .overlay {
                    if thumbnails.indices.contains(index) {
                        Image(decorative: thumbnails[index], scale: 1)
                            .resizable()
                            .scaledToFill()
                    } else if store.isRendering {
                        ChalNaSkeleton()
                    }
                }
                .clipShape(outline)
                .overlay(alignment: .topLeading) {
                    Text(verbatim: String(index + 1))
                        .font(ChalNaTypography.caption)
                        .foregroundStyle(ChalNaColor.onAccent)
                        .frame(width: 20, height: 20)
                        .background(ChalNaColor.accentFill, in: Circle())
                        .padding(4)
                }
                .overlay {
                    if active { outline.stroke(ChalNaColor.accent, lineWidth: 2) }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(StillScrubber.title(for: index)))
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("filmStill.slot.\(index)")
    }

    // 큰 JPEG 세 장을 미리보기와 함께 전부 디코딩하지 않는다.
    private nonisolated static func downsample(_ images: [Data]) async -> [CGImage] {
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 240,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary
        var result: [CGImage] = []
        for data in images {
            guard !Task.isCancelled,
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return [] }
            result.append(thumb)
        }
        return result
    }
}

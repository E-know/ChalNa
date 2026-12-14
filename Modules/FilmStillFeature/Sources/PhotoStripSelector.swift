import ComposableArchitecture
import DesignSystem
import SwiftUI

/// 한 컷을 고를 때와 사진집 페이지를 볼 때 동일한 선택 순서를 사용한다.
struct PhotoStripSelector: View {
    let store: StoreOf<FilmStillFeature>

    var body: some View {
        HStack(spacing: 12) {
            ForEach(store.thumbnails.indices, id: \.self) { index in
                let active = store.selectedIndex == index
                let shape = RoundedRectangle(cornerRadius: ChalNaRadius.xs)
                Button {
                    store.send(store.isSeries ? .selectFrame(index) : .photoSelected(index))
                } label: {
                    shape.fill(ChalNaColor.surface)
                        .frame(maxWidth: 84)
                        .frame(height: 62)
                        .overlay {
                            if let image = UIImage(data: store.thumbnails[index]) {
                                Image(uiImage: image).resizable().scaledToFill()
                            }
                        }
                        .clipShape(shape)
                        .overlay(alignment: .topLeading) {
                            Text(verbatim: String(index + 1))
                                .font(ChalNaTypography.caption)
                                .foregroundStyle(ChalNaColor.textPrimary)
                                .frame(width: 22, height: 22)
                                .background(ChalNaColor.bg, in: Circle())
                                .padding(4)
                        }
                        .overlay(alignment: .bottomTrailing) {
                            if store.photos?.isLive(index) == true {
                                Image(systemName: "livephoto")
                                    .font(ChalNaTypography.caption)
                                    .foregroundStyle(ChalNaColor.onMedia)
                                    .frame(width: 20, height: 20)
                                    .background(ChalNaColor.scrim, in: Circle())
                                    .padding(4)
                                    .accessibilityHidden(true)
                            }
                        }
                        .overlay {
                            if active { shape.stroke(ChalNaColor.accent, lineWidth: 2) }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(StillScrubber.title(for: index)))
                .accessibilityHint(store.photos?.isLive(index) == true ? Text(verbatim: "Live Photo") : Text(verbatim: ""))
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityIdentifier("photoPrint.slot.\(index)")
            }
        }
        .disabled(store.saveStatus == .saving)
    }
}

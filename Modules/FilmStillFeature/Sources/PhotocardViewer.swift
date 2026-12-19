import AppCore
import DesignSystem
import SwiftUI

/// 홈에서 연 라이브 포토카드. 카드를 자르지 않고 크게 보이고, 영상 카드는 소리 없이 반복한다
/// (동작 줄이기에서는 대표 장면에 멈춰 있다). 공유와 앱 보관본 삭제가 있다.
public struct PhotocardViewer: View {
    let card: ArchivedPhotocard
    let onDelete: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var confirmsDelete = false

    public init(card: ArchivedPhotocard, onDelete: @escaping () -> Void) {
        self.card = card
        self.onDelete = onDelete
    }

    private var image: UIImage? {
        if !card.isVideo, let url = card.fileURL, let image = UIImage(contentsOfFile: url.path) { return image }
        return card.thumbnailData.flatMap(UIImage.init(data:))
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                cardView
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Text(card.createdAt, format: .dateTime.year().month().day())
                    .font(ChalNaTypography.caption)
                    .foregroundStyle(ChalNaColor.textSecondary)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
            .chalNaScreen()
            .navigationTitle("라이브 포토카드")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기", systemImage: "xmark") { dismiss() }
                        .accessibilityIdentifier("photocardViewer.close")
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack(spacing: 8) {
                    Button("삭제", role: .destructive) { confirmsDelete = true }
                        .buttonStyle(.chalNa(.secondary, size: .lg, fillWidth: true, destructive: true))
                        .accessibilityIdentifier("photocardViewer.delete")
                    if let url = card.fileURL {
                        ShareLink(item: url) {
                            Label("공유", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(.chalNa(.primary, size: .lg, fillWidth: true))
                        .accessibilityIdentifier("photocardViewer.share")
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 8)
                .background(ChalNaColor.bg)
            }
            .alert("포토카드를 삭제할까요?", isPresented: $confirmsDelete) {
                Button("삭제", role: .destructive) {
                    onDelete()
                    dismiss()
                }
                Button("취소", role: .cancel) {}
            } message: {
                Text("홈에서 포토카드를 삭제해요. 사진 앱에 저장한 포토카드는 그대로예요.")
            }
        }
    }

    /// 카드 비율은 표지 그림에서 읽는다(스토리 9:16 또는 피드 4:5).
    private var cardView: some View {
        let shape = RoundedRectangle(cornerRadius: ChalNaRadius.sm, style: .continuous)
        let size = image?.size ?? CGSize(width: 9, height: 16)
        return Color.clear
            .aspectRatio(size.width / max(size.height, 1), contentMode: .fit)
            .background(ChalNaColor.surface)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFit() }
            }
            .overlay {
                if card.isVideo, let url = card.fileURL {
                    PrintLoopPlayer(url: url, playing: scenePhase == .active && !reduceMotion)
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(ChalNaColor.border, lineWidth: 1))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("완성한 라이브 포토카드"))
            .accessibilityAddTraits(.isImage)
    }
}

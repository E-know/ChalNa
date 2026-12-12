import DesignSystem
import PhotosUI
import SwiftUI

/// 선택한 사진만 전달받는다. 보관함 읽기 권한이나 영상 제작 한도를 확인할 필요가 없다.
public struct PhotoPrintButton: View {
    private let action: () -> Void

    public init(action: @escaping () -> Void) {
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "photo")
                    .accessibilityHidden(true)
                Text("사진 인화")
                    .lineLimit(1)
                    .minimumScaleFactor(0.74)
            }
        }
        .buttonStyle(.chalNa(.secondary, size: .lg, fillWidth: true))
        .accessibilityIdentifier("home.printPhotos")
    }
}

/// 홈의 가로·세로 레이아웃이 바뀌어도 선택기와 편집 세션은 같은 위치에서 유지한다.
public struct PhotoPrintPresentation: ViewModifier {
    @Binding private var picking: Bool
    @State private var selected: [PhotosPickerItem] = []
    @State private var batch: Batch?

    private struct Batch: Identifiable {
        let id = UUID()
        let items: [PhotosPickerItem]
    }

    public init(picking: Binding<Bool>) {
        _picking = picking
    }

    public func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: $picking, selection: $selected, maxSelectionCount: 3,
                          selectionBehavior: .ordered, matching: .images, preferredItemEncoding: .current)
            .onChange(of: selected) { _, _ in openSelectionIfReady() }
            .onChange(of: picking) { _, _ in openSelectionIfReady() }
            .fullScreenCover(item: $batch) { batch in
                PhotoPrintSession(items: batch.items)
            }
    }

    private func openSelectionIfReady() {
        guard !picking, batch == nil, !selected.isEmpty else { return }
        batch = Batch(items: selected)
        selected = []
    }
}

private struct PhotoPrintSession: View {
    @Environment(\.dismiss) private var dismiss
    @State private var prepared: PrintPhotoSet?
    @State private var loaded = 0
    @State private var firstThumbnail: UIImage?
    @State private var failed = false
    @State private var attempt = 0
    let items: [PhotosPickerItem]

    var body: some View {
        Group {
            if let prepared {
                FilmStillView(photos: prepared)
            } else {
                NavigationStack {
                    GeometryReader { proxy in
                        ScrollView {
                            VStack(spacing: 16) {
                                if failed {
                                    Text("사진을 불러오지 못했어요")
                                        .font(ChalNaTypography.title)
                                    Text("연결을 확인한 뒤 다시 시도하거나 다른 사진을 골라 주세요.")
                                        .font(ChalNaTypography.body)
                                        .foregroundStyle(ChalNaColor.textSecondary)
                                    Button("다시 시도") { attempt += 1 }
                                        .buttonStyle(.chalNa(.primary, size: .lg))
                                        .accessibilityIdentifier("photoPrint.retry")
                                } else {
                                    if let firstThumbnail {
                                        Image(uiImage: firstThumbnail).resizable().scaledToFill()
                                            .frame(width: 148, height: 172)
                                            .clipShape(RoundedRectangle(cornerRadius: ChalNaRadius.sm))
                                            .accessibilityHidden(true)
                                    } else {
                                        ProgressView().accessibilityHidden(true)
                                    }
                                    Text("사진을 준비하고 있어요")
                                        .font(ChalNaTypography.title)
                                    Text(verbatim: "\(loaded) / \(items.count)")
                                        .font(ChalNaTypography.label)
                                        .monospacedDigit()
                                        .foregroundStyle(ChalNaColor.textSecondary)
                                }
                                Button("취소") { dismiss() }
                                    .buttonStyle(.chalNa(.secondary, size: .lg))
                                    .accessibilityIdentifier("photoPrint.cancel")
                            }
                            .multilineTextAlignment(.center)
                            .foregroundStyle(ChalNaColor.textPrimary)
                            .padding(24)
                            .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                        }
                    }
                    .chalNaScreen()
                    .navigationTitle("사진 인화")
                    .navigationBarTitleDisplayMode(.inline)
                }
                .task(id: attempt) { await prepare() }
            }
        }
    }

    private func prepare() async {
        loaded = 0
        firstThumbnail = nil
        failed = false
        do {
            let photos = try await PrintPhotoSet.load(items) { count, data in
                await MainActor.run {
                    guard !Task.isCancelled else { return }
                    loaded = count
                    if count == 1, let data { firstThumbnail = UIImage(data: data) }
                }
            }
            guard !Task.isCancelled else { return }
            firstThumbnail = nil
            prepared = photos
        } catch {
            guard !Task.isCancelled else { return }
            firstThumbnail = nil
            failed = true
        }
    }
}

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
                Text("라이브 포토카드")
                    .lineLimit(1)
                    .minimumScaleFactor(0.74)
            }
        }
        .buttonStyle(.chalNa(.secondary, size: .lg, fillWidth: true))
        .accessibilityIdentifier("home.printPhotos")
    }
}

/// 홈의 가로·세로 레이아웃이 바뀌어도 선택기와 편집 세션은 같은 위치에서 유지한다.
/// 필름 만들기처럼 시스템 선택기를 전체 화면으로 띄우고, 사진을 고르면 같은 화면에서 편집으로 넘어간다.
public struct PhotoPrintPresentation: ViewModifier {
    @Binding private var picking: Bool

    public init(picking: Binding<Bool>) {
        _picking = picking
    }

    public func body(content: Content) -> some View {
        content
            .fullScreenCover(isPresented: $picking) {
                PhotoPrintFlow()
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
    }
}

/// 선택기 → 사진 준비 → 편집. 선택기에서 취소하면 홈으로 돌아간다.
/// 라이브 포토카드는 3장이나 4장이다. 시스템 선택기는 최소 장수를 정할 수 없어 적게 고르면 알리고 다시 고르게 한다.
private struct PhotoPrintFlow: View {
    @Environment(\.dismiss) private var dismiss
    @State private var picked: [PickedPrintPhoto]?
    @State private var tooFew = false
    /// 다시 고를 때 선택기를 새로 만들어 이전 선택을 지운다.
    @State private var pickerID = 0

    var body: some View {
        if let picked {
            PhotoPrintSession(items: picked)
        } else {
            PrintPhotoPicker(limit: PrintPhotoSet.counts.upperBound) { results in
                if results.isEmpty {
                    dismiss()
                } else if PrintPhotoSet.counts.contains(results.count) {
                    picked = results
                } else {
                    tooFew = true
                }
            }
            .id(pickerID)
            .ignoresSafeArea()
            .alert("사진을 3장이나 4장 골라 주세요", isPresented: $tooFew) {
                Button("다시 고르기") { pickerID += 1 }
            } message: {
                Text("라이브 포토카드는 사진 3장이나 4장으로 만들어요.")
            }
        }
    }
}

/// 고른 사진만 전달받는다. 보관함을 지정하지 않으므로 사진 앱 읽기 권한을 묻지 않는다.
/// 홈에서는 3~4장, 편집기의 교체는 1장, 추가는 남은 장수만큼 고른다.
struct PrintPhotoPicker: UIViewControllerRepresentable {
    var limit = PrintPhotoSet.counts.upperBound
    let onPicked: ([PickedPrintPhoto]) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selection = .ordered
        config.selectionLimit = limit
        config.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onPicked: onPicked) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let onPicked: ([PickedPrintPhoto]) -> Void

        init(onPicked: @escaping ([PickedPrintPhoto]) -> Void) {
            self.onPicked = onPicked
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            onPicked(results.map { PickedPrintPhoto($0.itemProvider) })
        }
    }
}

private struct PhotoPrintSession: View {
    @Environment(\.dismiss) private var dismiss
    @State private var prepared: PrintPhotoSet?
    @State private var loaded = 0
    @State private var firstThumbnail: UIImage?
    @State private var failed = false
    @State private var attempt = 0
    let items: [PickedPrintPhoto]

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
                    .navigationTitle("라이브 포토카드")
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

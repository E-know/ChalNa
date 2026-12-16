import ComposableArchitecture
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
/// 전체 화면 안에서 iOS 사진 선택기 → 사진 확인 → 편집으로 넘어가고, 저장하면 완성 알림을 거쳐 홈으로 돌아온다.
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

/// iOS 사진 선택기 → 사진 확인 → 편집. 처음 선택기에서 취소하면 홈으로 돌아간다.
/// 확인 화면에서 읽어 둔 사진과 쌍 영상을 편집기에 그대로 넘긴다. 쌍 영상 폴더는 이 화면을 닫을 때 지운다.
private struct PhotoPrintFlow: View {
    @State private var store = Store(initialState: PrintPhotoPicking.State()) { PrintPhotoPicking() }
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        // `Group` 에 붙인 수정자는 안의 뷰마다 붙어, 확인 화면이 편집기로 바뀔 때도 `onDisappear` 가 불릴 수 있다.
        // 그러면 편집기가 쓸 쌍 영상 폴더가 지워지므로 전체 화면이 닫힐 때만 불리도록 한 겹으로 감싼다.
        ZStack {
            if let made = store.made {
                FilmStillView(photos: made.photos, clips: made.clips)
            } else if store.hasPicked {
                PrintPhotoConfirmView(store: store)
                    .transition(.opacity)
            } else {
                // 처음 화면은 iOS 사진 선택기 그대로다. 고른 순서대로 카드에 놓인다.
                PrintPhotoPicker(library: true) { results in
                    if results.isEmpty {
                        dismiss()
                    } else {
                        store.send(.pickerFinished(results), animation: ChalNaMotion.standard)
                    }
                }
                .ignoresSafeArea()
            }
        }
        .onDisappear { store.send(.disappeared) }
    }
}

/// iOS 사진 선택기. 고른 사진만 전달받고 사진 앱 읽기 권한을 묻지 않는다.
/// 처음 고르기·다시 고르기는 4장까지, 바꾸기는 1장, 사진 추가는 남은 장수만큼 고른다.
/// `library` 이면 보관함을 지정해 사진 앱 식별자도 받는다(이미 고른 사진인지 가리고, `preselected` 를 미리 고른다).
struct PrintPhotoPicker: UIViewControllerRepresentable {
    var limit = PrintPhotoSet.counts.upperBound
    var library = false
    /// 다시 고르기에서 미리 골라 둘 사진 앱 식별자. `library` 일 때만 쓴다.
    var preselected: [String] = []
    let onPicked: ([PickedPrintPhoto]) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = library ? PHPickerConfiguration(photoLibrary: .shared()) : PHPickerConfiguration()
        config.filter = .images
        config.selection = .ordered
        config.selectionLimit = limit
        config.preferredAssetRepresentationMode = .current
        if library { config.preselectedAssetIdentifiers = preselected }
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
            onPicked(results.map { PickedPrintPhoto($0.itemProvider, assetID: $0.assetIdentifier) })
        }
    }
}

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
/// 전체 화면 안에서 사진 고르기 → 사진 확인 → 편집으로 넘어간다.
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

/// 사진 고르기 → 사진 확인 → 편집. 고르기 화면에서 닫으면 홈으로 돌아간다.
/// 확인 화면에서 읽어 둔 사진과 쌍 영상을 편집기에 그대로 넘긴다. 쌍 영상 폴더는 이 화면을 닫을 때 지운다.
private struct PhotoPrintFlow: View {
    @State private var store = Store(initialState: PrintPhotoPicking.State()) { PrintPhotoPicking() }

    var body: some View {
        // `Group` 에 붙인 수정자는 안의 뷰마다 붙어, 확인 화면이 편집기로 바뀔 때도 `onDisappear` 가 불릴 수 있다.
        // 그러면 편집기가 쓸 쌍 영상 폴더가 지워지므로 전체 화면이 닫힐 때만 불리도록 한 겹으로 감싼다.
        ZStack {
            if let made = store.made {
                FilmStillView(photos: made.photos, clips: made.clips)
            } else {
                PrintPhotoPickingView(store: store)
            }
        }
        .onDisappear { store.send(.disappeared) }
    }
}

/// 고른 사진만 전달받는다. 사진 앱 읽기 권한을 묻지 않는다.
/// 편집기의 교체는 1장, 추가는 남은 장수만큼, 사진 확인 화면의 바꾸기·한 장 더는 1장을 고른다.
/// `library` 이면 보관함을 지정해 사진 앱 식별자도 받는다(이미 고른 사진인지 가릴 때 쓴다).
struct PrintPhotoPicker: UIViewControllerRepresentable {
    var limit = PrintPhotoSet.counts.upperBound
    var library = false
    let onPicked: ([PickedPrintPhoto]) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = library ? PHPickerConfiguration(photoLibrary: .shared()) : PHPickerConfiguration()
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
            onPicked(results.map { PickedPrintPhoto($0.itemProvider, assetID: $0.assetIdentifier) })
        }
    }
}

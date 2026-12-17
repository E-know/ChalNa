import Models
import SwiftUI
import UIKit

/// 표지 종이색을 고르는 iOS 색 선택기(`UIColorPickerViewController`). 격자·스펙트럼·슬라이더·스포이트·저장한 색을
/// 시스템이 그대로 준다. 고르는 동안 색이 바로 카드에 입혀지도록 아래 절반에만 띄우고 위는 어둡게 하지 않는다.
///
/// SwiftUI `.sheet` 에 넣지 않는다. 선택기는 스스로 닫히므로 SwiftUI 표시 상태를 두지 않고, 버튼을 누른 순간
/// 버튼 뒤의 `UIViewController`(`Anchor`)에서 바로 `present` 한다. 표시 요청을 화면 갱신에 맡기면 표지를 바꾸며
/// 다시 그려질 때 요청이 사라졌다(UI 테스트 실측).
struct PrintPaperColorPicker: UIViewControllerRepresentable {
    let anchor: Anchor

    @MainActor
    final class Anchor: NSObject, UIColorPickerViewControllerDelegate {
        fileprivate weak var controller: UIViewController?
        private var changed: (PrintPaperColor) -> Void = { _ in }

        func present(color: PrintPaperColor, changed: @escaping (PrintPaperColor) -> Void) {
            guard let controller, controller.viewIfLoaded?.window != nil,
                  controller.presentedViewController == nil else { return }
            self.changed = changed
            let picker = UIColorPickerViewController()
            picker.title = String(localized: "표지 색", bundle: AppLocalization.bundle, locale: AppLocalization.locale)
            picker.supportsAlpha = false
            picker.selectedColor = UIColor(cgColor: color.cgColor)
            picker.delegate = self
            // 아이폰은 아래 절반 시트, 아이패드는 버튼에서 펼쳐지는 팝오버다. 팝오버가 시트로 바뀐 경우에는
            // 어둡게 하지 않는 설정이 듣지 않아(UI 테스트 실측) 아이폰은 처음부터 시트로 띄운다.
            if controller.traitCollection.userInterfaceIdiom == .pad {
                picker.modalPresentationStyle = .popover
                picker.popoverPresentationController?.sourceView = controller.view
                picker.popoverPresentationController?.sourceRect = controller.view.bounds
            } else {
                picker.modalPresentationStyle = .pageSheet
            }
            if let sheet = picker.popoverPresentationController?.adaptiveSheetPresentationController
                ?? picker.sheetPresentationController {
                sheet.detents = [.medium(), .large()]
                sheet.prefersGrabberVisible = true
                sheet.largestUndimmedDetentIdentifier = .medium
            }
            controller.present(picker, animated: true)
        }

        nonisolated func colorPickerViewController(_ viewController: UIColorPickerViewController,
                                                   didSelect color: UIColor, continuously: Bool) {
            let picked = PrintPaperColor(color.cgColor)
            MainActor.assumeIsolated { changed(picked) }
        }
    }

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.isUserInteractionEnabled = false
        controller.view.backgroundColor = .clear
        anchor.controller = controller
        return controller
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        anchor.controller = controller
    }
}

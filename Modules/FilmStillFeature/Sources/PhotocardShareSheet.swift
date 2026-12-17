import SwiftUI
import UIKit

/// 라이브 포토카드의 공유 화면. 보냈는지(`completed`)를 알아야 완성 알림을 띄울 수 있어서
/// `ShareLink` 대신 시스템 공유 화면을 직접 띄운다. 영상은 만든 MP4(`ChalNa.mp4`), 사진은 미리 본 JPEG와 같은 바이트다.
///
/// SwiftUI `.sheet` 안에 넣지 않고 UIKit 으로 띄운다. 공유 화면의 닫기·동작은 스스로 `dismiss` 하는데,
/// 시트 안에서는 SwiftUI 의 표시 상태와 어긋나 다음 공유 때 라이브 포토카드 전체 화면까지 닫혔다(UI 테스트 실측).
/// 공유 버튼 뒤에 붙여 두면 `sharing` 이 생길 때 한 번 띄운다. iPad 에서는 그 버튼에서 팝오버로 뜬다.
struct PhotocardShareSheet: UIViewControllerRepresentable {
    let sharing: FilmStillFeature.Sharing?
    let finished: (Bool) -> Void

    final class Coordinator {
        var presented: Int?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.isUserInteractionEnabled = false
        controller.view.backgroundColor = .clear
        return controller
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        guard let sharing else {
            context.coordinator.presented = nil
            return
        }
        guard context.coordinator.presented != sharing.id else { return }
        context.coordinator.presented = sharing.id
        let items = Self.items(sharing)
        let finished = finished
        // 화면을 갱신하는 도중에 띄우지 않는다.
        Task { @MainActor in
            let activity = UIActivityViewController(activityItems: items, applicationActivities: nil)
            activity.completionWithItemsHandler = { _, completed, _, _ in finished(completed) }
            activity.popoverPresentationController?.sourceView = controller.view
            activity.popoverPresentationController?.sourceRect = controller.view.bounds
            guard controller.viewIfLoaded?.window != nil, controller.presentedViewController == nil else {
                finished(false)
                return
            }
            controller.present(activity, animated: true)
        }
    }

    private static func items(_ sharing: FilmStillFeature.Sharing) -> [Any] {
        if !sharing.videos.isEmpty { return sharing.videos }
        guard let photo = sharing.photo else { return [] }
        // 파일 이름이 `ChalNa.jpg` 로 보이게 파일로 넘긴다. 앱을 시작할 때 `MotionPrintFiles.removeAll` 이 지운다.
        let folder = MotionPrintFiles.sessionDirectory()
        let url = folder.appendingPathComponent("ChalNa.jpg")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try photo.write(to: url)
            return [url]
        } catch {
            return UIImage(data: photo).map { [$0] } ?? []
        }
    }
}

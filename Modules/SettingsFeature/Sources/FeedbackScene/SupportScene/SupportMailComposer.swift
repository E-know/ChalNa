import MessageUI
import SwiftUI

/// Mail의 작성 화면에서 사용자가 최종 수신자와 내용을 확인하고 직접 전송한다.
struct SupportMailComposer: UIViewControllerRepresentable {
    let draft: SupportMailDraft
    let finish: (SupportFeature.MailResult) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let mail = MFMailComposeViewController()
        mail.mailComposeDelegate = context.coordinator
        mail.setToRecipients([SupportMailDraft.recipient])
        mail.setSubject(draft.subject)
        mail.setMessageBody(draft.body, isHTML: false)
        return mail
    }

    func updateUIViewController(_ controller: MFMailComposeViewController, context: Context) {}

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        private let finish: (SupportFeature.MailResult) -> Void

        init(finish: @escaping (SupportFeature.MailResult) -> Void) {
            self.finish = finish
        }

        func mailComposeController(
            _ controller: MFMailComposeViewController,
            didFinishWith result: MFMailComposeResult,
            error: Error?
        ) {
            if error != nil { finish(.failed); return }
            switch result {
            case .sent: finish(.sent)
            case .saved: finish(.saved)
            case .cancelled: finish(.cancelled)
            case .failed: finish(.failed)
            @unknown default: finish(.failed)
            }
        }
    }
}

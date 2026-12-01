import Foundation
import ComposableArchitecture
import Models
import OSLog

private let telegramLogger = Logger(subsystem: "ios.inho.ChalNa", category: "Feedback")

/// 신고를 외부(텔레그램 봇)로 전송하는 클라이언트. liveValue 가 URLSession 으로 sendMessage POST.
@DependencyClient
public struct FeedbackClient: Sendable {
    public var send: @Sendable (FeedbackReport) async throws -> Void
}

extension FeedbackClient: DependencyKey {
    public static let liveValue = FeedbackClient(
        send: { report in
            guard let token = TelegramConfig.token, let chatID = TelegramConfig.chatID else {
                telegramLogger.error("Telegram feedback configuration is missing or invalid")
                throw FeedbackError.telegram(description: "Missing or invalid Telegram configuration")
            }
            try await TelegramSender.send(text: report.telegramMessageText, token: token, chatID: chatID)
        }
    )

    public static let testValue = FeedbackClient()
}

public extension DependencyValues {
    var feedbackClient: FeedbackClient {
        get { self[FeedbackClient.self] }
        set { self[FeedbackClient.self] = newValue }
    }
}

/// 신고 전송 실패 도메인 에러. 사용자 표시 메시지는 errorDescription.
public enum FeedbackError: LocalizedError {
    case network(Error)
    case telegram(description: String)

    public var errorDescription: String? {
        switch self {
        case .network:
            return String(localized: "전송에 실패했어요. 네트워크 상태를 확인하고 다시 시도해 주세요.", bundle: AppLocalization.bundle, locale: AppLocalization.locale)
        case .telegram:
            return String(localized: "전송에 실패했어요. 잠시 후 다시 시도해 주세요.", bundle: AppLocalization.bundle, locale: AppLocalization.locale)
        }
    }
}

/// 앱 빌드 설정에서 텔레그램 봇 수신 정보를 읽는다.
private enum TelegramConfig {
    static var token: String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "TelegramFeedbackBotToken") as? String,
              !value.isEmpty else { return nil }
        return value
    }

    static var chatID: Int64? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "TelegramFeedbackChatID") as? String,
              !value.isEmpty else { return defaultChatID }
        return Int64(value)
    }

    private static let defaultChatID: Int64 = 7298669942
}

/// 텔레그램 sendMessage 호출. JSON 바디로 보내 사용자 입력 이스케이프 이슈를 피한다.
enum TelegramSender {
    private struct Payload: Encodable {
        let chat_id: Int64
        let text: String
    }

    private struct APIResponse: Decodable {
        struct Message: Decodable {
            let message_id: Int64?
        }

        let ok: Bool
        let result: Message?
        let error_code: Int?
        let description: String?
    }

    static func send(
        text: String,
        token: String,
        chatID: Int64,
        dataForRequest: @Sendable (URLRequest) async throws -> (Data, URLResponse) = {
            try await URLSession.shared.data(for: $0)
        }
    ) async throws {
        guard let url = URL(string: "https://api.telegram.org/bot\(token)/sendMessage") else {
            throw FeedbackError.telegram(description: "invalid url")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do {
            request.httpBody = try JSONEncoder().encode(Payload(chat_id: chatID, text: text))
        } catch {
            throw FeedbackError.telegram(description: "failed to encode payload")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await dataForRequest(request)
        } catch {
            telegramLogger.error("Telegram network error \((error as NSError).code, privacy: .public)")
            throw FeedbackError.network(error)
        }

        guard let http = response as? HTTPURLResponse else {
            telegramLogger.error("Telegram returned no HTTP response")
            throw FeedbackError.telegram(description: "no http response")
        }
        let status = http.statusCode
        guard let decoded = try? JSONDecoder().decode(APIResponse.self, from: data) else {
            telegramLogger.error("Invalid Telegram response (HTTP \(status, privacy: .public))")
            throw FeedbackError.telegram(description: "HTTP \(status): invalid Telegram response")
        }
        guard (200..<300).contains(status), decoded.ok else {
            let code = decoded.error_code.map { "Telegram error \($0)" } ?? "Telegram request failed"
            let detail = decoded.description.map { ": \($0)" } ?? ""
            telegramLogger.error("HTTP \(status, privacy: .public): \(code, privacy: .public)\(detail, privacy: .private)")
            throw FeedbackError.telegram(description: "HTTP \(status): \(code)\(detail)")
        }
        guard let messageID = decoded.result?.message_id, messageID > 0 else {
            telegramLogger.error("Telegram returned no valid message_id (HTTP \(status, privacy: .public))")
            throw FeedbackError.telegram(description: "HTTP \(status): missing or invalid message_id")
        }
        telegramLogger.info("Telegram accepted feedback (HTTP \(status, privacy: .public), message_id \(messageID, privacy: .public))")
    }
}

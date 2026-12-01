import Foundation
import Testing
@testable import SettingsFeature

struct TelegramSenderTests {
    private static let token = "123:test-token"
    private static let chatID: Int64 = 123

    @Test(arguments: [200, 202])
    func sendsPlainTextAndAcceptsConfirmedDelivery(status: Int) async throws {
        let text = "문의 🐞\n따옴표 \" & <원문>"

        try await TelegramSender.send(text: text, token: Self.token, chatID: Self.chatID) { request in
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            let usesSendMessage = request.url?.scheme == "https"
                && request.url?.host == "api.telegram.org"
                && request.url?.path == "/bot\(Self.token)/sendMessage"
            #expect(usesSendMessage)

            let body = try #require(request.httpBody)
            let payload = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
            #expect(payload["chat_id"] as? Int64 == Self.chatID)
            #expect(payload["text"] as? String == text)
            #expect(payload["parse_mode"] == nil)

            return try Self.response(
                to: request, status: status, body: #"{"ok":true,"result":{"message_id":42}}"#
            )
        }
    }

    struct FailureCase: Sendable {
        let status: Int
        let body: String
        let diagnostic: [String]
    }

    @Test(arguments: [
        FailureCase(status: 200, body: #"{"ok":false,"error_code":429,"description":"Too Many Requests"}"#,
                    diagnostic: ["429", "Too Many Requests"]),
        FailureCase(status: 401, body: #"{"ok":false,"error_code":401,"description":"Unauthorized"}"#,
                    diagnostic: ["Telegram error 401", "Unauthorized"]),
        FailureCase(status: 500, body: #"{"ok":true,"result":{"message_id":42}}"#, diagnostic: []),
        FailureCase(status: 200, body: "<html>Unavailable</html>", diagnostic: ["invalid"]),
        FailureCase(status: 200, body: #"{"ok":true,"result":{}}"#, diagnostic: ["message_id"]),
        FailureCase(status: 200, body: #"{"ok":true,"result":{"message_id":0}}"#, diagnostic: ["message_id"]),
    ])
    func rejectsUnconfirmedDelivery(_ failure: FailureCase) async throws {
        do {
            try await TelegramSender.send(text: "문의", token: Self.token, chatID: Self.chatID) { request in
                try Self.response(to: request, status: failure.status, body: failure.body)
            }
            Issue.record("Expected Telegram delivery to fail")
        } catch FeedbackError.telegram(let description) {
            #expect(description.contains("HTTP \(failure.status)"))
            for fragment in failure.diagnostic {
                #expect(description.localizedCaseInsensitiveContains(fragment))
            }
        }
    }

    @Test func rejectsNonHTTPResponse() async throws {
        do {
            try await TelegramSender.send(text: "문의", token: Self.token, chatID: Self.chatID) { request in
                let url = try #require(request.url)
                return (Data(), URLResponse(url: url, mimeType: nil, expectedContentLength: 0, textEncodingName: nil))
            }
            Issue.record("Expected missing HTTP response to fail")
        } catch FeedbackError.telegram(let description) {
            #expect(description.localizedCaseInsensitiveContains("HTTP"))
        }
    }

    @Test func preservesUnderlyingNetworkError() async throws {
        do {
            try await TelegramSender.send(text: "문의", token: Self.token, chatID: Self.chatID) { _ in
                throw URLError(.notConnectedToInternet)
            }
            Issue.record("Expected a network error")
        } catch FeedbackError.network(let error) {
            #expect((error as? URLError)?.code == .notConnectedToInternet)
        }
    }

    private static func response(to request: URLRequest, status: Int, body: String) throws -> (Data, URLResponse) {
        let url = try #require(request.url)
        let response = try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
        return (Data(body.utf8), response)
    }
}

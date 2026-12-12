import Foundation
import Testing
@testable import SettingsFeature

struct SupportMailDraftTests {
    @Test(arguments: ["", "   ", "\t\r\n", "\u{00A0}\u{3000}\n"])
    func emptyInputDoesNotOpenAnEditor(text: String) {
        #expect(SupportMailDraft(text: text, category: .other) == nil)
    }

    @Test(arguments: FeedbackCategory.allCases)
    func draftContainsOnlyTheChosenCategoryAndTheExactMessage(category: FeedbackCategory) throws {
        let text = "  한글 + 日本語 👩🏽‍🚀\r\n두 번째 줄\n세 번째 줄\t  "
        let draft = try #require(SupportMailDraft(text: text, category: category))
        let next = try #require(SupportMailDraft(text: text, category: category))
        #expect(draft.id != next.id)
        #expect(draft.subject == "[ChalNa] \(category.koreanName)")
        #expect(draft.subject.rangeOfCharacter(from: .newlines) == nil)
        #expect(draft.body.utf8.elementsEqual(text.utf8))
        let string = try checkURL(draft)
        #expect(string.contains("%20%20") && string.contains("%2B"))
        #expect(string.contains("%0D%0A") && string.contains("%09"))
        #expect(!string.contains("+") && !string.contains(" "))
    }

    @Test(arguments: [
        "?to=extra@example.org&cc=copy@example.org&bcc=hidden@example.org#fragment",
        "hello\r\nBcc: hidden@example.org\r\nSubject: changed\n&subject=other&body=new",
        "%26to%3Dbad%40example.org%0D%0A&body=+;/?:@,=💌",
        "mailto:first@example.org,second@example.org?subject=Title & cc=copy@example.org"
    ])
    func userTextCannotChangeHeadersOrRecipients(text: String) throws {
        let draft = try #require(SupportMailDraft(text: text, category: .bug))
        #expect(draft.body == text && draft.subject == "[ChalNa] \(FeedbackCategory.bug.koreanName)")
        let string = try checkURL(draft)
        let query = try #require(string.split(separator: "?", omittingEmptySubsequences: false).last)
        #expect(!query.contains("@") && !query.contains("#"))
        #expect(query.filter { $0 == "&" }.count == 1)
        #expect(query.filter { $0 == "=" }.count == 2)
        #expect(string.filter { $0 == "?" }.count == 1)
    }

    @Test func limitIncludesTheEntireEncodedURLAndAcceptsExactly1800Bytes() throws {
        let sample = try #require(SupportMailDraft(text: "x", category: .suggestion))
        let overhead = try checkURL(sample).utf8.count - 1
        try #require(overhead < 1_800)
        let text = String(repeating: "x", count: 1_800 - overhead)
        let exact = try #require(SupportMailDraft(text: text, category: .suggestion))
        let string = try checkURL(exact)
        #expect(string.utf8.count == 1_800)
        let longer = try #require(SupportMailDraft(text: text + "x", category: .suggestion))
        #expect(longer.mailtoURL == nil && longer.body == text + "x")
        // 한글 200자는 UTF-8로 600바이트지만 퍼센트 인코딩 후 본문만 1800바이트다.
        let korean = String(repeating: "한", count: 200)
        let encoded = try #require(SupportMailDraft(text: korean, category: .suggestion))
        #expect(encoded.mailtoURL == nil && encoded.body == korean)
    }

    @Test func longDraftCanStillBeComposedOrCopiedWithoutLosingAnyGraphemes() throws {
        let text = "  " + String(repeating: "바다👨‍👩‍👧‍👦\n", count: 4_000) + "끝  "
        let draft = try #require(SupportMailDraft(text: text, category: .other))
        #expect(draft.mailtoURL == nil)
        #expect(draft.body.utf8.elementsEqual(text.utf8))
    }

    private func checkURL(_ draft: SupportMailDraft) throws -> String {
        let url = try #require(draft.mailtoURL)
        let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(parts.scheme == "mailto")
        #expect(parts.host == nil && parts.user == nil && parts.fragment == nil)
        #expect(SupportMailDraft.recipient == "eknow25@icloud.com")
        #expect(parts.path == SupportMailDraft.recipient)
        let items = try #require(parts.queryItems)
        #expect(items == [
            URLQueryItem(name: "subject", value: draft.subject),
            URLQueryItem(name: "body", value: draft.body)
        ])
        return url.absoluteString
    }
}

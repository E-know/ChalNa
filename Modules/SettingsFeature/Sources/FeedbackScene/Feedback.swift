import Foundation
import Models

public enum FeedbackCategory: String, CaseIterable, Sendable, Equatable {
    case bug
    case suggestion
    case other

    public var koreanName: String {
        switch self {
        case .bug:        return String(localized: "버그", bundle: AppLocalization.bundle, locale: AppLocalization.locale)
        case .suggestion: return String(localized: "제안", bundle: AppLocalization.bundle, locale: AppLocalization.locale)
        case .other:      return String(localized: "기타", bundle: AppLocalization.bundle, locale: AppLocalization.locale)
        }
    }
}

public struct SupportMailDraft: Equatable, Identifiable, Sendable {
    public let id = UUID()
    public static let recipient = "eknow25@icloud.com"
    public let subject: String
    public let body: String

    public init?(text: String, category: FeedbackCategory) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        // 사용자가 입력한 내용은 본문에만 넣고 앞뒤 공백과 줄바꿈도 그대로 둔다.
        self.subject = "[ChalNa] \(category.koreanName)"
        self.body = text
    }

    private static let maximumURLBytes = 1_800
    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    /// 기본 메일 앱으로 넘길 수 없을 만큼 긴 글은 복사용 원문과 앱 내 초안에 그대로 남는다.
    public var mailtoURL: URL? {
        guard body.utf8.count <= Self.maximumURLBytes,
              let title = subject.addingPercentEncoding(withAllowedCharacters: Self.unreserved),
              let message = body.addingPercentEncoding(withAllowedCharacters: Self.unreserved) else { return nil }
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = Self.recipient
        // 값만 각각 인코딩해 본문의 &, =, + 등이 필드 구분자나 공백이 되지 않도록 한다.
        components.percentEncodedQuery = "subject=\(title)&body=\(message)"
        guard let url = components.url, url.absoluteString.utf8.count <= Self.maximumURLBytes else { return nil }
        return url
    }
}

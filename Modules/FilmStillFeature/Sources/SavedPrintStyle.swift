import Models
import ComposableArchitecture
import Foundation

/// 장면, 제목, 원본 경로 등 특정 작품에 속하는 정보는 포함하지 않는다.
struct SavedPrintStyle: Equatable, Sendable {
    let format: FilmStillFormat
    let grade: FilmGrade
    let coverPaper: PrintPaper
    /// 직접 고른 표지(`custom`)의 색. 다른 표지는 nil 이다.
    let coverColor: PrintPaperColor?
    let stripPaper: FilmStripPaper

    init(format: FilmStillFormat, grade: FilmGrade, coverPaper: PrintPaper, coverColor: PrintPaperColor? = nil,
         stripPaper: FilmStripPaper) {
        self.format = format
        // 원본은 강도가 달라도 같은 스타일이다. 범위 밖의 값은 쓰기 단계에서 거절한다.
        self.grade = grade.style == .original && (0...100).contains(grade.intensity) ? FilmGrade() : grade
        self.coverPaper = coverPaper
        // 저장은 8비트라 미리 같은 값으로 맞춘다. 그래야 저장한 스타일과 지금 스타일이 같다고 본다.
        self.coverColor = coverPaper == .custom ? PrintPaperColor(hexString: (coverColor ?? .initial).hex) : nil
        self.stripPaper = stripPaper
    }
}

struct SavedPrintStyleClient: Sendable, DependencyKey {
    var read: @Sendable () -> SavedPrintStyle?
    var write: @Sendable (SavedPrintStyle?) -> Bool

    static let liveValue = Self(
        read: { SavedPrintStyleStore.read(from: defaults) },
        write: { SavedPrintStyleStore.write($0, to: defaults) }
    )

    private static var defaults: UserDefaults {
        #if DEBUG
        // 저장한 사용자 스타일과 분리된 UI 테스트 저장소를 재실행 사이에 유지한다.
        if let id = ProcessInfo.processInfo.environment["CHALNA_UI_TEST_STYLE_ID"],
           let uuid = UUID(uuidString: id),
           let isolated = UserDefaults(suiteName: "ChalNa.UITests.Styles." + uuid.uuidString) {
            return isolated
        }
        #endif
        return .standard
    }
    static let testValue = Self(read: { nil }, write: { _ in false })
}

extension DependencyValues {
    var savedPrintStyle: SavedPrintStyleClient {
        get { self[SavedPrintStyleClient.self] }
        set { self[SavedPrintStyleClient.self] = newValue }
    }
}

enum SavedPrintStyleStore {
    static let storageKey = "filmStill.savedPrintStyle"
    private static let version = 1

    // 편집 상태나 화면 모델에 속성이 추가되어도 기기에 저장되는 필드는 그대로 유지한다.
    private struct Record: Codable {
        let version: Int
        let format: String
        let style: String
        let intensity: Int
        let coverPaper: String
        let stripPaper: String
        /// 직접 고른 표지의 `RRGGBB`. 이전 기록에는 없다.
        let coverColor: String?
    }

    static func read(from defaults: UserDefaults = .standard) -> SavedPrintStyle? {
        guard let data = defaults.data(forKey: storageKey),
              let record = try? JSONDecoder().decode(Record.self, from: data),
              record.version == version, (0...100).contains(record.intensity),
              let format = FilmStillFormat(rawValue: record.format),
              let style = FilmPrint(rawValue: record.style),
              let coverPaper = PrintPaper(rawValue: record.coverPaper),
              let stripPaper = FilmStripPaper(rawValue: record.stripPaper) else { return nil }
        let coverColor = record.coverColor.flatMap(PrintPaperColor.init(hexString:))
        guard coverPaper != .custom || coverColor != nil else { return nil }
        return SavedPrintStyle(format: format, grade: FilmGrade(style: style, intensity: record.intensity),
                               coverPaper: coverPaper, coverColor: coverColor, stripPaper: stripPaper)
    }

    static func write(_ style: SavedPrintStyle?, to defaults: UserDefaults = .standard) -> Bool {
        guard let style else {
            defaults.removeObject(forKey: storageKey)
            return defaults.object(forKey: storageKey) == nil
        }
        guard (0...100).contains(style.grade.intensity) else { return false }
        let record = Record(version: version, format: style.format.rawValue, style: style.grade.style.rawValue,
                            intensity: style.grade.intensity, coverPaper: style.coverPaper.rawValue,
                            stripPaper: style.stripPaper.rawValue, coverColor: style.coverColor?.hex)
        guard let data = try? JSONEncoder().encode(record) else { return false }
        defaults.set(data, forKey: storageKey)
        return defaults.data(forKey: storageKey) == data
    }
}

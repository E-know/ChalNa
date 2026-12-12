import Models
import Foundation
import Testing
@testable import FilmStillFeature

struct SavedPrintStyleTests {
    private typealias Store = SavedPrintStyleStore

    private let style = SavedPrintStyle(format: .feed, grade: FilmGrade(style: .tide, intensity: 42),
                                        coverPaper: .ink, stripPaper: .light)

    private func withDefaults(_ test: (UserDefaults, String) throws -> Void) throws {
        let suite = "SavedPrintStyleTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try test(defaults, suite)
    }

    @Test func recordOnlyContainsVersionAndStyleScalars() throws {
        try withDefaults { defaults, suite in
            #expect(Store.read(from: defaults) == nil)
            try #require(Store.write(style, to: defaults))
            let record = try #require(defaults.data(forKey: Store.storageKey))
            let fields = try #require(try JSONSerialization.jsonObject(with: record) as? [String: Any])
            #expect(Set(fields.keys) == ["version", "format", "style", "intensity", "coverPaper", "stripPaper"])
            #expect(fields["version"] as? Int == 1)
            #expect(fields["format"] as? String == "feed")
            #expect(fields["style"] as? String == "tide")
            #expect(fields["intensity"] as? Int == 42)
            #expect(fields["coverPaper"] as? String == "ink")
            #expect(fields["stripPaper"] as? String == "white")
            #expect(defaults.persistentDomain(forName: suite)?.count == 1)
        }
    }

    @Test func everyFormatColorAndPaperRoundTripsIncludingIntensityLimits() throws {
        try withDefaults { defaults, _ in
            for format in FilmStillFormat.allCases {
                for color in FilmPrint.allCases {
                    for intensity in [0, 37, 100] {
                        for cover in PrintPaper.allCases {
                            for strip in FilmStripPaper.allCases {
                                let grade = FilmGrade(style: color, intensity: intensity)
                                let look = SavedPrintStyle(format: format, grade: grade, coverPaper: cover, stripPaper: strip)
                                #expect(look.grade.intensity == (color == .original ? 100 : intensity))
                                try #require(Store.write(look, to: defaults))
                                #expect(Store.read(from: defaults) == look)
                            }
                        }
                    }
                }
            }
        }
    }

    @Test func replacementAndDeletionSurviveReopeningWithoutChangingOtherKeys() throws {
        try withDefaults { defaults, suite in
            defaults.set("preserved", forKey: "unrelated")
            try #require(Store.write(style, to: defaults))
            let reopened = try #require(UserDefaults(suiteName: suite))
            #expect(Store.read(from: reopened) == style)
            let next = SavedPrintStyle(format: .story, grade: FilmGrade(), coverPaper: .none, stripPaper: .ink)
            try #require(Store.write(next, to: reopened))
            #expect(Store.read(from: defaults) == next)
            try #require(Store.write(nil, to: defaults))
            #expect(Store.read(from: reopened) == nil)
            #expect(reopened.object(forKey: Store.storageKey) == nil)
            #expect(Store.write(nil, to: reopened))
            #expect(defaults.string(forKey: "unrelated") == "preserved")
        }
    }

    @Test func invalidReplacementKeepsThePreviousRecord() throws {
        try withDefaults { defaults, _ in
            try #require(Store.write(style, to: defaults))
            let before = defaults.data(forKey: Store.storageKey)
            for color in [FilmPrint.original, .sunset] {
                for value in [-1, 101] {
                    let invalid = SavedPrintStyle(format: .story, grade: FilmGrade(style: color, intensity: value),
                                                  coverPaper: .white, stripPaper: .ink)
                    #expect(!Store.write(invalid, to: defaults))
                    #expect(defaults.data(forKey: Store.storageKey) == before)
                }
            }
        }
    }

    @Test func malformedAndUnknownValuesAreIgnoredWithoutRewritingThem() throws {
        try withDefaults { defaults, _ in
            try #require(Store.write(style, to: defaults))
            let data = try #require(defaults.data(forKey: Store.storageKey))
            let valid = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            let invalidFields: [(String, Any?)] = [
                ("version", 2), ("version", nil), ("format", "square"), ("style", "unavailable"),
                ("intensity", -1), ("intensity", 101), ("intensity", "50"), ("intensity", 2.5),
                ("coverPaper", "blue"), ("stripPaper", "ink"), ("stripPaper", nil)
            ]
            for (key, value) in invalidFields {
                var fields = valid
                fields[key] = value
                let invalid = try JSONSerialization.data(withJSONObject: fields)
                defaults.set(invalid, forKey: Store.storageKey)
                #expect(Store.read(from: defaults) == nil)
                #expect(defaults.data(forKey: Store.storageKey) == invalid)
            }
            defaults.set(Data([0xff, 0x00]), forKey: Store.storageKey)
            #expect(Store.read(from: defaults) == nil)
            defaults.set("wrong type", forKey: Store.storageKey)
            #expect(Store.read(from: defaults) == nil)
            try #require(Store.write(style, to: defaults))
            #expect(Store.read(from: defaults) == style)
        }
    }

    @Test func defaultTestClientNeverReadsOrWritesTheLiveStore() {
        let client = SavedPrintStyleClient.testValue
        #expect(client.read() == nil)
        #expect(!client.write(style))
        #expect(!client.write(nil))
    }
}

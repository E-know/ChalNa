import Foundation
import Testing
import CoreGraphics
import Models
import AppCore

struct EditSessionLabelTests {

    @Test func defaultLabelOnMiss() {
        let session = EditSession()
        let id = UUID()
        #expect(session.label(for: id) == .default)
        #expect(session.label(for: id).isVisible == false)
    }

    @Test func setAndReadLabel() {
        let session = EditSession()
        let id = UUID()
        var l = ClipLabel(text: "성산일출봉")
        l.position = CGPoint(x: 0.2, y: 0.8)
        session.setLabel(l, for: id)
        #expect(session.label(for: id) == l)
        #expect(session.label(for: id).isVisible == true)
    }

    @Test func replaceResetsLabels() {
        let session = EditSession()
        let id = UUID()
        session.setLabel(ClipLabel(text: "x"), for: id)
        session.replace(clips: [], title: "새 필름")
        #expect(session.label(for: id) == .default)
    }

    @Test func clearResetsLabels() {
        let session = EditSession()
        let id = UUID()
        session.setLabel(ClipLabel(text: "x"), for: id)
        session.clear()
        #expect(session.label(for: id) == .default)
    }

    @Test func reselectingUsesTheIncomingOrderAndKeepsEditsForRetainedClipIDsOnly() throws {
        let shared = ClipSourceLease(cleanup: {})
        let first = clip(lease: shared)
        var copy = clip(lease: shared)
        let removed = clip()
        let added = clip(lease: shared)
        let session = EditSession(title: "처음", clips: [first, removed, copy])
        let song = try lyrics()
        session.lyrics = song
        // 다음 선택에만 있는 ID에 오래된 값이 남아 있어도 새 장면에는 적용하지 않는다.
        for scene in [first, copy, removed, added] {
            session.rotations[scene.id] = .r90
            session.setLabel(ClipLabel(text: "원본"), for: scene.id)
            session.setTransform(ClipTransform(scale: 2), for: scene.id)
        }
        let framing = ClipTransform(scale: 1.5, offset: CGPoint(x: 0.1, y: -0.2))
        session.rotations[copy.id] = .r180
        session.setLabel(ClipLabel(text: "복제본"), for: copy.id)
        session.setTransform(framing, for: copy.id)
        copy.setTrimRange(0.5...2)

        session.continueEditing(clips: [copy, first, added], title: "다음")
        #expect(session.clips == [copy, first, added] && session.title == "다음")
        #expect(session.clips.first?.trimRange == 0.5...2)
        #expect(session.lyrics == song)
        #expect(session.rotations == [first.id: .r90, copy.id: .r180])
        #expect(session.labels == [first.id: ClipLabel(text: "원본"), copy.id: ClipLabel(text: "복제본")])
        #expect(session.transforms == [first.id: ClipTransform(scale: 2), copy.id: framing])

        // 한 번 제외한 장면을 다시 넣어도 지난 편집이 되살아나지 않는다.
        session.continueEditing(clips: [added, removed], title: "마지막")
        #expect(session.lyrics == song && session.title == "마지막")
        #expect(session.labels.isEmpty && session.rotations.isEmpty && session.transforms.isEmpty)
    }

    @Test(arguments: [false, true])
    func replacingEveryClipClearsLyricsEvenWhenTheFileAndDateMatch(empty: Bool) throws {
        let shared = ClipSourceLease(cleanup: {})
        let old = clip(lease: shared)
        let replacement = clip(lease: shared)
        let session = EditSession(title: "이전", clips: [old])
        session.lyrics = try lyrics()
        session.cycleRotation(for: old.id)
        session.setLabel(ClipLabel(text: "기존"), for: old.id)
        session.setTransform(ClipTransform(scale: 2), for: old.id)
        let selection: [Clip] = empty ? [] : [replacement]
        session.continueEditing(clips: selection, title: "새 선택")
        #expect(session.clips == selection && session.title == "새 선택")
        #expect(session.lyrics == nil)
        #expect(session.rotations.isEmpty && session.labels.isEmpty && session.transforms.isEmpty)
    }

    @Test func removingASourceReleasesOnlyItsFinalOwnedCopy() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        let shared = folder.appendingPathComponent("shared.mov")
        let removed = folder.appendingPathComponent("removed.mov")
        let original = folder.appendingPathComponent("original.mov")
        for url in [shared, removed, original] { try Data([1, 2, 3]).write(to: url) }

        // 세션 외부에는 URL만 남기고 파일의 수명은 ClipSourceLease에 맡긴다.
        let session = autoreleasepool {
            let common = ClipSourceLease { try? FileManager.default.removeItem(at: shared) }
            let other = ClipSourceLease { try? FileManager.default.removeItem(at: removed) }
            return EditSession(clips: [clip(url: shared, lease: common), clip(url: shared, lease: common),
                                       clip(url: removed, lease: other), clip(url: original)])
        }
        session.continueEditing(clips: [session.clips[1]], title: "복제본만")
        #expect(!files.fileExists(atPath: removed.path))
        #expect(files.fileExists(atPath: shared.path) && files.fileExists(atPath: original.path))
        session.continueEditing(clips: [], title: "")
        #expect(!files.fileExists(atPath: shared.path))
        #expect(try Data(contentsOf: original) == Data([1, 2, 3]))
    }

    private func clip(url: URL = URL(fileURLWithPath: "/scene.mov"), lease: ClipSourceLease? = nil) -> Clip {
        Clip(kind: .photo, capturedAt: .distantPast, duration: 3, preset: .cafe,
             videoURL: url, hasCaptureDate: false, lease: lease)
    }

    private func lyrics() throws -> FilmLyrics {
        let track = try #require(LyricsTrack(id: 1, title: "곡", artist: "가수", album: "",
                                             duration: 10, syncedLyrics: "[00:01] 한 줄"))
        return try #require(FilmLyrics(track: track, startSeconds: 1))
    }
}

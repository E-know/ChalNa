import Foundation
@testable import PhotosService
import Testing

struct PickerWorkspaceTests {
    // 앱 시작용 API는 호출하지 않는다. 각 테스트에서 생성한 디렉터리 하나만 검사한다.
    private func withRoot(_ test: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try test(root)
    }

    private func folder(in root: URL, name: String = "picked-\(UUID().uuidString)") throws -> URL {
        let directory = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        return directory
    }

    @discardableResult
    private func file(in directory: URL, name: String = "\(UUID().uuidString).mov") throws -> URL {
        let url = directory.appendingPathComponent(name)
        try Data([42]).write(to: url, options: .withoutOverwriting)
        return url
    }

    @Test func removesOnlyEmptyOrRecognizedImportDirectories() throws {
        try withRoot { root in
            let empty = try folder(in: root)
            let movie = try folder(in: root)
            try file(in: movie, name: "\(UUID().uuidString).MP4")
            let live = try folder(in: root)
            try file(in: live)
            try file(in: live, name: "\(UUID().uuidString).heic")
            let completed = try file(in: root, name: "chalNa-\(UUID().uuidString).mp4")
            let normal = try file(in: root)
            let matchingFile = try file(in: root, name: "picked-\(UUID().uuidString)")
            let other = try folder(in: root, name: "app-films")
            let otherMovie = try file(in: other)

            let cleanup = PickerWorkspace.prepareCleanup(in: root)
            cleanup()
            cleanup()
            for removed in [empty, movie, live] {
                #expect(!FileManager.default.fileExists(atPath: removed.path))
            }
            for kept in [completed, normal, matchingFile, otherMovie] {
                #expect(try Data(contentsOf: kept) == Data([42]))
            }
        }
    }

    @Test func malformedNamesHiddenFilesAndUnexpectedStructuresKeepTheWholeDirectory() throws {
        try withRoot { root in
            let uuid = UUID().uuidString
            var kept: [URL] = []
            for name in ["picked-", "picked-not-a-uuid", "picked-\(uuid)-old", "picked-\(uuid).mov",
                         "my-picked-\(uuid)", "picked-\(uuid.dropLast())", "picked-\(uuid.replacingOccurrences(of: "-", with: ""))"] {
                kept.append(try file(in: folder(in: root, name: name)))
            }
            for name in ["notes.mov", ".hidden", "\(uuid)", "\(uuid).", "\(uuid).mp4.partial", "\(uuid).txt", "\(uuid)..jpeg"] {
                let mixed = try folder(in: root)
                kept.append(try file(in: mixed))
                kept.append(try file(in: mixed, name: name))
            }
            let nested = try folder(in: root)
            kept.append(try file(in: nested))
            kept.append(try file(in: folder(in: nested, name: "\(uuid).mov")))
            let crowded = try folder(in: root)
            for _ in 0..<3 { kept.append(try file(in: crowded)) }

            PickerWorkspace.prepareCleanup(in: root)()
            for original in kept {
                #expect(try Data(contentsOf: original) == Data([42]))
            }
        }
    }

    @Test func ignoresSymbolicLinksAtAllLevelsAndHardLinkedFiles() throws {
        try withRoot { root in
            let manager = FileManager.default
            let target = try folder(in: root, name: "kept")
            let destination = try file(in: target)
            let folderLink = root.appendingPathComponent("picked-\(UUID().uuidString)")
            try manager.createSymbolicLink(at: folderLink, withDestinationURL: target)
            let mixed = try folder(in: root)
            let untouched = try file(in: mixed)
            let fileLink = mixed.appendingPathComponent("\(UUID().uuidString).mov")
            try manager.createSymbolicLink(at: fileLink, withDestinationURL: destination)
            let hardLink = try folder(in: root).appendingPathComponent("\(UUID().uuidString).mov")
            try manager.linkItem(at: destination, to: hardLink)
            let child = try folder(in: target)
            let nestedMovie = try file(in: child)

            PickerWorkspace.prepareCleanup(in: root)()
            PickerWorkspace.prepareCleanup(in: folderLink)()
            for link in [folderLink, fileLink] {
                #expect(try manager.destinationOfSymbolicLink(atPath: link.path).isEmpty == false)
            }
            for protected in [destination, untouched, nestedMovie, hardLink] {
                #expect(try Data(contentsOf: protected) == Data([42]))
            }
        }
    }

    @Test func defersNewAndReplacedContentUntilAnotherLaunch() throws {
        try withRoot { root in
            let manager = FileManager.default
            let old = try folder(in: root)
            try file(in: old)
            let changed = try folder(in: root)
            let first = try file(in: changed)
            let replaced = try folder(in: root)
            let prior = try file(in: replaced)
            let removed = try folder(in: root)
            let original = try file(in: removed)
            let cleanup = PickerWorkspace.prepareCleanup(in: root)

            let fresh = try file(in: folder(in: root))
            let second = try file(in: changed)
            let saved = root.appendingPathComponent("saved")
            try manager.moveItem(at: prior, to: saved)
            let replacement = try file(in: replaced, name: prior.lastPathComponent)
            let renamed = root.appendingPathComponent("renamed", isDirectory: true)
            try manager.moveItem(at: removed, to: renamed)
            let reused = try file(in: folder(in: root, name: removed.lastPathComponent), name: original.lastPathComponent)

            cleanup()
            #expect(!manager.fileExists(atPath: old.path))
            for kept in [fresh, first, second, saved, replacement, renamed.appendingPathComponent(original.lastPathComponent), reused] {
                #expect(try Data(contentsOf: kept) == Data([42]))
            }
        }
    }

    @Test func cleanupNeverTraversesALinkSubstitutedAfterTheSnapshot() throws {
        try withRoot { root in
            let manager = FileManager.default
            let original = try folder(in: root)
            let movie = try file(in: original)
            let alias = root.appendingPathComponent(original.lastPathComponent)
            let target = root.appendingPathComponent("elsewhere", isDirectory: true)
            let cleanup = PickerWorkspace.prepareCleanup(in: root)
            try manager.moveItem(at: original, to: target)
            try manager.createSymbolicLink(at: alias, withDestinationURL: target)
            cleanup()
            #expect(try Data(contentsOf: target.appendingPathComponent(movie.lastPathComponent)) == Data([42]))
            #expect(try manager.destinationOfSymbolicLink(atPath: alias.path).isEmpty == false)
        }
    }

    @Test func concurrentRepeatedCleanupOnlyTouchesTheInitialCandidates() throws {
        try withRoot { root in
            let previous = try (0..<8).map { _ in try file(in: folder(in: root)) }
            let cleanup = PickerWorkspace.prepareCleanup(in: root)
            let pending = try file(in: folder(in: root))
            DispatchQueue.concurrentPerform(iterations: 4) { _ in cleanup() }
            for file in previous {
                #expect(!FileManager.default.fileExists(atPath: file.path))
            }
            #expect(try Data(contentsOf: pending) == Data([42]))
        }
    }
}

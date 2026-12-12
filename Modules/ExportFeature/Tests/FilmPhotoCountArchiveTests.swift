import AppCore
import FilmLibrary
import Foundation
import Models
import SwiftData
import Testing

@MainActor
struct FilmPhotoCountArchiveTests {
    @Test func previousLibraryOpensWithoutRewritingMovieLinksOrThumbnails() async throws {
        let files = FileManager.default
        let documents = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = documents.appendingPathComponent("library.store")
        let id = UUID()
        let filename = "app-films/\(id.uuidString).mp4"
        let url = documents.appendingPathComponent(filename)
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? files.removeItem(at: documents) }
        let bytes = Data([3, 5, 7])
        try bytes.write(to: url)
        let createdAt = Date(timeIntervalSince1970: 1_700_000_000)
        let thumbnail = Data(repeating: 0x3C, count: 1_200_000)

        // 실제 파일 기반 이전 스키마를 닫고 새 앱과 같은 자동 마이그레이션으로 연다.
        try autoreleasepool {
            let configuration = ModelConfiguration(url: store, cloudKitDatabase: .none)
            let old = try ModelContainer(for: PhotoCountLegacySchema.Film.self, configurations: configuration)
            let writer = ModelContext(old)
            writer.insert(PhotoCountLegacySchema.Film(id: id, createdAt: createdAt, filename: filename,
                                                       thumbnail: thumbnail))
            try writer.save()
        }
        let configuration = ModelConfiguration(url: store, cloudKitDatabase: .none)
        let current = try ModelContainer(for: Film.self, configurations: configuration)
        let records = try current.mainContext.fetch(FetchDescriptor<Film>())
        try #require(records.count == 1)
        let record = records[0]
        #expect(record.photoCount == 0)
        #expect(record.id == id && record.movieFilename == filename)
        #expect(record.title == "이전 필름" && record.createdAt == createdAt)
        #expect(record.thumbnailData == thumbnail && record.photoAssetIdentifier == "original-photo")
        #expect(record.totalDurationSeconds == 7.5)
        let archive = SwiftDataFilmArchive(container: current, documents: documents)
        var reader = archive.films().makeAsyncIterator()
        let snapshot = try await reader.next()
        let film = try #require(snapshot?.first)
        #expect(film.photoCount == 0 && film.videoCount == 2)
        #expect(film.liveCount == 1 && film.clipCount == 3)
        #expect(film.appMovieURL?.standardizedFileURL == url.standardizedFileURL)
        #expect(try Data(contentsOf: url) == bytes)
    }

    @Test(arguments: [0, 2, 4])
    func photoCountSurvivesSavingRetryAndReadingTheLibrary(_ photos: Int) async throws {
        let files = FileManager.default
        let documents = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: documents, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: documents) }
        let url = documents.appendingPathComponent("export.mp4")
        try Data([1, 2, 3]).write(to: url)
        let container = try ModelContainer(for: Film.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let archive = SwiftDataFilmArchive(container: container, documents: documents)
        let live = photos == 4 ? 0 : 1
        let entry = FilmArchiveEntry(id: UUID(), title: "장면", createdAt: .now, thumbnail: Data([9]),
                                     clipCount: 4, liveCount: live, duration: 12, photoCount: photos)
        _ = try await archive.archive(entry, photoAssetIdentifier: nil, coverSource: url, keepAppCopy: true)
        _ = try await archive.archive(entry, photoAssetIdentifier: "saved-photo", coverSource: url, keepAppCopy: true)

        let readerContext = ModelContext(container)
        let savedCounts = try readerContext.fetch(FetchDescriptor<Film>()).map(\.photoCount)
        #expect(savedCounts == [photos])
        var reader = archive.films().makeAsyncIterator()
        let snapshot = try await reader.next()
        let film = try #require(snapshot?.first)
        #expect(film.id == entry.id && film.photoAssetIdentifier == "saved-photo" && film.appMovieURL != nil)
        #expect(film.clipCount == 4 && film.liveCount == live && film.photoCount == photos)
        #expect(film.videoCount == 4 - live - photos)
    }

    @Test func legacyCallersKeepTheirExistingVideoCounts() {
        let entry = FilmArchiveEntry(id: UUID(), title: "필름", createdAt: .now, thumbnail: nil,
                                     clipCount: 4, liveCount: 1, duration: 10)
        let film = ArchivedFilm(id: entry.id, title: entry.title, createdAt: entry.createdAt, thumbnailData: nil,
                                clipCount: entry.clipCount, liveCount: entry.liveCount, totalDurationSeconds: entry.duration)
        #expect(entry.photoCount == 0 && film.photoCount == 0 && film.videoCount == 3)
    }
}

/// 사진 장면 도입 직전의 영구 저장 속성만 복제한다. 새 속성을 여기에 추가하지 않는다.
enum PhotoCountLegacySchema {
    @Model
    final class Film {
        @Attribute(.unique) var id: UUID
        var title: String
        var createdAt: Date
        var movieFilename: String?
        var photoAssetIdentifier: String?
        @Attribute(.externalStorage) var thumbnailData: Data?
        var clipCount: Int
        var liveCount: Int
        var totalDurationSeconds: Double

        init(id: UUID, createdAt: Date, filename: String, thumbnail: Data) {
            self.id = id
            self.title = "이전 필름"
            self.createdAt = createdAt
            self.movieFilename = filename
            self.photoAssetIdentifier = "original-photo"
            self.thumbnailData = thumbnail
            self.clipCount = 3
            self.liveCount = 1
            self.totalDurationSeconds = 7.5
        }
    }
}

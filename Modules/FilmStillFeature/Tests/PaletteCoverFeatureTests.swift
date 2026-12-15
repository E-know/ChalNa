import ComposableArchitecture
import CoreGraphics
import Foundation
import Models
import Testing
@testable import FilmStillFeature

@MainActor
@Suite(.serialized)
struct PaletteCoverFeatureTests {
    @Test func replacingLegacyStyleWithPaletteRebuildsTheCoverForAnotherFilm() async throws {
        let suite = "PaletteCoverFeatureTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = SavedPrintStyleStore.storageKey
        let legacy = #"{"version":1,"format":"feed","style":"tide","intensity":42,"coverPaper":"ink","stripPaper":"black"}"#
        defaults.set(Data(legacy.utf8), forKey: key)
        let client = SavedPrintStyleClient(
            read: {
                guard let storage = UserDefaults(suiteName: suite) else { return nil }
                return SavedPrintStyleStore.read(from: storage)
            },
            write: { style in
                guard let storage = UserDefaults(suiteName: suite) else { return false }
                return SavedPrintStyleStore.write(style, to: storage)
            }
        )
        @MainActor func editor(_ filename: String, title: String) -> StoreOf<FilmStillFeature> {
            let url = URL(fileURLWithPath: "/tmp/\(filename)")
            return Store(initialState: FilmStillFeature.State(url: url, title: title)) {
                FilmStillFeature()
            } withDependencies: {
                $0.savedPrintStyle = client
                $0.continuousClock = ContinuousClock()
                $0.stillSource = { Self.source(url: $0) }
            }
        }

        let first = editor("sea.mov", title: "바다")
        await first.send(.task).finish()
        #expect(first.savedStyle?.coverPaper == .ink)
        await first.send(.applyStyle).finish()
        #expect(first.cover.paper == .ink && first.strip?.paper == .ink)
        await first.send(.coverEditorChanged(true)).finish()
        await first.send(.coverPaperSelected(.palette)).finish()
        let palette = SavedPrintStyle(format: .feed, grade: .init(style: .tide, intensity: 42),
                                      coverPaper: .palette, stripPaper: .ink)
        #expect(first.currentStyle == palette)
        #expect(first.jpeg == Data("sea.mov/0.0/feed/tide/42/palette/바다".utf8))
        let request = first.requestID
        first.send(.bookmarkStyle)
        first.send(.coverPaperSelected(.palette))
        #expect(first.savedStyle == palette && first.requestID == request)
        let record = try #require(defaults.data(forKey: key))
        let fields = try #require(try JSONSerialization.jsonObject(with: record) as? [String: Any])
        #expect(fields["coverPaper"] as? String == "palette")
        #expect(Set(fields.keys) == ["version", "format", "style", "intensity", "coverPaper", "stripPaper"])

        let second = editor("sunset.mov", title: "노을")
        await second.send(.task).finish()
        #expect(second.savedStyle == palette && second.cover.paper == .none)
        await second.send(.seek(2.5)).finish()
        let before = second.requestID
        await second.send(.applyStyle).finish()
        #expect(second.requestID == before + 1)
        #expect(second.jpeg == Data("sunset.mov/2.5/feed/tide/42/palette/노을".utf8))
        #expect(second.currentStyle == palette && second.cover.title == "노을")
        await second.send(.coverEditorChanged(true)).finish()
        await second.send(.coverPaperSelected(.white)).finish()
        second.send(.bookmarkStyle)
        first.send(.refreshStyle)
        #expect(first.savedStyle?.coverPaper == .white)
        #expect(first.currentStyle == palette && first.requestID == request)
        await first.send(.applyStyle).finish()
        #expect(first.jpeg == Data("sea.mov/0.0/feed/tide/42/white/바다".utf8))
    }

    @Test(arguments: [2, 3])
    func titlelessPaletteUsesLatestCropAndGradeForSharedAndSavedPages(count: Int) async throws {
        let photos = try makePhotos(count)
        let batches = LockIsolated<[[Data]]>([])
        let singles = LockIsolated<[Data]>([])
        let store = Store(initialState: FilmStillFeature.State(photos: photos)) { FilmStillFeature() } withDependencies: {
            $0.photoPrintSource = { Self.source(photoID: $0.id) }
            $0.continuousClock = ContinuousClock()
            $0.seriesWriter = { images in
                batches.withValue { $0.append(images) }
                return .saved
            }
            $0.stillWriter = { image in
                singles.withValue { $0.append(image) }
                return .ok(localIdentifier: "still")
            }
        }
        await store.send(.task).finish()
        await store.send(.coverEditorChanged(true)).finish()
        await store.send(.coverPaperSelected(.palette)).finish()
        await store.send(.coverEditorChanged(false)).finish()
        let last = count - 1
        store.send(.selectFrame(last))
        await store.send(.cellFramingChanged(PrintCellFraming(y: 0.75))).finish()
        await store.send(.formatSelected(.feed)).finish()
        await store.send(.gradingChanged(true)).finish()
        await store.send(.printSelected(.silver)).finish()
        await store.send(.intensityChanged(63)).finish()
        #expect(store.jpeg == Data("strip/\(count)/0.75/feed/silver/63/palette/".utf8))
        await store.send(.saveTapped).finish()
        #expect(singles.value == store.renderedJPEGs && store.saveStatus == .saved)

        await store.send(.seriesModeChanged(true)).finish()
        #expect(store.saveStatus == .idle && store.selectedIndex == last)
        await store.send(.coverEditorChanged(true)).finish()
        let replacing = store.send(.coverPaperSelected(.white))
        let staleID = store.requestID
        let latest = store.send(.coverPaperSelected(.palette))
        store.send(.seriesRendered(staleID, Array(repeating: Data([90]), count: count)))
        store.send(.saveTapped)
        #expect(store.seriesJPEGs.isEmpty && store.jpeg == nil && batches.value.isEmpty)
        await replacing.finish()
        await latest.finish()
        let expected = (0..<count).map { Data("page/\($0)/feed/silver/63/palette/".utf8) }
        #expect(store.seriesJPEGs == expected && store.jpeg == expected[last])
        let shared = SharedStill.numbered(store.seriesJPEGs)
        store.send(.selectFrame(0))
        await store.send(.saveTapped).finish()
        #expect(store.jpeg == expected.first)
        #expect(batches.value == [shared.map(\.data)])
        #expect(store.saveStatus == .saved)

        await store.send(.stripModeChanged(false)).finish()
        await store.send(.photoSelected(last)).finish()
        #expect(store.jpeg == Data("photo/\(Double(last))/feed/silver/63/palette/".utf8))
        let preview = try #require(store.jpeg)
        await store.send(.saveTapped).finish()
        #expect(singles.value.last == SharedStill(data: preview).data)
        #expect(store.cover.title.isEmpty && store.renderStrip?.frames.last?.cell.y == 0.75)
    }

    @Test func panoramaWritesOnlyBorderlessPagesAndRebuildsPaletteWithTheNewGradeOnReturn() async throws {
        let photos = try makePhotos(1)
        let writes = LockIsolated<[[Data]]>([])
        let store = Store(initialState: FilmStillFeature.State(photos: photos)) { FilmStillFeature() } withDependencies: {
            $0.photoPrintSource = { Self.source(photoID: $0.id) }
            $0.seriesWriter = { images in
                writes.withValue { $0.append(images) }
                return .saved
            }
        }
        await store.send(.task).finish()
        await store.send(.coverEditorChanged(true)).finish()
        await store.send(.coverPaperSelected(.palette)).finish()
        #expect(store.jpeg == Data("photo/0.0/story/original/100/palette/".utf8))
        await store.send(.panoramaChanged(true)).finish()
        await store.send(.gradingChanged(true)).finish()
        await store.send(.printSelected(.sunset)).finish()
        await store.send(.saveTapped).finish()
        #expect(writes.value == [[Data("panorama/0/sunset".utf8), Data("panorama/1/sunset".utf8)]])
        await store.send(.panoramaChanged(false)).finish()
        #expect(store.isDesigningCover && store.cover.paper == .palette)
        #expect(store.jpeg == Data("photo/0.0/story/sunset/100/palette/".utf8))
        #expect(store.saveStatus == .idle && store.seriesJPEGs.isEmpty)
    }

    private func makePhotos(_ count: Int) throws -> PrintPhotoSet {
        let context = try #require(CGContext(data: nil, width: 12, height: 8, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try #require(context.makeImage())
        return try PrintPhotoSet(images: Array(repeating: image, count: count),
                                 thumbnails: (0..<count).map { Data([UInt8($0)]) })
    }

    // 각 결과에 렌더러가 받은 입력을 남겨 다른 작품이나 이전 요청의 JPEG 재사용을 검출한다.
    private nonisolated static func source(url: URL? = nil, photoID: UUID? = nil) -> FilmStillSource {
        let token: @Sendable (String, FilmStillFormat, FilmGrade, PrintCover) -> Data = { key, format, grade, cover in
            Data("\(key)/\(format.rawValue)/\(grade.style.rawValue)/\(grade.intensity)/\(cover.paper.rawValue)/\(cover.title)".utf8)
        }
        return FilmStillSource(
            url: url, photoID: photoID, duration: { 6 },
            jpeg: { key, format, grade, cover in
                token("\(url?.lastPathComponent ?? "photo")/\(key)", format, grade, cover)
            },
            stripJPEG: { strip, format, grade, cover in
                let last = try #require(strip.frames.last)
                return token("strip/\(strip.frames.count)/\(last.cell.y)", format, grade, cover)
            },
            seriesJPEGs: { strip, format, grade, cover in
                strip.frames.map { token("page/\(Int($0.seconds))", format, grade, cover) }
            },
            panoramaJPEGs: { count, _, grade in
                (0..<count).map { Data("panorama/\($0)/\(grade.style.rawValue)".utf8) }
            },
            swatches: { _ in FilmPrint.allCases.map { _ in Data([1]) } },
            thumbnails: { count in Array(repeating: Data([2]), count: count) }
        )
    }
}

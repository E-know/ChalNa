import AppCore
import ComposableArchitecture
import CoreGraphics
import Foundation
import Models
import Testing
@testable import FilmStillFeature

/// 사진 앱에 저장했거나 공유한 라이브 포토카드는 홈에 보이도록 앱 보관함에도 남긴다.
/// 남기는 파일은 내보낸 것과 같다 — 영상으로 내보냈으면 영상, 사진이면 정지 인화(JPEG).
@MainActor
@Suite(.serialized)
struct PhotocardArchiveFeatureTests {
    private final class Archive: PhotocardArchiving, @unchecked Sendable {
        let files = LockIsolated<[(PhotocardFile, Int)]>([])
        func archive(_ file: PhotocardFile, photoCount: Int) async throws {
            files.withValue { $0.append((file, photoCount)) }
        }
    }

    private static let movie = URL(fileURLWithPath: "/tmp/ChalNa-card.mp4")

    /// `live` 가 false 면 Live Photo가 없는 사진 세 장이라 결과는 정지 인화(JPEG)다.
    private func store(live: Bool, archive: any PhotocardArchiving,
                       stillResult: FilmPhotoSaveResult = .ok(localIdentifier: "card"),
                       renderer: LockIsolated<AnyObject?> = LockIsolated(nil)) throws -> TestStoreOf<FilmStillFeature> {
        let images = try (0..<3).map { index in
            let bitmap = try #require(CGContext(data: nil, width: 16 + index, height: 17, bitsPerComponent: 8, bytesPerRow: 0,
                                                space: CGColorSpaceCreateDeviceRGB(),
                                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            return try #require(bitmap.makeImage())
        }
        let input = try PrintPhotoSet(images: images, thumbnails: (1...3).map { Data([UInt8($0)]) },
                                      livePhotos: (0..<3).map { _ in live ? PickedPrintPhoto(NSItemProvider()) : nil })
        let pages = input.thumbnails
        // 실제 소스처럼 클로저가 렌더러를 잡는다. 편집기가 소스를 만들 때 상자에서 꺼내, 소스만 렌더러를 잡게 한다.
        let makeSource: @Sendable () -> FilmStillSource = {
            let held = renderer.withValue { value in
                defer { value = nil }
                return value
            }
            var source = FilmStillSource(url: nil, photoID: input.id, duration: { throw CocoaError(.featureUnsupported) },
                                         jpeg: { key, _, _, _ in withExtendedLifetime(held) { pages[Int(key)] } },
                                         stripJPEG: { _, _, _, _ in Data([42]) },
                                         seriesJPEGs: { _, _, _, _ in pages }, swatches: { _ in [] }, thumbnails: { _ in [] })
            source.motion = { _, _ in
                MotionPrintOutput(pages: [.init(url: Self.movie, poster: Data([9]), period: 90, frames: 180)],
                                  windows: [1.0...4.0])
            }
            source.motionFolder = URL(fileURLWithPath: "/tmp/motion-live")
            return source
        }
        let clips = Dictionary(uniqueKeysWithValues: input.photoIDs.map {
            ($0, live ? URL?.some(URL(fileURLWithPath: "/tmp/\($0).mov")) : URL?.none)
        })
        let store = TestStore(initialState: FilmStillFeature.State(photos: input, clips: clips)) {
            FilmStillFeature()
        } withDependencies: {
            $0.continuousClock = ImmediateClock()
            $0.photoPrintSource = { _ in makeSource() }
            $0.stillWriter = { _ in stillResult }
            $0.videoWriter = { _ in .ok(localIdentifier: "video") }
            $0.photocardArchive = archive
        }
        store.exhaustivity = .off
        return store
    }

    @Test func savedVideoCardIsArchivedAsTheVideo() async throws {
        let archive = Archive()
        let store = try store(live: true, archive: archive)
        await store.send(.task)
        await store.receive(\.frameRendered)
        await store.send(.saveTapped)
        await store.receive(\.motionRendered)
        await store.receive(\.saveFinished)
        await store.finish()
        #expect(store.state.isPhotocardDone)
        #expect(archive.files.value.map(\.0) == [.video(Self.movie)])
        #expect(archive.files.value.map(\.1) == [3])
    }

    @Test func savedStillCardIsArchivedAsTheJPEG() async throws {
        let archive = Archive()
        let store = try store(live: false, archive: archive)
        await store.send(.task)
        await store.receive(\.frameRendered)
        #expect(!store.state.isMotionOutput)
        await store.send(.saveTapped)
        await store.receive(\.saveFinished)
        await store.finish()
        #expect(archive.files.value.map(\.0) == [.photo(Data([42]))])
    }

    @Test func sharedCardIsArchivedOnce() async throws {
        let archive = Archive()
        let store = try store(live: false, archive: archive)
        await store.send(.task)
        await store.receive(\.frameRendered)
        await store.send(.shareTapped)
        #expect(store.state.sharing?.photo == Data([42]))
        await store.send(.shareFinished(completed: true))
        await store.send(.shareFinished(completed: true))
        await store.finish()
        #expect(archive.files.value.map(\.0) == [.photo(Data([42]))])
    }

    /// 영상은 렌더러의 임시 폴더에 있다. `홈으로` 가 편집기를 닫아도 보관이 끝날 때까지 렌더러가 살아 있어야 한다.
    @Test func rendererOutlivesTheEditorUntilTheCardIsArchived() async throws {
        final class Renderer {}
        final class GatedArchive: PhotocardArchiving, @unchecked Sendable {
            let gate: AsyncStream<Void>
            init(gate: AsyncStream<Void>) { self.gate = gate }
            func archive(_ file: PhotocardFile, photoCount: Int) async throws {
                for await _ in gate { return }
            }
        }
        let (gate, open) = AsyncStream<Void>.makeStream()
        weak var released: Renderer?
        let box = LockIsolated<AnyObject?>(nil)
        do {
            let renderer = Renderer()
            released = renderer
            box.setValue(renderer)
        }
        let store = try store(live: true, archive: GatedArchive(gate: gate), renderer: box)
        await store.send(.task)
        await store.receive(\.frameRendered)
        await store.send(.saveTapped)
        await store.receive(\.motionRendered)
        await store.receive(\.saveFinished)
        // `홈으로` — 편집기가 상태를 비운다.
        await store.send(.cancelTapped)
        #expect(store.state.source == nil)
        #expect(released != nil)
        open.yield()
        open.finish()
        await store.finish()
        #expect(released == nil)
    }

    @Test func cardIsNotArchivedWhenNothingWasExported() async throws {
        let archive = Archive()
        let store = try store(live: false, archive: archive, stillResult: .failed("x"))
        await store.send(.task)
        await store.receive(\.frameRendered)
        await store.send(.saveTapped)
        await store.receive(\.saveFinished)
        await store.send(.shareTapped)
        await store.send(.shareFinished(completed: false))
        await store.finish()
        #expect(archive.files.value.isEmpty)
    }
}

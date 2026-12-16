import ComposableArchitecture
import CoreGraphics
import Foundation
import Testing
@testable import FilmStillFeature

/// 라이브 포토카드의 사진 고르기 → 사진 확인.
/// 선택기가 목록 전체를 다시 보내도 사진을 한 번만 읽는지, 바꾸기가 자리를 지키는지,
/// 미리 읽은 쌍 영상이 편집기로 그대로 넘어가는지를 본다.
@MainActor
@Suite(.serialized)
struct PrintPhotoPickingTests {
    private static func image() throws -> CGImage {
        let bitmap = try #require(CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try #require(bitmap.makeImage())
    }

    /// 사진 앱 식별자가 `id` 인 선택 항목.
    private static func item(_ id: String) -> PickedPrintPhoto {
        PickedPrintPhoto(NSItemProvider(), assetID: id)
    }

    /// 식별자가 `L` 로 시작하면 Live Photo다.
    private static func isLive(_ item: PickedPrintPhoto) -> Bool { item.assetID?.hasPrefix("L") == true }

    private final class Calls: Sendable {
        let photos = LockIsolated<[String]>([])
        let clips = LockIsolated<[String]>([])
        /// 한 번 실패시킬 사진.
        let failOnce = LockIsolated<Set<String>>([])
        /// 쌍 영상을 받지 못하는 사진.
        let offline = LockIsolated<Set<String>>([])
    }

    private func picking(_ calls: Calls, folder: URL) throws -> StoreOf<PrintPhotoPicking> {
        let image = try Self.image()
        return Store(initialState: PrintPhotoPicking.State(folder: folder)) { PrintPhotoPicking() } withDependencies: {
            $0.printPhotoLoader = { item in
                let id = item.assetID ?? ""
                calls.photos.withValue { $0.append(id) }
                let fail = calls.failOnce.withValue { $0.remove(id) != nil }
                if fail { throw CocoaError(.fileReadCorruptFile) }
                return PrintPhotoSet.Photo(image: image, thumbnail: Data(id.utf8),
                                           livePhoto: Self.isLive(item) ? item : nil)
            }
            $0.printMotionLoader = { item, folder in
                let id = item.assetID ?? ""
                calls.clips.withValue { $0.append(id) }
                guard !calls.offline.value.contains(id) else { return nil }
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let url = folder.appendingPathComponent("\(id).mov")
                try? Data(id.utf8).write(to: url)
                return url
            }
        }
    }

    private static func folder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("PrintPhotoPickingTests-\(UUID().uuidString)")
    }

    @Test func pickerSelectionFollowsTheOrderAndReadsEachPhotoOnce() async throws {
        let calls = Calls()
        let store = try picking(calls, folder: Self.folder())
        let (a, b, c) = (Self.item("a"), Self.item("b"), Self.item("c"))

        await store.send(.pickerChanged([a, b])).finish()
        #expect(store.ids == ["a", "b"] && store.missing == 1 && !store.canContinue)
        // 두 장이면 다음으로 가지 않는다.
        store.send(.nextTapped)
        #expect(!store.isConfirming)

        // 선택기는 매번 목록 전체를 보낸다. 새 사진만 읽는다.
        await store.send(.pickerChanged([a, b, c])).finish()
        #expect(store.ids == ["a", "b", "c"] && store.canContinue && store.canMake)
        await store.send(.pickerChanged([b, c, a])).finish()
        #expect(store.ids == ["b", "c", "a"])
        #expect(calls.photos.value.sorted() == ["a", "b", "c"])

        store.send(.nextTapped)
        #expect(store.isConfirming)
        // 선택기에서 한 장을 풀어 3장 아래로 내려가면 확인 화면을 닫는다.
        await store.send(.pickerChanged([b, c])).finish()
        #expect(!store.isConfirming)
    }

    @Test func traySlotsRemovePhotosAndTheSelectionStopsAtFour() async throws {
        let calls = Calls()
        let folder = Self.folder()
        let store = try picking(calls, folder: folder)
        let items = ["La", "b", "c", "d", "e"].map(Self.item)

        await store.send(.pickerChanged(items)).finish()
        #expect(store.ids == ["La", "b", "c", "d"] && !store.canAdd)
        let video = folder.appendingPathComponent("La.mov")
        #expect(store.entries[id: "La"]?.clipURL == video)
        #expect(FileManager.default.fileExists(atPath: video.path))

        // 칸을 눌러 빼면 받아 둔 쌍 영상도 지운다.
        await store.send(.slotTapped("La")).finish()
        #expect(store.ids == ["b", "c", "d"] && store.canAdd)
        #expect(!FileManager.default.fileExists(atPath: video.path))
        await store.send(.slotTapped("c")).finish()
        #expect(store.ids == ["b", "d"] && store.missing == 1)
    }

    @Test func livePhotoVideosAreReadOnceAndHandedToTheEditor() async throws {
        let calls = Calls()
        let folder = Self.folder()
        let store = try picking(calls, folder: folder)
        calls.offline.withValue { $0.insert("Lc") }

        await store.send(.pickerChanged(["La", "b", "Lc"].map(Self.item))).finish()
        #expect(store.liveCount == 2 && store.stillCount == 1)
        if case let .ready(url, _) = store.entries[id: "La"]?.clip {
            #expect(url == folder.appendingPathComponent("La.mov"))
        } else {
            Issue.record("La 의 쌍 영상을 받아야 한다")
        }
        #expect(store.entries[id: "b"]?.clip == PrintPhotoPicking.Entry.Clip.none)
        #expect(store.entries[id: "Lc"]?.clip == .failed)
        #expect(calls.clips.value.sorted() == ["La", "Lc"])

        await store.send(.makeTapped).finish()
        let made = try #require(store.made)
        let ids = made.photos.photoIDs
        #expect(made.photos.thumbnails == ["La", "b", "Lc"].map { Data($0.utf8) })
        // 일반 사진은 nil 항목, 받지 못한 Live Photo는 항목이 없어 편집기가 다시 읽는다.
        #expect(made.clips.count == 2)
        #expect(made.clips[ids[0]] == .some(folder.appendingPathComponent("La.mov")))
        #expect(made.clips[ids[1]] == .some(nil))
        #expect(made.clips[ids[2]] == nil)

        // 편집기는 미리 읽은 영상을 그대로 쓴다.
        let editor = FilmStillFeature.State(photos: made.photos, clips: made.clips)
        #expect(editor.motion.clips?[ids[0]] == .some(folder.appendingPathComponent("La.mov")))
        #expect(editor.missingClipIDs == [ids[2]])
    }

    @Test func replacingKeepsThePlaceAndAddingFillsTheFourthSlot() async throws {
        let calls = Calls()
        let folder = Self.folder()
        let store = try picking(calls, folder: folder)
        await store.send(.pickerChanged(["a", "La", "c"].map(Self.item))).finish()
        store.send(.nextTapped)

        store.send(.replaceTapped("La"))
        #expect(store.single == .replace("La"))
        // 이미 고른 사진을 다시 고르면 그대로 둔다.
        await store.send(.singlePicked(Self.item("c"))).finish()
        #expect(store.ids == ["a", "La", "c"] && store.single == nil && store.pickerRevision == 0)

        store.send(.replaceTapped("La"))
        await store.send(.singlePicked(Self.item("x"))).finish()
        #expect(store.ids == ["a", "x", "c"] && store.pickerRevision == 1 && store.isConfirming)
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("La.mov").path))

        // 취소하면 아무것도 바뀌지 않는다.
        store.send(.addTapped)
        #expect(store.single == .add)
        await store.send(.singlePicked(nil)).finish()
        #expect(store.ids == ["a", "x", "c"] && store.single == nil)

        store.send(.addTapped)
        await store.send(.singlePicked(Self.item("Ly"))).finish()
        #expect(store.ids == ["a", "x", "c", "Ly"] && store.pickerRevision == 2 && !store.canAdd)
        store.send(.addTapped)
        #expect(store.single == nil)
        #expect(calls.photos.value.sorted() == ["La", "Ly", "a", "c", "x"])
    }

    @Test func aPhotoThatFailsBlocksMakingUntilRetried() async throws {
        let calls = Calls()
        let store = try picking(calls, folder: Self.folder())
        calls.failOnce.withValue { $0.insert("b") }

        await store.send(.pickerChanged(["a", "b", "c"].map(Self.item))).finish()
        #expect(store.entries[id: "b"]?.failed == true && !store.canMake && !store.isLoading)
        await store.send(.makeTapped).finish()
        #expect(store.made == nil)

        await store.send(.retryTapped("b")).finish()
        #expect(store.entries[id: "b"]?.photo != nil && store.canMake)
        await store.send(.makeTapped).finish()
        #expect(store.made?.photos.photoIDs.count == 3)
    }

    @Test func closingTheFlowDeletesTheVideoFolder() async throws {
        let calls = Calls()
        let folder = Self.folder()
        let store = try picking(calls, folder: folder)
        await store.send(.pickerChanged(["La", "Lb", "c"].map(Self.item))).finish()
        #expect(FileManager.default.fileExists(atPath: folder.path))
        await store.send(.disappeared).finish()
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }
}

import Foundation
import CoreMedia
import Testing
import ComposableArchitecture
import PhotosService
import Models
@testable import MediaPickerFeature

struct MediaPickerPreviewTests {

    private func makeAsset(id: String = "asset-1") -> PhotoLibraryAsset {
        PhotoLibraryAsset(id: id, kind: .livePhoto, capturedAt: nil, pixelSize: .zero)
    }

    @Test func previewRequested_setsPreviewAsset() {
        var state = MediaPickerFeature.State(source: .photoLibrary)
        let asset = makeAsset()

        _ = MediaPickerFeature().reduce(into: &state, action: .previewRequested(asset))

        #expect(state.previewAsset == asset)
    }

    @Test func previewDismissed_clearsPreviewAsset() {
        var state = MediaPickerFeature.State(source: .photoLibrary)
        state.previewAsset = makeAsset()

        _ = MediaPickerFeature().reduce(into: &state, action: .previewDismissed)

        #expect(state.previewAsset == nil)
    }
}

extension MediaPickerPreviewTests {
    @MainActor
    @Test func unavailableOriginalCanBeRemovedOrRecoveredWithoutDuplicatingIt() async throws {
        let store = Store(initialState: MediaPickerFeature.State(photoAuthorizationStatus: .limited)) { MediaPickerFeature() } withDependencies: {
            $0.uuid = .incrementing
        }
        let video = Self.movie("video")
        let failed = SelectedItem(id: "retry", media: nil)
        await store.send(.systemPickerFinished([SelectedItem(id: video.id, media: video), failed])).finish()
        #expect(store.state.selectedCount == 2)
        #expect(store.state.hasUnavailableMedia)
        #expect(!store.state.canProceed)

        let repaired = PickedMedia(id: "retry", kind: .livePhoto, thumbnailData: Data([2]),
                                   videoURL: URL(fileURLWithPath: "/tmp/retry.mov"), capturedAt: nil,
                                   duration: 3, displaySize: nil)
        await store.send(.systemPickerFinished([SelectedItem(id: repaired.id, media: repaired)])).finish()
        await store.send(.systemPickerFinished([failed])).finish()
        #expect(store.selectedAssetIDs == ["video", "retry"])
        #expect(store.state.liveCount == 1)
        #expect(store.state.canProceed)
        let removed = try #require(store.state.selectedAssets.first { $0.id == repaired.id })
        await store.send(.photoAssetTapped(removed)).finish()
        #expect(store.selectedAssetIDs == ["video"])
        #expect(store.state.canProceed)
    }
}

extension MediaPickerPreviewTests {
    @MainActor
    @Test(arguments: [PhotoLibraryAccess.notDetermined, .limited, .authorized, .denied, .restricted])
    func systemPickerOpensWithoutAskingForLibraryAccess(access: PhotoLibraryAccess) async {
        let requested = LockIsolated(0)
        let store = Store(initialState: MediaPickerFeature.State()) { MediaPickerFeature() } withDependencies: {
            $0.photoLibraryClient.authorizationStatus = { access }
            $0.photoLibraryClient.requestAuthorization = {
                requested.withValue { $0 += 1 }
                return access
            }
        }
        #expect(store.photoAuthorizationStatus == .notDetermined)
        await store.send(.photoLauncherTapped).finish()
        #expect(requested.value == 0)
        #expect(store.photoAuthorizationStatus == access)
        #expect(store.isSystemPhotoPickerPresented)
        await store.send(.systemPickerFinished([])).finish()
        #expect(!store.isSystemPhotoPickerPresented)
        #expect(!store.state.canProceed)
    }

    @MainActor
    @Test func pickerLoadsInjectedItemsInSelectionOrderAndKeepsMissingOriginal() async {
        let store = Store(initialState: MediaPickerFeature.State()) { MediaPickerFeature() } withDependencies: {
            $0.uuid = .incrementing
            $0.photoLibraryClient.authorizationStatus = { .limited }
        }
        await store.send(.task).finish()
        #expect(store.photoAuthorizationStatus == .limited)
        let first = PickedMedia(id: "selected", kind: .video, thumbnailData: Data([1]),
                                videoURL: URL(fileURLWithPath: "/tmp/movie.mov"), capturedAt: nil,
                                duration: 2, displaySize: nil)
        await store.send(.systemPickerFinished([
            SelectedItem(id: "selected", media: first), SelectedItem(id: "missing", media: nil)
        ])).finish()
        #expect(store.selectedAssetIDs == ["selected", "missing"])
        #expect(store.state.hasUnavailableMedia)
        #expect(!store.isPreparingPickedMedia && store.preparingPickedMediaProgress == nil)
    }

    private struct SelectedItem: PickedMediaLoading {
        let id: String
        let media: PickedMedia?
        func load() async -> PickedMedia? { media }
    }

    @MainActor
    @Test func reportsPartialTransferBeforeAnItemFinishes() async throws {
        let store = Store(initialState: MediaPickerFeature.State()) { MediaPickerFeature() } withDependencies: {
            $0.uuid = .incrementing
        }
        let first = DeferredItem("first")
        let second = DeferredItem("second")
        defer {
            first.finish()
            second.finish()
        }
        let batch = store.send(.systemPickerFinished([first, second]))

        first.report(0.5)
        try await waitUntil { store.preparingPickedMediaProgress?.fractionCompleted == 0.25 }
        #expect(store.preparingPickedMediaProgress?.done == 0)
        second.report(0.25)
        try await waitUntil { store.preparingPickedMediaProgress?.fractionCompleted == 0.375 }
        first.finish()
        try await waitUntil { store.preparingPickedMediaProgress?.done == 1 }
        #expect(store.preparingPickedMediaProgress?.fractionCompleted == 0.625)

        second.finish()
        await batch.finish()
        #expect(store.selectedAssetIDs == ["first", "second"])
        #expect(!store.isPreparingPickedMedia && store.state.canProceed)
    }

    @MainActor
    @Test func lastArrivalKeepsTheCompletedGridVisibleUntilImportFinishes() {
        let importID = UUID()
        let first = Self.movie("first")
        let last = Self.movie("last")
        var state = MediaPickerFeature.State()
        state.preparingPickedMediaProgress = .init(id: importID, total: 2, completed: [1: last])
        let store = Store(initialState: state) { MediaPickerFeature() }

        store.send(.pickedMediaLoaded(importID: importID, index: 0, media: first))
        #expect(store.preparingPickedMediaProgress?.thumbnail(at: 0) == first.thumbnailData)
        #expect(store.preparingPickedMediaProgress?.fractionCompleted == 1)

        store.send(.pickedMediaImportFinished(importID: UUID()))
        #expect(store.isPreparingPickedMedia)
        store.send(.cancelPreparingPickedMedia)
        #expect(store.isPreparingPickedMedia)

        store.send(.pickedMediaImportFinished(importID: importID))
        #expect(!store.isPreparingPickedMedia)
        #expect(store.selectedAssetIDs == [first.id, last.id])
    }

    @MainActor
    @Test func cancellingImportKeepsCompletedClipsInSelectionOrderAndIgnoresLateCompletions() async throws {
        let store = Store(initialState: MediaPickerFeature.State()) { MediaPickerFeature() } withDependencies: {
            $0.uuid = .incrementing
        }
        let prior = Self.movie("prior")
        await store.send(.systemPickerFinished([SelectedItem(id: prior.id, media: prior)])).finish()

        let first = DeferredItem("first")
        let second = DeferredItem("second")
        let late = DeferredItem("late")
        let next = DeferredItem("next")
        defer { [first, second, late, next].forEach { $0.finish() } }

        let missing = SelectedItem(id: "missing", media: nil)
        let oldBatch = store.send(.systemPickerFinished([first, second, missing, late]))
        let oldID = try #require(store.preparingPickedMediaProgress?.id)
        try await waitUntil { store.preparingPickedMediaProgress?.done == 1 }
        second.finish()
        try await waitUntil { store.preparingPickedMediaProgress?.done == 2 }
        first.finish()
        try await waitUntil { store.preparingPickedMediaProgress?.done == 3 }
        store.send(.cancelPreparingPickedMedia)

        #expect(!store.isPreparingPickedMedia)
        #expect(store.preparingPickedMediaProgress == nil)
        #expect(store.selectedAssetIDs == ["prior", "first", "second"])
        #expect(store.state.canProceed)

        let newBatch = store.send(.systemPickerFinished([next]))
        late.report(0.9)
        late.finish()
        await oldBatch.finish()
        // 새 선택 직후 메인 큐에 도착하는 이전 세션의 진행 및 완료 알림.
        store.send(.pickedMediaTransferProgress(importID: oldID, index: 0, fraction: 1))
        store.send(.pickedMediaLoaded(importID: oldID, index: 0, media: Self.movie("late")))
        #expect(store.isPreparingPickedMedia)
        #expect(store.preparingPickedMediaProgress?.done == 0)
        #expect(store.preparingPickedMediaProgress?.fractionCompleted == 0)
        #expect(store.selectedAssetIDs == ["prior", "first", "second"])
        next.finish()
        await newBatch.finish()
        #expect(store.selectedAssetIDs == ["prior", "first", "second", "next"])
        #expect(!store.isPreparingPickedMedia && store.state.canProceed)
    }

    private static func movie(_ id: String) -> PickedMedia {
        PickedMedia(id: id, kind: .video, thumbnailData: Data([1]),
                    videoURL: URL(fileURLWithPath: "/tmp/\(id).mov"), capturedAt: nil,
                    duration: 2, displaySize: nil)
    }

    private struct DeferredItem: PickedMediaLoading {
        let id: String
        private let updates = AsyncStream<Double>.makeStream()

        init(_ id: String) { self.id = id }

        func report(_ fraction: Double) { updates.continuation.yield(fraction) }
        func finish() { updates.continuation.finish() }
        func load() async -> PickedMedia? { await load(progress: { _ in }) }

        func load(progress: @escaping @Sendable (Double) -> Void) async -> PickedMedia? {
            // 이미 취소된 요청에서도 뒤늦게 오는 사진 제공자의 콜백을 재현한다.
            await Task {
                for await fraction in updates.stream { progress(fraction) }
            }.value
            return MediaPickerPreviewTests.movie(id)
        }
    }

    @MainActor
    private func waitUntil(_ condition: () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        while !condition() && clock.now < deadline {
            try await clock.sleep(for: .milliseconds(5))
        }
        try #require(condition())
    }
}

extension MediaPickerPreviewTests {
    @MainActor
    @Test func mixedSelectionSortsByCaptureDateThenStableSelectionOrder() async throws {
        let confirmed = LockIsolated<[Clip]>([])
        let store = Store(initialState: MediaPickerFeature.State()) {
            MediaPickerFeature()
            Reduce<MediaPickerFeature.State, MediaPickerFeature.Action> { _, action in
                if case let .delegate(.selectionConfirmed(clips, _)) = action {
                    confirmed.setValue(clips)
                }
                return .none
            }
        } withDependencies: {
            $0.uuid = .incrementing
        }
        let day = Date(timeIntervalSince1970: 1_700_000_000)
        let items = [
            Self.scene("no-date-photo", .image),
            Self.scene("late", .video, date: day.addingTimeInterval(60)),
            Self.scene("early-live", .livePhoto, date: day),
            Self.scene("no-date-video", .video),
            Self.scene("early-photo", .image, date: day),
            Self.scene("no-date-live", .livePhoto),
        ]
        await store.send(.systemPickerFinished(items.map { SelectedItem(id: $0.id, media: $0) })).finish()
        #expect(store.selectedAssetIDs == items.map(\.id))
        #expect(store.state.photoCount == 2)
        #expect(store.state.videoCount == 2)
        #expect(store.state.liveCount == 2)
        #expect(store.state.hasUndatedMedia)
        #expect(store.state.canProceed)
        await store.send(.primaryActionTapped).finish()
        let clips = confirmed.value
        #expect(clips.map(\.videoURL) == [2, 4, 1, 0, 3, 5].map { items[$0].videoURL })
        #expect(clips.map(\.kind) == [.live, .photo, .video, .photo, .video, .live])
        #expect(clips.map(\.hasCaptureDate) == [true, true, true, false, false, false])
        let firstPhoto = try #require(clips.first { $0.kind == .photo })
        #expect(firstPhoto.capturedAt == day)
        #expect(firstPhoto.duration == 3)
        #expect(firstPhoto.canTrim)
        #expect(firstPhoto.displaySize == items[4].displaySize)
    }

    @MainActor
    @Test func thumbnailWithoutConvertedMovieCannotProceedUntilRetry() async {
        let store = Store(initialState: MediaPickerFeature.State()) { MediaPickerFeature() } withDependencies: {
            $0.uuid = .incrementing
        }
        let thumbnailOnly = PickedMedia(
            id: "still", kind: .image, thumbnailData: Data([1]), videoURL: nil,
            capturedAt: nil, duration: 3, displaySize: nil
        )
        let failed = SelectedItem(id: thumbnailOnly.id, media: thumbnailOnly)
        await store.send(.systemPickerFinished([failed])).finish()
        #expect(store.state.hasUnavailableMedia)
        #expect(!store.state.canProceed)
        #expect(store.state.timelineClips().isEmpty)

        let still = Self.scene("still", .image)
        await store.send(.systemPickerFinished([SelectedItem(id: still.id, media: still)])).finish()
        await store.send(.systemPickerFinished([failed])).finish()
        #expect(!store.state.hasUnavailableMedia)
        #expect(store.state.canProceed)
        #expect(store.selectedAssetIDs == ["still"])
        #expect(store.state.timelineClips().map(\.kind) == [.photo])
        #expect(store.state.timelineClips().first?.videoURL == still.videoURL)
    }

    @Test func anUnknownDurationNeverSilentlyTruncatesVideoToThreeSeconds() {
        for length: TimeInterval? in [nil, 0, -1, .infinity, .nan] {
            var state = MediaPickerFeature.State()
            let broken = PickedMedia(
                id: "video", kind: .video, thumbnailData: Data([1]), videoURL: URL(fileURLWithPath: "/test.mov"),
                capturedAt: nil, duration: length, displaySize: nil
            )
            Self.finishImport([broken], in: &state)
            #expect(!state.canProceed && state.hasUnavailableMedia)
            #expect(state.timelineClips().isEmpty)
            Self.finishImport([Self.scene("video", .video)], in: &state)
            #expect(state.canProceed && state.timelineClips().count == 1)
        }
    }

    @Test func cancelledImportOnlyKeepsFinishedPhotoScenes() {
        let id = UUID()
        var state = MediaPickerFeature.State()
        let incomplete = PickedMedia(
            id: "incomplete", kind: .image, thumbnailData: Data([2]), videoURL: nil,
            capturedAt: nil, duration: 3, displaySize: nil
        )
        state.preparingPickedMediaProgress = .init(
            id: id, total: 5, completed: [
                3: Self.scene("second", .image), 2: incomplete,
                1: Self.scene("bad-source", .unknown), 0: Self.scene("first", .image),
            ]
        )
        #expect(!state.canProceed)
        _ = MediaPickerFeature().reduce(into: &state, action: .cancelPreparingPickedMedia)
        #expect(state.selectedAssetIDs == ["first", "second"])
        #expect(state.canProceed)
        #expect(state.timelineClips().map(\.hasCaptureDate) == [false, false])
    }

    @Test(arguments: [PhotoLibraryAssetKind.image, .livePhoto, .video])
    func preparedSourceSurvivesPickerRemovalUntilLastClipIsReleased(kind: PhotoLibraryAssetKind) {
        let cleanups = LockIsolated(0)
        func importAndRemoveSource() -> [Clip] {
            var state = MediaPickerFeature.State()
            let id = UUID()
            var item = Self.scene("leased", kind)
            item.lease = ClipSourceLease { cleanups.withValue { $0 += 1 } }
            state.preparingPickedMediaProgress = .init(id: id, total: 1, completed: [0: item])
            let feature = MediaPickerFeature()
            _ = feature.reduce(into: &state, action: .pickedMediaImportFinished(importID: id))
            #expect(state.media[item.id]?.lease === item.lease)
            let clips = state.timelineClips()
            #expect(clips.first?.lease === item.lease)
            if let asset = state.selectedAssets.first {
                _ = feature.reduce(into: &state, action: .photoAssetTapped(asset))
            }
            #expect(state.media.isEmpty)
            return clips
        }

        var clips = importAndRemoveSource()
        #expect(clips.count == 1)
        #expect(cleanups.value == 0)
        clips.removeAll()
        #expect(cleanups.value == 1)
    }

    private static func scene(_ id: String, _ kind: PhotoLibraryAssetKind, date: Date? = nil) -> PickedMedia {
        PickedMedia(id: id, kind: kind, thumbnailData: Data([1]),
                    videoURL: URL(fileURLWithPath: "/tmp/\(id).mov"), capturedAt: date,
                    duration: kind == .image ? 3 : 2, displaySize: CGSize(width: 1440, height: 960))
    }
}

extension MediaPickerPreviewTests {
    @Test func delayedVideoKeepsItsSourcePositionAfterTrimmingAndReselection() throws {
        let item = PickedMedia(id: "video", kind: .video, thumbnailData: Data([1]),
                               videoURL: URL(fileURLWithPath: "/arbitrary.mov"), capturedAt: nil,
                               duration: 1.25, displaySize: nil, sourceStart: 0.02)
        var state = MediaPickerFeature.State()
        Self.finishImport([item], in: &state)
        let loaded = try #require(state.media[item.id])
        #expect(loaded.sourceStart == item.sourceStart && loaded.duration == 1.25)
        var clip = try #require(state.timelineClips().first)
        #expect(clip.sourceStart == 0.02 && clip.trimRange == 0...1.25)
        clip.setTrimRange(0.25...0.75)
        let duplicate = Self.copyScene(clip)
        state.resumeEditing([clip, duplicate])
        Self.finishImport([item], in: &state)
        #expect(state.timelineClips() == [clip, duplicate])
        #expect(abs(clip.fileTrimRange.lowerBound - 0.27) < 0.000001)
        #expect(duplicate.sourceStart == 0.02 && duplicate.fileTrimRange.lowerBound == 0.02)
    }

    @MainActor
    @Test func librarySourceUsesTheSameRelativeTimingWithoutReadingAnInjectedURL() async throws {
        let asset = makeAsset()
        var state = MediaPickerFeature.State()
        state.photoAssets = [asset]
        state.selectedAssetIDs = [asset.id]
        let store = Store(initialState: state) { MediaPickerFeature() } withDependencies: {
            $0.photoLibraryClient.loadThumbnail = { _ in Data([1]) }
            $0.photoLibraryClient.loadVideoURL = { _, _ in URL(fileURLWithPath: "/arbitrary.mov") }
            $0.photoLibraryClient.loadVideoRange = { _ in
                CMTimeRange(start: CMTime(value: 1, timescale: 50), duration: CMTime(value: 1, timescale: 1))
            }
            $0.photoLibraryClient.loadVideoDuration = { _ in
                Issue.record("영상 구간이 있으면 전체 파일 길이를 다시 읽지 않는다.")
                return 3
            }
            $0.photoLibraryClient.loadCapturedAt = { _ in nil }
            $0.photoLibraryClient.loadDisplaySize = { _ in nil }
        }
        await store.send(.startSyncingMedia(ids: [asset.id])).finish()
        let clip = try #require(store.state.timelineClips().first)
        #expect(clip.trimRange == 0...1 && clip.fileTrimRange == 0.02...1.02)
    }

    @Test func resumeKeepsInterleavedEditsAndSortsOnlyTheNewSources() throws {
        let day = Date(timeIntervalSince1970: 1_700_000_000)
        var state = MediaPickerFeature.State()
        state.titleInput = "제주의 오후"
        Self.finishImport([
            Self.scene("first", .image, date: day), Self.scene("other", .image, date: day),
            Self.scene("deleted", .video),
        ], in: &state)
        let original = state.timelineClips()
        try #require(original.count == 3)
        #expect(Set(original.compactMap(\.selectionID)).count == 3)
        var trimmed = original[1]
        trimmed.setTrimRange(0.25...1.75)
        trimmed.thumbnailData = Data([9])
        var cut = Self.copyScene(trimmed)
        cut.setTrimRange(2...3)
        let edited = [trimmed, original[0], cut]

        state.resumeEditing(edited)
        #expect(state.titleInput == "제주의 오후")
        #expect(state.isResuming)
        #expect(state.selectedAssetIDs == ["other", "first"])
        #expect(state.photoAssets.map(\.id) == state.selectedAssetIDs)
        #expect(state.media["deleted"] == nil)
        #expect(state.assetThumbnails["deleted"] == nil)
        #expect(state.retainedSceneCount(for: "other") == 2)
        #expect(state.retainedSceneCount(for: "first") == 1)
        #expect(state.retainedSceneCount(for: "deleted") == 0)
        #expect(state.selectedCount == 2 && state.sceneCount == 3)
        #expect(state.timelineClips() == edited)

        let additions = [
            Self.scene("undated", .image), Self.scene("later", .video, date: day.addingTimeInterval(30)),
            Self.scene("earlier", .livePhoto, date: day.addingTimeInterval(-30)),
        ]
        Self.finishImport(additions, in: &state)
        #expect(state.retainedSceneCount(for: "earlier") == 0)
        #expect(state.sceneCount == 6)
        let combined = state.timelineClips()
        try #require(combined.count == 6)
        #expect(Array(combined.prefix(3)) == edited)
        #expect(combined.dropFirst(3).map(\.videoURL) == [2, 1, 0].map { additions[$0].videoURL })

        // 두 번째 방문에는 복제한 장면만 남아 있어도 해당 원본을 유지한다.
        state.resumeEditing([combined[5], cut])
        #expect(state.selectedAssetIDs == ["undated", "other"])
        #expect(state.retainedSceneCount(for: "other") == 1)
        #expect(state.sceneCount == 2)
        #expect(state.timelineClips() == [combined[5], cut])
        state.resumeEditing([])
        #expect(!state.isResuming && !state.canProceed)
        #expect(state.sceneCount == 0)
        #expect(state.media.isEmpty && state.photoAssets.isEmpty && state.assetThumbnails.isEmpty)
    }

    @MainActor
    @Test func reselectingEditedSourceSkipsReloadAndConfirmsExistingIDs() async throws {
        var state = MediaPickerFeature.State()
        Self.finishImport([Self.scene("selected", .livePhoto)], in: &state)
        let old = try #require(state.timelineClips().first)
        let edits = [Self.copyScene(old), old]
        state.resumeEditing(edits)
        let confirmed = LockIsolated<[Clip]>([])
        let store = Store(initialState: state) {
            MediaPickerFeature()
            Reduce<MediaPickerFeature.State, MediaPickerFeature.Action> { _, action in
                if case let .delegate(.selectionConfirmed(clips, _)) = action {
                    confirmed.setValue(clips)
                }
                return .none
            }
        } withDependencies: {
            $0.uuid = .incrementing
        }

        let existing = AlreadyLoaded(id: "selected")
        await store.send(.systemPickerFinished([existing])).finish()
        #expect(!store.isPreparingPickedMedia)
        #expect(store.state.timelineClips() == edits)
        let newItem = SelectedItem(id: "new", media: Self.scene("new", .video))
        await store.send(.systemPickerFinished([existing, newItem, newItem])).finish()
        #expect(store.selectedAssetIDs == ["selected", "new"])
        await store.send(.primaryActionTapped).finish()
        #expect(confirmed.value.count == 3)
        #expect(Array(confirmed.value.prefix(2)) == edits)
        #expect(confirmed.value.last?.selectionID == store.media["new"]?.selectionID)
    }

    @Test func removingSourceDropsAllItsEditsAndReselectionStartsFresh() throws {
        var state = MediaPickerFeature.State()
        let source = Self.scene("first", .image)
        Self.finishImport([source], in: &state)
        let old = try #require(state.timelineClips().first)
        state.resumeEditing([old, Self.copyScene(old)])
        Self.finishImport([Self.scene("second", .livePhoto)], in: &state)
        let asset = try #require(state.selectedAssets.first)
        let feature = MediaPickerFeature()
        _ = feature.reduce(into: &state, action: .photoAssetTapped(asset))
        _ = feature.reduce(into: &state, action: .photoAssetTapped(asset))
        #expect(!state.isResuming)
        #expect(state.selectedAssetIDs == ["second"])
        #expect(state.sceneCount == 1)
        #expect(state.retainedSceneCount(for: "first") == 0)

        Self.finishImport([source], in: &state)
        let fresh = try #require(state.timelineClips().first { $0.kind == .photo })
        #expect(fresh.id != old.id)
        #expect(fresh.selectionID != old.selectionID)
        #expect(state.sceneCount == 2)
    }

    @Test func retriesReplaceOnlyFailedPositionsAndNeverSilentlyOmitFailures() throws {
        var state = MediaPickerFeature.State()
        Self.finishImport([Self.scene("good", .image)], in: &state)
        let retained = try #require(state.timelineClips().first)
        state.resumeEditing([retained])
        Self.finishImport([
            Self.failure("exact"), Self.scene("another", .video), Self.failure("anonymous-1")
        ], in: &state)
        let goodIDs = state.selectedAssetIDs
        #expect(state.hasUnavailableMedia)
        Self.finishImport([Self.failure("anonymous-2"), Self.failure("exact")], in: &state)
        #expect(state.selectedAssetIDs == goodIDs)
        #expect(!state.canProceed)

        // 식별자가 같은 원본의 실패 자리는 다른 항목이 앞서 성공해도 가로채지 않는다.
        Self.finishImport([
            Self.scene("replacement", .image), Self.failure("exact"), Self.failure("new-failure")
        ], in: &state)
        #expect(state.selectedAssetIDs == ["good", "exact", "another", "replacement", "new-failure"])
        #expect(state.media["anonymous-1"] == nil)
        #expect(state.photoAssets.map(\.id) == state.selectedAssetIDs)
        #expect(state.hasUnavailableMedia && !state.canProceed)
        #expect(state.timelineClips().isEmpty)

        Self.finishImport([Self.scene("exact", .video)], in: &state)
        #expect(!state.canProceed)
        Self.finishImport([Self.scene("repaired", .livePhoto)], in: &state)
        #expect(state.selectedAssetIDs == ["good", "exact", "another", "replacement", "repaired"])
        #expect(state.timelineClips().first == retained)
        #expect(state.sceneCount == 5)
        #expect(state.canProceed && !state.hasUnavailableMedia)
    }

    @Test func cancellingRetryLeavesEditedSourcesAndMissingSlotsIntact() throws {
        var state = MediaPickerFeature.State()
        Self.finishImport([Self.scene("retained", .video)], in: &state)
        let retained = try #require(state.timelineClips().first)
        state.resumeEditing([retained, Self.copyScene(retained)])
        Self.finishImport([Self.failure("missing")], in: &state)
        let before = state.media
        let id = UUID()
        state.preparingPickedMediaProgress = .init(
            id: id, total: 2, completed: [0: Self.scene("replacement", .image)]
        )
        let feature = MediaPickerFeature()
        _ = feature.reduce(into: &state, action: .cancelPreparingPickedMedia)
        _ = feature.reduce(into: &state, action: .pickedMediaImportFinished(importID: id))
        #expect(state.media == before)
        #expect(state.retainedSceneCount(for: "retained") == 2)
        #expect(state.selectedAssetIDs == ["retained", "missing"])
        #expect(!state.isPreparingPickedMedia && !state.canProceed)
    }

    @Test func deletedSourceIsReleasedWhenReturningToPicker() throws {
        let cleaned = LockIsolated<[String]>([])
        func resumeWithOneSource() throws -> MediaPickerFeature.State {
            var state = MediaPickerFeature.State()
            let items = ["removed", "kept"].map { id in
                var item = Self.scene(id, .image)
                item.lease = ClipSourceLease { cleaned.withValue { $0.append(id) } }
                return item
            }
            Self.finishImport(items, in: &state)
            let clips = state.timelineClips()
            let kept = try #require(clips.last)
            state.resumeEditing(clips)
            state.resumeEditing([Self.copyScene(kept)])
            return state
        }

        var state = try resumeWithOneSource()
        #expect(cleaned.value == ["removed"])
        let asset = try #require(state.selectedAssets.first)
        _ = MediaPickerFeature().reduce(into: &state, action: .photoAssetTapped(asset))
        #expect(cleaned.value == ["removed", "kept"])
    }

    private static func copyScene(_ clip: Clip) -> Clip {
        Clip(kind: clip.kind, capturedAt: clip.capturedAt, duration: clip.sourceDuration,
             preset: clip.preset, thumbnailData: clip.thumbnailData, videoURL: clip.videoURL,
             displaySize: clip.displaySize, hasCaptureDate: clip.hasCaptureDate,
             lease: clip.lease, selectionID: clip.selectionID, sourceStart: clip.sourceStart)
    }

    private static func failure(_ id: String) -> PickedMedia {
        PickedMedia(id: id, kind: .unknown, thumbnailData: nil, videoURL: nil,
                    capturedAt: nil, duration: nil, displaySize: nil)
    }

    private static func finishImport(_ items: [PickedMedia], in state: inout MediaPickerFeature.State) {
        let id = UUID()
        let completed = Dictionary(uniqueKeysWithValues: items.enumerated().map { ($0.offset, $0.element) })
        state.preparingPickedMediaProgress = .init(id: id, total: items.count, completed: completed)
        _ = MediaPickerFeature().reduce(into: &state, action: .pickedMediaImportFinished(importID: id))
    }

    private struct AlreadyLoaded: PickedMediaLoading {
        let id: String
        func load() async -> PickedMedia? {
            Issue.record("이미 준비한 원본을 다시 불러왔습니다.")
            return nil
        }
    }
}

import AnalyticsService
import AppCore
import AVFoundation
import ComposableArchitecture
import CompositionService
import Foundation
import FilmLibrary
import Models
import PhotosService
import SwiftData
import Testing
@testable import ExportFeature

@MainActor
struct ExportFeatureQuotaTests {
    private let clip = Clip(kind: .video, capturedAt: .distantPast, duration: 1, preset: .jejuSea)
    private let movie = URL(fileURLWithPath: "/tmp/chalna-export-test.mp4")

    @Test(arguments: FilmOutputResolution.allCases)
    func selectingAspectOnlyChangesThisConfirmation(resolution: FilmOutputResolution) async {
        let store = TestStore(initialState: ExportFeature.State(resolution: resolution)) { ExportFeature() }
        #expect(store.state.aspect == .story)
        await store.send(.aspectSelected(.feed)) { $0.aspect = .feed }
        await store.send(.aspectSelected(.feed))
        #expect(store.state.resolution == resolution)
        #expect(ExportFeature.State(resolution: resolution).aspect == .story)
        await store.send(.aspectSelected(.story)) { $0.aspect = .story }
    }

    @Test func appliedGradeSurvivesAspectChangesAndReappearanceForThisFilmOnly() async {
        let store = TestStore(initialState: ExportFeature.State()) { ExportFeature() } withDependencies: {
            $0.exportQuotaClient.isUnlocked = { false }
        }
        #expect(store.state.grade == FilmGrade(style: .original, intensity: 100))
        let grade = FilmGrade(style: .tide, intensity: 67)
        await store.send(.gradeApplied(grade)) { $0.grade = grade }
        await store.send(.aspectSelected(.feed)) { $0.aspect = .feed }
        await store.send(.confirmationAppeared)
        await store.send(.aspectSelected(.story)) { $0.aspect = .story }
        #expect(store.state.grade == grade)
        #expect(ExportFeature.State().grade == FilmGrade())
    }

    @Test func appliedGradeClampsIntensityAndResetsOriginal() async {
        let store = TestStore(initialState: ExportFeature.State()) { ExportFeature() }
        await store.send(.gradeApplied(FilmGrade(style: .sunset, intensity: .min))) {
            $0.grade = FilmGrade(style: .sunset, intensity: 0)
        }
        await store.send(.gradeApplied(FilmGrade(style: .silver, intensity: .max))) {
            $0.grade = FilmGrade(style: .silver, intensity: 100)
        }
        await store.send(.gradeApplied(FilmGrade(style: .original, intensity: 42))) {
            $0.grade = FilmGrade()
        }
    }

    @Test func stampSelectionIsLocalToTheFilmAndIndependentOfGradeAndAspect() async {
        let store = TestStore(initialState: ExportFeature.State()) { ExportFeature() } withDependencies: {
            $0.exportQuotaClient.isUnlocked = { false }
        }
        #expect(store.state.stamp == .dateAndTime)
        #expect(FilmVideoOutput().stamp == .dateAndTime)
        await store.send(.stampSelected(.dateOnly)) { $0.stamp = .dateOnly }
        await store.send(.aspectSelected(.feed)) { $0.aspect = .feed }
        let grade = FilmGrade(style: .sunset, intensity: 70)
        await store.send(.gradeApplied(grade)) { $0.grade = grade }
        await store.send(.stampSelected(.hidden)) { $0.stamp = .hidden }
        await store.send(.stampSelected(.hidden))
        await store.send(.confirmationAppeared)
        #expect(store.state.stamp == .hidden)
        #expect(ExportFeature.State().stamp == .dateAndTime)
        await store.send(.stampSelected(.dateAndTime)) { $0.stamp = .dateAndTime }
    }

    @Test func soundLevelIsLocalAndIndependentOfOtherOutputSettings() async {
        let store = TestStore(initialState: ExportFeature.State()) { ExportFeature() }
        #expect(FilmVideoOutput().audio == .original)
        #expect(store.state.audio == .original)
        #expect(FilmAudioLevel.allCases.map(\.gain) == [1, 0.5, 0.25, 0])
        await store.send(.audioSelected(.muted)) { $0.audio = .muted }
        await store.send(.stampSelected(.hidden)) { $0.stamp = .hidden }
        await store.send(.aspectSelected(.feed)) { $0.aspect = .feed }
        await store.send(.audioSelected(.half)) { $0.audio = .half }
        await store.send(.audioSelected(.quarter)) { $0.audio = .quarter }
        #expect(ExportFeature.State().audio == .original)
    }

    @Test func failedExportCanReturnToConfirmationWithoutSpendingAnotherExport() async {
        var initial = ExportFeature.State(phase: .failed, progress: 0.36)
        initial.errorMessage = "unavailable"
        initial.audio = .quarter
        initial.stamp = .dateOnly
        initial.aspect = .feed
        let store = TestStore(initialState: initial) { ExportFeature() }
        await store.send(.returnToConfirmation) {
            $0.phase = .idle
            $0.progress = 0
            $0.errorMessage = nil
        }
        await store.send(.returnToConfirmation)
        await store.send(.audioSelected(.muted)) { $0.audio = .muted }
        #expect(store.state.stamp == .dateOnly && store.state.aspect == .feed)
    }

    @Test func openingConfirmationNeverReservesAndRepeatedConfirmationOnlyRendersSelectedResolutionOnce() async {
        let reservations = LockIsolated<[UUID]>([])
        let refunds = LockIsolated<[UUID]>([])
        let grade = FilmGrade(style: .sunset, intensity: 58)
        let renders = LockIsolated<[FilmVideoOutput]>([])
        let (stream, continuation) = AsyncStream<FilmExportEvent>.makeStream()
        let store = TestStore(initialState: ExportFeature.State(resolution: .fourK)) { ExportFeature() } withDependencies: {
            $0.uuid = .incrementing
            $0.date.now = .distantPast
            $0.filmStoragePreference.load = { .appAndPhotos }
            $0.exportQuotaClient.isUnlocked = { true }
            $0.exportQuotaClient.reserveExport = { id in
                reservations.withValue { $0.append(id) }
                return .allowed
            }
            $0.exportQuotaClient.finishExport = { id, succeeded in
                #expect(!succeeded)
                refunds.withValue { $0.append(id) }
            }
            $0.filmComposer = CompositionClient(export: { _, _, _, _, lyrics, output in
                #expect(lyrics == nil)
                renders.withValue { $0.append(output) }
                return stream
            })
        }
        store.exhaustivity = .off
        await store.send(.confirmationAppeared)
        await store.send(.stampSelected(.dateOnly))
        await store.send(.gradeApplied(grade))
        await store.send(.aspectSelected(.feed))
        await store.send(.stampSelected(.hidden))
        await store.send(.audioSelected(.quarter))
        #expect(store.state.phase == .idle && store.state.quotaUnlocked)
        #expect(reservations.value.isEmpty && renders.value.isEmpty)
        await store.send(.startExport(clips: [], rotations: [:], transforms: [:], clipLabels: [:]))
        #expect(reservations.value.isEmpty)
        let start = ExportFeature.Action.startExport(clips: [clip], rotations: [:], transforms: [:], clipLabels: [:], title: "제주의 오후")
        await store.send(start)
        #expect(store.state.storageMode == .appAndPhotos)
        await store.send(.aspectSelected(.story))
        await store.send(.gradeApplied(FilmGrade()))
        await store.send(.stampSelected(.dateAndTime))
        #expect(store.state.stamp == .hidden)
        #expect(store.state.grade == grade)
        await store.send(.audioSelected(.muted))
        await store.send(.returnToConfirmation)
        #expect(store.state.audio == .quarter)
        #expect(store.state.phase == .exporting && store.state.aspect == .feed)
        await store.send(start)
        continuation.yield(.failed("unavailable"))
        continuation.yield(.failed("duplicate"))
        continuation.yield(.completed(movie))
        continuation.finish()
        await store.receive(\.exportFailed)
        await store.send(.aspectSelected(.story))
        await store.send(.gradeApplied(FilmGrade()))
        await store.send(.stampSelected(.dateOnly))
        #expect(store.state.stamp == .hidden)
        #expect(store.state.grade == grade)
        #expect(store.state.phase == .failed && store.state.aspect == .feed)
        await store.finish()
        #expect(store.state.errorMessage == "unavailable")
        #expect(reservations.value.count == 1)
        #expect(renders.value == [FilmVideoOutput(resolution: .fourK, aspect: .feed, grade: grade, stamp: .hidden, audio: .quarter)])
        #expect(refunds.value == reservations.value)
    }

    @Test func exportForwardsSelectedLyricsAndStartTime() async throws {
        let track = try #require(LyricsTrack(id: 1, title: "노래", artist: "가수", album: "앨범",
                                             duration: 60, syncedLyrics: "[00:29.50] 첫 줄\n[00:31.00] 다음 줄"))
        let lyrics = try #require(FilmLyrics(track: track, startSeconds: 30))
        let received = LockIsolated<FilmLyrics?>(nil)
        let store = TestStore(initialState: ExportFeature.State()) { ExportFeature() } withDependencies: {
            $0.uuid = .incrementing
            $0.date.now = .distantPast
            $0.exportQuotaClient = .tracking()
            $0.filmComposer = CompositionClient(export: { _, _, _, _, selection, output in
                #expect(output == FilmVideoOutput())
                received.withValue { $0 = selection }
                return AsyncStream { $0.finish() }
            })
        }
        store.exhaustivity = .off
        await store.send(.startExport(clips: [clip], rotations: [:], transforms: [:], clipLabels: [:], lyrics: lyrics))
        await store.finish()
        #expect(received.value == lyrics)
    }

    @Test(arguments: [false, true])
    func interruptedRenderReleasesItsReservation(cancel: Bool) async {
        let quota = ExportQuotaClient.tracking(ExportQuotaLedger(exportedAt: [Date()]))
        let (stream, continuation) = AsyncStream<FilmExportEvent>.makeStream()
        defer { continuation.finish() }
        let store = TestStore(initialState: ExportFeature.State()) { ExportFeature() } withDependencies: {
            $0.uuid = .incrementing
            $0.date.now = .distantPast
            $0.exportQuotaClient = quota
            $0.filmComposer = CompositionClient(export: { _, _, _, _, _, _ in stream })
        }
        store.exhaustivity = .off
        let task = await store.send(.startExport(clips: [clip], rotations: [:], transforms: [:], clipLabels: [:]))
        continuation.yield(.progress(0.4))
        await store.receive(\.exportProgress)
        #expect(quota.checkExport() == .blocked(.dailyLimit))
        if cancel {
            await task.cancel()
        } else {
            continuation.finish()
            await store.receive(\.exportFailed)
            #expect(store.state.phase == .failed)
            #expect(store.state.errorMessage?.isEmpty == false)
        }
        await store.finish()
        #expect(quota.checkExport() == .allowed)
    }

    @Test(arguments: [FilmOutputAspect.story, .feed], FilmStamp.allCases)
    func successfulRenderCommitsOnceDespiteLateFailureAndPhotoDenial(aspect: FilmOutputAspect, stamp: FilmStamp) async {
        let saved = LockIsolated<[ExportQuotaLedger]>([])
        let grade = FilmGrade(style: .silver, intensity: 75)
        let renders = LockIsolated<[FilmVideoOutput]>([])
        let quota = ExportQuotaClient.tracking { ledger in saved.withValue { $0.append(ledger) } }
        let url = movie
        let store = TestStore(initialState: ExportFeature.State()) { ExportFeature() } withDependencies: {
            $0.uuid = .incrementing
            $0.date.now = .distantPast
            $0.exportQuotaClient = quota
            $0.filmComposer = CompositionClient(export: { _, _, _, _, _, output in
                renders.withValue { $0.append(output) }
                return AsyncStream {
                    $0.yield(.completed(url))
                    $0.yield(.failed("late"))
                    $0.yield(.completed(url))
                    $0.finish()
                }
            })
            var photos = PhotoLibraryClient.testValue
            photos.saveVideoToPhotoLibrary = { _ in .denied }
            $0.photoWriter = photos
        }
        store.exhaustivity = .off
        await store.send(.stampSelected(stamp))
        if aspect == .feed { await store.send(.aspectSelected(.feed)) }
        await store.send(.gradeApplied(grade))
        await store.send(.startExport(clips: [clip], rotations: [:], transforms: [:], clipLabels: [:]))
        await store.receive(\.exportCompleted)
        await store.receive(\.saveCompleted, .denied)
        await store.send(.aspectSelected(aspect == .feed ? .story : .feed))
        await store.send(.gradeApplied(FilmGrade()))
        await store.send(.stampSelected(stamp == .hidden ? .dateOnly : .hidden))
        await store.send(.saveToPhotoLibraryTapped)
        await store.receive(\.saveCompleted, .denied)
        await store.finish()
        #expect(store.state.phase == .done && store.state.aspect == aspect)
        #expect(store.state.grade == grade)
        #expect(store.state.stamp == stamp)
        #expect(renders.value == [FilmVideoOutput(aspect: aspect, grade: grade, stamp: stamp)])
        #expect(saved.value.map { $0.exportedAt.count } == [1])
    }

    @Test(arguments: [ExportQuotaBlockReason.dailyLimit, .weeklyLimit])
    func blockedExportDoesNotStartComposition(reason: ExportQuotaBlockReason) async {
        let renders = LockIsolated(0)
        let analytics = RecordingAnalytics()
        let store = TestStore(initialState: ExportFeature.State()) { ExportFeature() } withDependencies: {
            $0.analyticsTracker = analytics
            $0.uuid = .incrementing
            $0.exportQuotaClient.reserveExport = { _ in .blocked(reason) }
            $0.filmComposer = CompositionClient(export: { _, _, _, _, _, _ in
                renders.withValue { $0 += 1 }
                return AsyncStream { $0.finish() }
            })
        }
        store.exhaustivity = .off
        await store.send(.aspectSelected(.feed))
        await store.send(.startExport(clips: [clip], rotations: [:], transforms: [:], clipLabels: [:]))
        await store.send(.aspectSelected(.story))
        await store.send(.gradeApplied(FilmGrade(style: .tide)))
        await store.send(.stampSelected(.hidden))
        #expect(store.state.stamp == .dateAndTime)
        #expect(store.state.grade == FilmGrade())
        #expect(renders.value == 0)
        #expect(store.state.phase == .limited(reason) && store.state.aspect == .feed)
        #expect(store.state.errorMessage == reason.message)
        #expect(analytics.events.value == [
            .exportFailed(reason: "quota_\(reason)"),
            .exportQuotaBlocked(reason: reason.rawValue, stage: "export_start")
        ])
    }

    @Test func renderCompletionSavesToPhotosAndArchivesItsIdentifierOnce() async {
        let archive = RecordingArchive()
        let writes = LockIsolated<[URL]>([])
        let analytics = RecordingAnalytics()
        var state = ExportFeature.State(phase: .exporting)
        let entry = FilmArchiveEntry(id: UUID(), title: "ChalNa", createdAt: .distantPast,
                                     thumbnail: nil, clipCount: 1, liveCount: 0, duration: 1)
        state.entry = entry
        let store = TestStore(initialState: state) { ExportFeature() } withDependencies: {
            $0.analyticsTracker = analytics
            $0.filmArchive = archive
            var photos = PhotoLibraryClient.testValue
            photos.saveVideoToPhotoLibrary = { url in
                writes.withValue { $0.append(url) }
                return .ok(localIdentifier: "exported-photo")
            }
            $0.photoWriter = photos
        }
        store.exhaustivity = .off
        await store.send(.exportCompleted(movie))
        await store.receive(\.saveCompleted)
        await store.receive(\.archiveCompleted)
        await store.send(.exportCompleted(movie))
        await store.finish()
        #expect(await archive.records == [.init(id: entry.id, photoAssetIdentifier: "exported-photo", coverSource: movie, keepAppCopy: false)])
        #expect(writes.value == [movie])
        #expect(store.state.phase == .done)
        #expect(store.state.archiveStatus == .saved && store.state.photoStatus == .saved)
        #expect(analytics.events.value == [.exportCompleted(durationMs: nil), .vlogSavedToLibrary])
    }

    @Test(arguments: FilmStorageMode.allCases)
    func photoDenialKeepsAnAppCopyOnlyWhenSelected(storageMode: FilmStorageMode) async {
        let archive = RecordingArchive()
        let attempts = LockIsolated<[URL]>([])
        let entry = FilmArchiveEntry(id: UUID(), title: "ChalNa", createdAt: .distantPast,
                                     thumbnail: nil, clipCount: 1, liveCount: 0, duration: 1)
        var state = ExportFeature.State(phase: .exporting)
        state.entry = entry
        state.storageMode = storageMode
        let store = TestStore(initialState: state) { ExportFeature() } withDependencies: {
            $0.filmArchive = archive
            var photos = PhotoLibraryClient.testValue
            photos.saveVideoToPhotoLibrary = { url in
                attempts.withValue { urls in
                    urls.append(url)
                    return urls.count == 1 ? .denied : .ok(localIdentifier: "retried-photo")
                }
            }
            $0.photoWriter = photos
        }
        store.exhaustivity = .off
        await store.send(.exportCompleted(movie))
        await store.receive(\.saveCompleted, .denied)
        #expect(store.state.photoStatus == .denied)
        var expectedRecords: [RecordingArchive.Record] = []
        let keepAppCopy = storageMode == .appAndPhotos
        if keepAppCopy {
            await store.receive(\.archiveCompleted)
            #expect(store.state.archiveStatus == .saved)
            expectedRecords.append(.init(id: entry.id, photoAssetIdentifier: nil, coverSource: movie, keepAppCopy: true))
        }
        #expect(await archive.records == expectedRecords)
        await store.send(.saveToPhotoLibraryTapped)
        await store.receive(\.saveCompleted)
        await store.receive(\.archiveCompleted)
        await store.send(.saveToPhotoLibraryTapped)
        await store.finish()
        expectedRecords.append(.init(id: entry.id, photoAssetIdentifier: "retried-photo", coverSource: movie, keepAppCopy: keepAppCopy))
        #expect(await archive.records == expectedRecords)
        #expect(store.state.archiveStatus == .saved)
        #expect(store.state.photoStatus == .saved && attempts.value == [movie, movie])
    }

    @Test func archiveRetriesUseOneIDAndDoNotResaveThePhoto() async {
        let entry = FilmArchiveEntry(id: UUID(), title: "ChalNa", createdAt: .distantPast,
                                     thumbnail: nil, clipCount: 1, liveCount: 0, duration: 1)
        let archive = RecordingArchive(failFirst: true)
        let writes = LockIsolated<[URL]>([])
        var state = ExportFeature.State(phase: .exporting)
        state.entry = entry
        let store = TestStore(initialState: state) { ExportFeature() } withDependencies: {
            $0.filmArchive = archive
            var photos = PhotoLibraryClient.testValue
            photos.saveVideoToPhotoLibrary = { url in
                writes.withValue { $0.append(url) }
                return .ok(localIdentifier: "existing-photo")
            }
            $0.photoWriter = photos
        }
        store.exhaustivity = .off
        await store.send(.exportCompleted(movie))
        await store.receive(\.saveCompleted)
        await store.receive(\.archiveCompleted)
        guard case .failed = store.state.archiveStatus else { Issue.record("Expected archive failure"); return }
        await store.send(.archiveRequested)
        await store.receive(\.archiveCompleted)
        await store.send(.archiveRequested)
        await store.finish()
        #expect(store.state.archiveStatus == .saved && store.state.photoStatus == .saved)
        #expect(writes.value == [movie])
        let record = RecordingArchive.Record(id: entry.id, photoAssetIdentifier: "existing-photo", coverSource: movie, keepAppCopy: false)
        #expect(await archive.records == [record, record])
    }

    @Test func homeWaitsForBothSaves() async {
        let (photoResults, photoCompletion) = AsyncStream<FilmPhotoSaveResult>.makeStream()
        let (archiveGate, archiveCompletion) = AsyncStream<Void>.makeStream()
        defer {
            photoCompletion.finish()
            archiveCompletion.finish()
        }
        var state = ExportFeature.State(phase: .exporting)
        state.entry = FilmArchiveEntry(id: UUID(), title: "ChalNa", createdAt: .distantPast,
                                       thumbnail: nil, clipCount: 1, liveCount: 0, duration: 1)
        let store = TestStore(initialState: state) { ExportFeature() } withDependencies: {
            $0.filmArchive = RecordingArchive(waitForCompletion: archiveGate)
            var photos = PhotoLibraryClient.testValue
            photos.saveVideoToPhotoLibrary = { _ in
                var results = photoResults.makeAsyncIterator()
                return await results.next() ?? .denied
            }
            $0.photoWriter = photos
        }
        store.exhaustivity = .off

        await store.send(.exportCompleted(movie))
        store.exhaustivity = .on
        await store.send(.homeTapped)

        photoCompletion.yield(.ok(localIdentifier: "exported-photo"))
        await store.receive(\.saveCompleted) {
            $0.photoAssetIdentifier = "exported-photo"
            $0.photoStatus = .saved
            $0.archiveStatus = .saving
        }
        await store.send(.homeTapped)

        archiveCompletion.finish()
        await store.receive(\.archiveCompleted) { $0.archiveStatus = .saved }
        await store.send(.homeTapped)
        await store.receive(\.delegate, .homeRequested)
    }

    private func completedFilm(photoStatus: ExportFeature.SaveStatus = .denied) -> ExportFeature.State {
        var state = ExportFeature.State(phase: .done, progress: 1, exportedURL: movie)
        state.entry = FilmArchiveEntry(id: UUID(), title: "제주의 오후", createdAt: .distantPast,
                                       thumbnail: nil, clipCount: 1, liveCount: 0, duration: 1)
        state.photoStatus = photoStatus
        return state
    }

    @Test(arguments: [false, true])
    func losingOnlyCopyRequiresConfirmationForTheOriginalDestination(newFilm: Bool) async {
        var state = completedFilm()
        if newFilm {
            state.storageMode = .appAndPhotos
            state.archiveStatus = .failed("저장 공간 부족")
        }
        let exit: ExportFeature.Action = newFilm ? .startAnotherTapped : .homeTapped
        let destination: ExportFeature.Action.Delegate = newFilm ? .newFilmRequested : .homeRequested
        let store = TestStore(initialState: state) { ExportFeature() }
        await store.send(.discardConfirmed)
        await store.send(exit) { $0.pendingExit = destination }
        await store.send(newFilm ? .homeTapped : .startAnotherTapped)
        await store.send(.backToEditTapped)
        await store.send(.keepAppCopyTapped)
        await store.send(.archiveRequested)
        await store.send(.saveToPhotoLibraryTapped)
        await store.send(.discardCancelled) { $0.pendingExit = nil }
        await store.send(.discardConfirmed)
        #expect(store.state == state)
        await store.send(exit) { $0.pendingExit = destination }
        await store.send(.discardConfirmed) { $0.pendingExit = nil }
        await store.receive(\.delegate, destination)
        await store.send(.discardConfirmed)
        #expect(store.state.exportedURL == movie)
    }

    @Test(arguments: [true, false])
    func eitherDestinationProtectsTheMovieAndAllowsBothExits(photosSaved: Bool) async {
        var state = completedFilm(photoStatus: photosSaved ? .saved : .failed("공간 부족"))
        state.storageMode = .appAndPhotos
        state.archiveStatus = photosSaved ? .failed("등록 실패") : .saved
        let store = TestStore(initialState: state) { ExportFeature() }
        #expect(!store.state.canKeepAppCopy)
        await store.send(.keepAppCopyTapped)
        await store.send(.homeTapped)
        await store.receive(\.delegate, .homeRequested)
        await store.send(.startAnotherTapped)
        await store.receive(\.delegate, .newFilmRequested)
    }

    @Test func recoveryOnlyAppliesToUnsavedCompletedPhotosOnlyMovies() {
        var state = completedFilm()
        #expect(state.canKeepAppCopy)
        state.phase = .exporting
        #expect(!state.canKeepAppCopy)
        state.phase = .done
        for status in [ExportFeature.SaveStatus.idle, .saving, .saved] {
            state.photoStatus = status
            #expect(!state.canKeepAppCopy)
        }
        state.photoStatus = .failed("저장 실패")
        #expect(state.canKeepAppCopy)
        state.storageMode = .appAndPhotos
        #expect(!state.canKeepAppCopy)
        state.storageMode = .photosOnly
        state.exportedURL = nil
        #expect(!state.canKeepAppCopy)
        state.exportedURL = movie
        state.entry = nil
        #expect(!state.canKeepAppCopy)
    }

    @Test func oneOffCopyCanRetryWithoutConcurrentWritesOrEarlyExit() async throws {
        let state = completedFilm(photoStatus: .failed("저장 실패"))
        let id = try #require(state.entry?.id)
        let (gate, completion) = AsyncStream<Void>.makeStream()
        defer { completion.finish() }
        let archive = RecordingArchive(failFirst: true, waitForCompletion: gate)
        let store = TestStore(initialState: state) { ExportFeature() } withDependencies: {
            $0.filmArchive = archive
            $0.filmStoragePreference.save = { _ in Issue.record("Changed default storage") }
        }
        await store.send(.keepAppCopyTapped) {
            $0.storageMode = .appAndPhotos
            $0.archiveStatus = .saving
        }
        await store.receive(\.archiveCompleted) {
            $0.archiveStatus = .failed(CocoaError(.fileWriteUnknown).localizedDescription)
        }
        #expect(!store.state.canKeepAppCopy)
        await store.send(.homeTapped) { $0.pendingExit = .homeRequested }
        await store.send(.discardCancelled) { $0.pendingExit = nil }
        await store.send(.archiveRequested) { $0.archiveStatus = .saving }
        await store.send(.archiveRequested)
        await store.send(.keepAppCopyTapped)
        await store.send(.saveToPhotoLibraryTapped)
        await store.send(.playerPresentedChanged(true))
        await store.send(.homeTapped)
        await store.send(.startAnotherTapped)
        await store.send(.backToEditTapped)
        await store.send(.discardConfirmed)
        completion.finish()
        await store.receive(\.archiveCompleted) { $0.archiveStatus = .saved }
        await store.send(.archiveRequested)
        await store.send(.keepAppCopyTapped)
        await store.send(.homeTapped)
        await store.receive(\.delegate, .homeRequested)
        let attempt = RecordingArchive.Record(id: id, photoAssetIdentifier: nil, coverSource: movie, keepAppCopy: true)
        #expect(await archive.records == [attempt, attempt])
    }

    @Test func recoveredMP4RemainsPlayableAfterPhotoRetryAndTemporaryFileRemoval() async throws {
        let files = FileManager.default
        let documents = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: documents, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: documents) }
        let fixture = try await BundledDevMediaSource().resolve(assetIDs: ["dev-jeju-sea"])
        let source = documents.appendingPathComponent("export.mp4")
        try files.copyItem(at: #require(fixture.first?.videoURL), to: source)
        let container = try ModelContainer(for: Film.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let archive = SwiftDataFilmArchive(container: container, documents: documents)
        let writes = LockIsolated(0)
        let charges = LockIsolated(0)
        let renders = LockIsolated(0)
        let store = TestStore(initialState: ExportFeature.State()) { ExportFeature() } withDependencies: {
            $0.uuid = .incrementing
            $0.date.now = .distantPast
            $0.filmArchive = archive
            $0.filmStoragePreference.load = { .photosOnly }
            $0.filmStoragePreference.save = { _ in Issue.record("Changed default storage") }
            $0.exportQuotaClient = .tracking { _ in charges.withValue { $0 += 1 } }
            $0.filmComposer = CompositionClient(export: { _, _, _, _, _, _ in
                renders.withValue { $0 += 1 }
                return AsyncStream {
                    $0.yield(.completed(source))
                    $0.finish()
                }
            })
            var photos = PhotoLibraryClient.testValue
            photos.saveVideoToPhotoLibrary = { url in
                #expect(url == source)
                return writes.withValue {
                    $0 += 1
                    return $0 == 1 ? .denied : .ok(localIdentifier: "linked-photo")
                }
            }
            $0.photoWriter = photos
        }
        store.exhaustivity = .off
        await store.send(.startExport(clips: fixture, rotations: [:], transforms: [:], clipLabels: [:]))
        await store.receive(\.exportCompleted)
        await store.receive(\.saveCompleted, .denied)
        #expect(store.state.canKeepAppCopy)
        #expect(try container.mainContext.fetchCount(FetchDescriptor<Film>()) == 0)
        await store.send(.keepAppCopyTapped)
        await store.receive(\.archiveCompleted, timeout: .seconds(5))
        #expect(store.state.archiveStatus == .saved)
        let saved = try #require(try container.mainContext.fetch(FetchDescriptor<Film>()).first)
        let filename = try #require(saved.movieFilename)
        #expect(saved.id == store.state.entry?.id && saved.photoAssetIdentifier == nil)
        await store.send(.saveToPhotoLibraryTapped)
        await store.receive(\.saveCompleted, .ok(localIdentifier: "linked-photo"))
        await store.receive(\.archiveCompleted)
        await store.finish()
        #expect(saved.movieFilename == filename && saved.photoAssetIdentifier == "linked-photo")
        #expect(try container.mainContext.fetchCount(FetchDescriptor<Film>()) == 1)
        #expect(charges.value == 1 && renders.value == 1 && writes.value == 2)
        try files.removeItem(at: source)
        let movie = AVURLAsset(url: documents.appendingPathComponent(filename))
        let playable = try await movie.load(.isPlayable)
        let frame = try await AVAssetImageGenerator(asset: movie).image(at: .zero).image
        #expect(playable && frame.width > 0 && frame.height > 0)
    }

    @Test func failedCoverExtractionNeverRestoresTheSourceThumbnailOrCopiesTheMovie() async throws {
        let container = try ModelContainer(for: Film.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let documents = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: documents) }
        let archive = SwiftDataFilmArchive(container: container, documents: documents)
        let entry = FilmArchiveEntry(id: UUID(), title: "ChalNa", createdAt: .distantPast,
                                     thumbnail: Data([1]), clipCount: 1, liveCount: 0, duration: 1)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mp4")
        try Data([1, 2, 3]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let leavingScreen = Task {
            try await archive.archive(entry, photoAssetIdentifier: "exported-photo", coverSource: url, keepAppCopy: false)
        }
        leavingScreen.cancel()
        async let duplicate = archive.archive(entry, photoAssetIdentifier: "exported-photo", coverSource: url, keepAppCopy: false)
        _ = try await leavingScreen.value
        _ = try await duplicate
        let films = try container.mainContext.fetch(FetchDescriptor<Film>())
        #expect(films.count == 1)
        let film = try #require(films.first)
        #expect(film.photoAssetIdentifier == "exported-photo")
        #expect(entry.thumbnail != nil && film.thumbnailData == nil)
        #expect(film.movieFilename == nil)
        #expect(!FileManager.default.fileExists(atPath: documents.appendingPathComponent("app-films").path))
        try await archive.remove(id: entry.id)
        #expect(try container.mainContext.fetchCount(FetchDescriptor<Film>()) == 0)
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test func archiveKeepsOneAppCopyAndLinksThePhotoOnRetry() async throws {
        let files = FileManager.default
        let documents = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: documents, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: documents) }
        let container = try ModelContainer(for: Film.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let archive = SwiftDataFilmArchive(container: container, documents: documents)
        let entry = FilmArchiveEntry(id: UUID(), title: "ChalNa", createdAt: .distantPast,
                                     thumbnail: Data([1]), clipCount: 1, liveCount: 0, duration: 1)
        let source = documents.appendingPathComponent("export.mp4")
        try Data([1, 2, 3]).write(to: source)

        _ = try await archive.archive(entry, photoAssetIdentifier: nil, coverSource: source, keepAppCopy: true)
        let film = try #require(try container.mainContext.fetch(FetchDescriptor<Film>()).first)
        #expect(film.photoAssetIdentifier == nil)
        #expect(film.thumbnailData == nil)
        let copiedMovie = documents.appendingPathComponent(try #require(film.movieFilename))
        #expect(try Data(contentsOf: copiedMovie) == Data([1, 2, 3]))

        try Data([4, 5, 6]).write(to: source)
        _ = try await archive.archive(entry, photoAssetIdentifier: "retried-photo", coverSource: source, keepAppCopy: true)
        #expect(film.photoAssetIdentifier == "retried-photo")
        #expect(try Data(contentsOf: copiedMovie) == Data([1, 2, 3]))
        #expect(try container.mainContext.fetchCount(FetchDescriptor<Film>()) == 1)

        try SwiftDataFilmArchive.removeLegacyMovieFiles(in: documents)
        var films = archive.films().makeAsyncIterator()
        let savedFilms = try await films.next()
        #expect(savedFilms?.first?.appMovieURL?.standardizedFileURL == copiedMovie.standardizedFileURL)

        try await archive.remove(id: entry.id)
        #expect(!files.fileExists(atPath: copiedMovie.path))
        #expect(files.fileExists(atPath: source.path))
        #expect(try container.mainContext.fetchCount(FetchDescriptor<Film>()) == 0)
    }

    @Test func legacyCleanupRemovesOnlyTheAppMovieDirectory() throws {
        let files = FileManager.default
        let documents = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let legacyFilms = documents.appendingPathComponent("films", isDirectory: true)
        let unrelatedFile = documents.appendingPathComponent("other.mp4")
        try files.createDirectory(at: legacyFilms, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: documents) }
        try Data([3]).write(to: legacyFilms.appendingPathComponent("film.mp4"))
        try Data([3]).write(to: legacyFilms.appendingPathComponent(".interrupted.partial"))
        try Data([4]).write(to: unrelatedFile)

        try SwiftDataFilmArchive.removeLegacyMovieFiles(in: documents)
        try SwiftDataFilmArchive.removeLegacyMovieFiles(in: documents)

        #expect(!files.fileExists(atPath: legacyFilms.path))
        #expect(try Data(contentsOf: unrelatedFile) == Data([4]))
    }
}

private struct RecordingAnalytics: AnalyticsTracker {
    let events = LockIsolated<[AnalyticsEvent]>([])

    func log(_ event: AnalyticsEvent) { events.withValue { $0.append(event) } }
    func setUserProperty(_ value: String?, forName name: String) {}
}

private actor RecordingArchive: FilmArchiving {
    struct Record: Equatable, Sendable {
        let id: UUID
        let photoAssetIdentifier: String?
        let coverSource: URL
        let keepAppCopy: Bool
    }

    private let failFirst: Bool
    private let waitForCompletion: AsyncStream<Void>?
    private(set) var records: [Record] = []

    init(failFirst: Bool = false, waitForCompletion: AsyncStream<Void>? = nil) {
        self.failFirst = failFirst
        self.waitForCompletion = waitForCompletion
    }

    func archive(_ entry: FilmArchiveEntry, photoAssetIdentifier: String?, coverSource: URL, keepAppCopy: Bool) async throws -> Data? {
        records.append(Record(id: entry.id, photoAssetIdentifier: photoAssetIdentifier, coverSource: coverSource, keepAppCopy: keepAppCopy))
        if failFirst && records.count == 1 { throw CocoaError(.fileWriteUnknown) }
        if let waitForCompletion {
            var gate = waitForCompletion.makeAsyncIterator()
            _ = await gate.next()
        }
        return nil
    }
}

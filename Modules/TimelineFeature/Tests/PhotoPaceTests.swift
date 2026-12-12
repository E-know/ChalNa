import AppCore
import ComposableArchitecture
import Foundation
import Models
import Testing
@testable import TimelineFeature

@MainActor
struct PhotoPaceTests {
    private func scene(
        _ kind: ClipKind = .photo,
        duration: Double = 3,
        range: ClosedRange<Double>? = nil,
        source: UUID = UUID()
    ) -> Clip {
        var clip = Clip(kind: kind, capturedAt: .distantPast, duration: duration, preset: .cafe,
                        thumbnailData: Data([1]), videoURL: URL(fileURLWithPath: "/tmp/\(source).mov"),
                        hasCaptureDate: false, selectionID: source)
        if let range { clip.setTrimRange(range) }
        return clip
    }

    private func makeStore(_ session: EditSession, index: Int = 0, playhead: Double = 0) -> TestStoreOf<TimelineFeature> {
        let store = TestStore(initialState: TimelineFeature.State(
            clips: session.clips, currentIndex: index, playheadSeconds: playhead
        )) {
            TimelineFeature()
        } withDependencies: {
            $0.editSession = session
            $0.uuid = .incrementing
        }
        store.exhaustivity = .off
        return store
    }

    private func apply(_ seconds: Double, in store: TestStoreOf<TimelineFeature>) async {
        await store.send(.photoPaceTapped)
        await store.send(.photoPaceSelected(seconds))
        await store.send(.photoPaceApplyTapped)
    }

    @Test func resumingWithNewMotionKeepsPreviousPhotoTrimsOnlyForTheSamePhotos() async throws {
        let original = [scene(range: 0.3...2.2), scene(range: 0.6...2.5)]
        let session = EditSession(clips: original)
        let store = makeStore(session)
        await apply(1, in: store)
        let history = try #require(store.state.photoPaceHistory)
        let movie = scene(.video, duration: 5)
        var resumed = TimelineFeature.State(clips: session.clips + [movie], restoring: history)
        resumed.photoPace = PhotoPace(id: UUID(), clips: resumed.clips, history: resumed.photoPaceHistory)
        resumed.photoPace?.selectRestore()
        let didRestore = resumed.applyPhotoPace()
        #expect(didRestore)
        #expect(resumed.clips == original + [movie])
        #expect(resumed.photoPaceHistory == nil)
        #expect(TimelineFeature.State(clips: session.clips + [scene()], restoring: history).photoPaceHistory == nil)
        #expect(TimelineFeature.State(clips: original, restoring: history).photoPaceHistory == nil)
    }

    @Test func requiresPausedPhotosAndExplicitConfirmation() async {
        let motion = makeStore(EditSession(clips: [scene(.live), scene(.video)]))
        #expect(motion.state.photoCount == 0)
        await motion.send(.photoPaceTapped)
        #expect(motion.state.photoPace == nil)

        let original = [scene(), scene()]
        let session = EditSession(clips: original)
        let store = makeStore(session, index: 1, playhead: 4)
        await store.send(.togglePlay)
        #expect(!store.state.canEditPhotoPace)
        await store.send(.photoPaceTapped)
        #expect(store.state.photoPace == nil && store.state.isPlaying)
        await store.send(.togglePlay)
        await store.send(.photoPaceTapped)
        #expect(store.state.photoPace?.selectedSeconds == 3)
        #expect(store.state.photoPace?.canApply == false)
        #expect(store.state.photoPace?.canRestore == false)
        await store.send(.photoPaceRestoreSelected)
        await store.send(.photoPaceApplyTapped)
        #expect(store.state.photoPace != nil)
        await store.send(.togglePlay)
        await store.send(.playheadElapsedUpdated(1.5))
        #expect(!store.state.isPlaying && store.state.playheadSeconds == 4)
        await store.send(.photoPaceSelected(1))
        for invalid in [Double.nan, .infinity, -1, 0, 0.51, 4] {
            await store.send(.photoPaceSelected(invalid))
        }
        #expect(store.state.photoPace?.selectedSeconds == 1)
        #expect(store.state.photoPace?.currentDuration == 6)
        #expect(store.state.photoPace?.proposedDuration == 2)
        #expect(store.state.clips == original && session.clips == original)
        await store.send(.photoPaceDismissed)
        await store.send(.photoPaceApplyTapped)
        #expect(store.state.photoPace == nil && store.state.playheadSeconds == 4)
        #expect(store.state.clips == original && session.clips == original)
    }

    @Test(arguments: [0.5, 1.0, 1.5, 2.0, 3.0])
    func setsEveryPhotoFromZeroAndResetsOnlyChangedCurrentScene(seconds: Double) async {
        let source = UUID()
        let original = [
            scene(range: 0.5...2.75, source: source), scene(range: 1...2.5, source: source),
            scene(duration: 1, range: 0.25...1),
        ]
        let session = EditSession(clips: original)
        let store = makeStore(session, index: 1, playhead: 3)
        await store.send(.photoPaceTapped)
        #expect(store.state.photoPace?.photoCount == 3)
        #expect(store.state.photoPace?.selectedSeconds == nil)
        await store.send(.photoPaceSelected(seconds))
        let total = 2 * seconds + min(1, seconds)
        #expect(store.state.photoPace?.proposedDuration == total)
        await store.send(.photoPaceApplyTapped)
        #expect(store.state.clips.map(\.id) == original.map(\.id))
        #expect(store.state.clips.map(\.trimRange) == [0...seconds, 0...seconds, 0...min(1, seconds)])
        #expect(store.state.currentIndex == 1 && store.state.playheadSeconds == seconds)
        #expect(store.state.totalDuration == total)
        #expect(session.clips == store.state.clips && !store.state.isPlaying)
        await store.send(.photoPaceTapped)
        await store.send(.photoPaceRestoreSelected)
        #expect(store.state.photoPace?.proposedDuration == 4.5)
        #expect(store.state.photoPace?.selectedSeconds == nil)
        await store.send(.photoPaceApplyTapped)
        #expect(store.state.clips == original && session.clips == original)
        #expect(store.state.playheadSeconds == 2.25)
    }

    @Test func preservesMotionEditsLyricsAndCurrentVideoPositionAcrossRestore() async throws {
        let first = scene(range: 0.5...2.5)
        let video = scene(.video, duration: 8, range: 1...5)
        let live = scene(.live, range: 1...2.5)
        let last = scene()
        let session = EditSession(clips: [first, video, live, last], rotations: [first.id: .r90],
                                  labels: [first.id: ClipLabel(text: "출발")],
                                  transforms: [last.id: ClipTransform(scale: 1.5)])
        let track = try #require(LyricsTrack(id: 9, title: "길", artist: "가수", album: "앨범",
                                             duration: 20, syncedLyrics: "[00:01.00] 한 줄"))
        let lyrics = try #require(FilmLyrics(track: track, startSeconds: 1))
        session.lyrics = lyrics
        let store = makeStore(session, index: 1, playhead: 3.25)
        await apply(1, in: store)
        #expect(store.state.currentClip == video && store.state.playheadSeconds == 2.25)
        #expect(store.state.clips[2] == live)
        #expect(store.state.totalDuration == 7.5)
        #expect(session.lyrics == lyrics)
        #expect(session.rotation(for: first.id) == .r90 && session.label(for: first.id).text == "출발")
        #expect(session.transform(for: last.id) == ClipTransform(scale: 1.5))

        await store.send(.clipMoved(id: last.id, toIndex: 0))
        await store.send(.trimTapped)
        await store.send(.trimCommitted(1...3, thumbnail: nil))
        let adjusted = try #require(store.state.currentClip)
        #expect(adjusted.trimRange == 1...3)
        await store.send(.playheadElapsedUpdated(0.75))
        let beforeRestore = store.state.clips
        await store.send(.photoPaceTapped)
        #expect(store.state.photoPace?.canRestore == true)
        await store.send(.photoPaceRestoreSelected)
        #expect(store.state.photoPace?.isRestoring == true)
        #expect(store.state.photoPace?.proposedDuration == 8.5)
        #expect(session.clips == beforeRestore)
        await store.send(.photoPaceDismissed)
        #expect(store.state.clips == beforeRestore)
        await store.send(.photoPaceTapped)
        await store.send(.photoPaceRestoreSelected)
        await store.send(.photoPaceApplyTapped)
        #expect(store.state.clips == [last, first, adjusted, live])
        #expect(store.state.playheadSeconds == 5.75)
        #expect(session.clips == store.state.clips && session.lyrics == lyrics)
        await store.send(.photoPaceTapped)
        #expect(store.state.photoPace?.canRestore == false)
    }

    @Test func repeatedApplyOnlyRestoresTheLastChange() async {
        let session = EditSession(clips: [scene(), scene(range: 0...1)])
        let store = makeStore(session, index: 1, playhead: 3.25)
        await apply(1, in: store)
        #expect(store.state.playheadSeconds == 1.25)
        await apply(2, in: store)
        #expect(store.state.playheadSeconds == 2)
        await store.send(.photoPaceTapped)
        await store.send(.photoPaceRestoreSelected)
        #expect(store.state.photoPace?.proposedDuration == 2)
        await store.send(.photoPaceSelected(2))
        #expect(store.state.photoPace?.isRestoring == false)
        #expect(store.state.photoPace?.canApply == false)
        await store.send(.photoPaceRestoreSelected)
        await store.send(.photoPaceApplyTapped)
        #expect(session.clips.map(\.duration) == [1, 1])
        await store.send(.photoPaceTapped)
        #expect(store.state.photoPace?.canRestore == false)
    }

    @Test func manualPhotoTrimInvalidatesHistoryEvenIfTrimIsChangedBack() async {
        let session = EditSession(clips: [scene(), scene()])
        let store = makeStore(session)
        await apply(1, in: store)
        await store.send(.trimTapped)
        await store.send(.trimCommitted(0.5...2, thumbnail: Data([2])))
        await store.send(.trimTapped)
        await store.send(.trimCommitted(0...1, thumbnail: Data([3])))
        await store.send(.photoPaceTapped)
        #expect(store.state.photoPace?.canRestore == false)
        await store.send(.photoPaceRestoreSelected)
        await store.send(.photoPaceApplyTapped)
        #expect(session.clips.map(\.duration) == [1, 1])
        #expect(session.clips.first?.thumbnailData == Data([3]))
    }

    @Test(arguments: [true, false])
    func changingTheSetOfPhotosInvalidatesHistory(adding: Bool) async {
        let session = EditSession(clips: [scene(), scene()])
        let store = makeStore(session)
        await apply(1.5, in: store)
        if adding {
            await store.send(.trimTapped)
            await store.send(.trimAdded(0...2, thumbnail: nil))
        } else {
            let removed = session.clips[0].id
            await store.send(.deleteCurrentRequested)
            await store.send(.deleteAlert(.presented(.confirm(removed))))
        }
        await store.send(.photoPaceTapped)
        #expect(store.state.photoPace?.canRestore == false)
        #expect(store.state.photoPace?.photoCount == (adding ? 3 : 1))
    }

    @Test func syncRejectsStaleDraftAndOnlyPreservesHistoryForUnchangedPhotos() async {
        let session = EditSession(clips: [scene(), scene(.video)])
        let store = makeStore(session)
        await apply(0.5, in: store)
        session.clips.reverse()
        await store.send(.syncFromSession(clips: session.clips, title: "제주"))
        await store.send(.photoPaceTapped)
        #expect(store.state.photoPace?.canRestore == true)
        await store.send(.photoPaceRestoreSelected)
        session.clips[1].setTrimRange(1...2)
        let synced = session.clips
        await store.send(.syncFromSession(clips: synced, title: "제주"))
        await store.send(.photoPaceApplyTapped)
        #expect(store.state.photoPace == nil)
        #expect(store.state.clips == synced && session.clips == synced)
        await store.send(.photoPaceTapped)
        #expect(store.state.photoPace?.canRestore == false)
    }
}

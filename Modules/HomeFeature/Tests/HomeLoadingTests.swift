import AppCore
import ComposableArchitecture
import Foundation
import HomeFeature
import Testing

@MainActor
struct HomeLoadingTests {
    @Test(arguments: [true, false])
    func emptyLibraryWaitsForBothSnapshots(filmsFirst: Bool) {
        let store = Store(initialState: HomeFeature.State()) { HomeFeature() }
        #expect(store.isLoading)
        store.send(filmsFirst ? .filmsLoaded([]) : .photocardsLoaded([]))
        #expect(store.isLoading)
        store.send(filmsFirst ? .photocardsLoaded([]) : .filmsLoaded([]))
        #expect(!store.isLoading)
    }

    @Test func firstAvailableContentEndsLoading() {
        let store = Store(initialState: HomeFeature.State()) { HomeFeature() }
        let card = ArchivedPhotocard(id: UUID(), createdAt: .now, fileURL: nil,
                                    isVideo: false, photoCount: 3, thumbnailData: nil)
        store.send(.photocardsLoaded([card]))
        #expect(!store.isLoading)
        store.send(.filmsLoaded([]))
        #expect(store.photocards == [card])
        #expect(!store.isLoading)
    }

    @Test func unavailablePhotocardsDoNotBlockTheLibrary() {
        let store = Store(initialState: HomeFeature.State()) { HomeFeature() }
        store.send(.filmsLoaded([]))
        store.send(.photocardReadEnded)
        #expect(!store.isLoading)
        #expect(!store.readFailed)
    }

    @Test func readFailureShowsRetryWhilePhotocardsArePending() {
        let store = Store(initialState: HomeFeature.State()) { HomeFeature() }
        store.send(.readFailed)
        #expect(!store.isLoading)
        #expect(store.readFailed)
    }
}

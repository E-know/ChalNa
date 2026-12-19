import AnalyticsService
import AppCore
import ComposableArchitecture
import CompositionService
import DesignSystem
import FilmLibrary
import FilmStillFeature
import FirebaseCore
import Models
import PhotosService
import SwiftData
import SwiftUI

@main
struct ChalNaApp: App {
    private let library: Result<ModelContainer, Error>
    @Environment(\.scenePhase) private var scenePhase
    private let languageStore: AppLanguageStore

    private static var usesLiveServices: Bool {
        #if DEBUG
        // 로컬 상점보다 결제·분석 리스너가 먼저 실행되면 상점 환경이 샌드박스로 고정될 수 있다.
        // 호스트 테스트에서는 테스트 세션이 모든 거래 관찰을 직접 시작한다.
        let environment = ProcessInfo.processInfo.environment
        if environment["XCTestConfigurationFilePath"] != nil || environment["XCTestBundlePath"] != nil
            || NSClassFromString("XCTestCase") != nil { return false }
        #endif
        return AppMode.current == .real && !AppMode.isShowcase
    }

    private static var usesAnalytics: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["CHALNA_STUDIO_LOCAL"] == "1" { return false }
        #endif
        return usesLiveServices
    }

    init() {
        PickerWorkspace.cleanPreviousImports()
        if Self.usesLiveServices {
            StudioStore.shared.start()
        }
        let languages = AppLanguageStore()
        languageStore = languages
        let library = Result { try ModelContainer(for: Film.self, Photocard.self) }
        self.library = library

        if Self.usesAnalytics,
           Bundle.main.url(forResource: "GoogleService-Info", withExtension: "plist") != nil {
            FirebaseApp.configure()
        }
        let tracker: any AnalyticsTracker = Self.usesAnalytics && FirebaseApp.app() != nil
            ? FirebaseAnalyticsTracker() : NoopAnalyticsTracker()
        let photos = PhotoLibraryClient.liveValue
        prepareDependencies {
            $0.analyticsTracker = tracker
            $0.appLanguageWriter = languages
            $0.filmComposer = AVFoundationCompositionService()
            $0.photoWriter = photos
            $0.stillWriter = photos.saveJPEGToPhotoLibrary
            $0.seriesWriter = photos.saveJPEGsToPhotoLibrary
            $0.videoWriter = photos.saveVideoToPhotoLibrary
            $0.videosWriter = photos.saveVideosToPhotoLibrary
            $0.printMotionLoader = { photo, folder in
                await PrintLivePhotoMotion.pairedVideo(from: photo.provider, in: folder)
            }
            $0.filmVideo = FilmVideoClient(
                availability: photos.videoAvailability,
                loadPlayerItem: photos.loadPlayerItem,
                loadShareURL: photos.loadShareURL,
                changes: photos.photoLibraryChanges,
                requestAccess: { _ = await photos.requestAuthorization() }
            )
            #if DEBUG
            if AppMode.current == .devMock,
               ProcessInfo.processInfo.environment["CHALNA_UI_TEST_ISOLATE_EXPORT_QUOTA"] == "1" {
                $0.exportQuotaClient = .tracking()
                if ProcessInfo.processInfo.environment["CHALNA_UI_TEST_SLOW_FIRST_COPY"] == "1" {
                    let delayed = LockIsolated(false)
                    $0.filmVideo.loadShareURL = { id in
                        if delayed.withValue({ previous in
                            defer { previous = true }
                            return !previous
                        }) {
                            do { try await Task.sleep(for: .seconds(45)) } catch { return nil }
                        }
                        return await photos.loadShareURL(id)
                    }
                }
                if ProcessInfo.processInfo.environment["CHALNA_UI_TEST_DENY_VIDEO_SAVE"] == "1" {
                    var denied = photos
                    denied.saveVideoToPhotoLibrary = { _ in .denied }
                    $0.photoWriter = denied
                }
            }
            #endif
            if case let .success(container) = library {
                let archive = SwiftDataFilmArchive(container: container)
                $0.filmArchive = archive
                $0.filmRemoval = archive
                $0.filmReader = archive
                let photocards = SwiftDataPhotocardArchive(container: container)
                $0.photocardArchive = photocards
                $0.photocardReader = photocards
                $0.photocardRemoval = photocards
            }
        }
        Task.detached(priority: .utility) {
            try? SwiftDataFilmArchive.removeLegacyMovieFiles()
        }
        // 이전 실행에서 남은 움직이는 인화 임시 영상을 정리한다. 편집기가 열리기 전에 끝나야 새 파일을 지우지 않는다.
        MotionPrintFiles.removeAll()
        RemovedSettingsCleanup.run()
    }

    var body: some Scene {
        WindowGroup {
            switch library {
            case let .success(container):
                ContentView()
                    .font(ChalNaTypography.body)
                    .environment(languageStore)
                    .modelContainer(container)
                    .onChange(of: scenePhase) { _, phase in
                        guard phase == .active, Self.usesLiveServices else { return }
                        Task { await StudioStore.shared.refresh() }
                    }
            case let .failure(error):
                ContentUnavailableView {
                    Text("필름 보관함을 열 수 없어요")
                } description: {
                    Text(verbatim: error.localizedDescription)
                }
                .chalNaScreen()
            }
        }
    }
}

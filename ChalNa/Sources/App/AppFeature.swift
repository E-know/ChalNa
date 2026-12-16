import ComposableArchitecture
import Foundation
import AppCore
import AnalyticsService
import HomeFeature
import MediaPickerFeature
import TimelineFeature
import ExportFeature
import FilmDetailFeature
import FilmStillFeature
import PhotosService
import SettingsFeature

/// 앱 루트 Reducer. Home 의 편집 흐름은 StackState, 설정은 독립된 화면으로 관리한다.
/// 화면 전환은 각 자식 Feature 의 `delegate` 액션을 여기서 해석한다.
/// 시스템 뒤로 가기는 NavigationStack의 path 바인딩, 작업 완료에 따른 pop은 자식 리듀서가 처리한다.
@Reducer
public struct AppFeature {
    public init() {}

    @ObservableState
    public struct State {
        public var home = HomeFeature.State()
        public var path = StackState<Path.State>()
        @Presents public var settings: SettingsFeature.State?
        @Presents public var quotaAlert: AlertState<LimitAction>?
        public var showsStudio = false
        var retainedPhotoPace: PhotoPaceHistory?

        public init() {}
    }

    public enum LimitAction: Equatable {
        case openStudio
    }

    public enum Action {
        case home(HomeFeature.Action)
        case path(StackActionOf<Path>)
        case settings(PresentationAction<SettingsFeature.Action>)
        case quotaAlert(PresentationAction<LimitAction>)
        case studioPresented(Bool)
        case studioUnlocked
    }

    @Reducer
    public enum Path {
        case mediaPicker(MediaPickerFeature)
        case timeline(TimelineFeature)
        case export(ExportFeature)
        case filmDetail(FilmDetailFeature)
        case clipAdjust(ClipAdjustFeature)
        case livePhotoGuide(LivePhotoGuideFeature)
    }

    @Dependency(\.analyticsTracker) var analyticsTracker
    @Dependency(\.editSession) var editSession
    @Dependency(\.exportQuotaClient) var exportQuotaClient
    @Dependency(\.filmOutputResolution) var filmOutputResolution

    public var body: some ReducerOf<Self> {
        Scope(state: \.home, action: \.home) {
            HomeFeature()
        }

        Reduce { state, action in
            switch action {
            // MARK: Home delegate

            case let .home(.delegate(delegateAction)):
                switch delegateAction {
                case .newVlogRequested:
                    guard state.path.isEmpty, state.settings == nil, !state.showsStudio,
                          canStartFilm(state: &state) else { return .none }
                    pushMediaPicker(state: &state)
                case .settingsRequested:
                    state.settings = SettingsFeature.State()
                case .livePhotoGuideRequested:
                    guard state.path.isEmpty, state.settings == nil, !state.showsStudio else { return .none }
                    state.path.append(.livePhotoGuide(LivePhotoGuideFeature.State()))
                case let .filmDetailRequested(filmID):
                    state.path.append(.filmDetail(FilmDetailFeature.State(filmID: filmID)))
                    analyticsTracker.log(.filmDetailOpened(filmID: filmID))
                }
                return .none

            case let .path(.popFrom(id)):
                switch state.path[id: id] {
                case let .timeline(timeline)?:
                    state.retainedPhotoPace = nil
                    // popFrom은 부모가 이 액션을 처리한 뒤에 스택에서 화면을 꺼낸다.
                    guard let pickerID = state.path.ids.prefix(while: { $0 != id }).last,
                          case var .mediaPicker(picker)? = state.path[id: pickerID],
                          case .photoLibrary = picker.source else {
                        editSession.clear()
                        return .none
                    }
                    picker.resumeEditing(editSession.clips)
                    if let history = timeline.photoPaceHistory, history.matches(picker.retainedClips) {
                        state.retainedPhotoPace = history
                    }
                    state.path[id: pickerID] = .mediaPicker(picker)
                    editSession.continueEditing(clips: picker.retainedClips, title: editSession.title)
                case .mediaPicker?:
                    state.retainedPhotoPace = nil
                    editSession.clear()
                default: break
                }
                return .none

            case let .path(.element(id: id, action: .mediaPicker(.photoAssetTapped))):
                // 자식이 제외한 원본과 그 장면들의 편집 정보를 즉시 놓는다.
                if case let .mediaPicker(picker)? = state.path[id: id], !editSession.clips.isEmpty {
                    if state.retainedPhotoPace?.matches(picker.retainedClips) == false {
                        state.retainedPhotoPace = nil
                    }
                    editSession.continueEditing(clips: picker.retainedClips, title: editSession.title)
                }
                return .none

            // MARK: MediaPicker delegate

            case let .path(.element(id: pickerID, action: .mediaPicker(.delegate(delegateAction)))):
                switch delegateAction {
                case let .selectionConfirmed(clips, title):
                    guard state.path.ids.last == pickerID else { return .none }
                    if case let .mediaPicker(picker)? = state.path[id: pickerID], picker.isResuming {
                        editSession.continueEditing(clips: clips, title: title)
                    } else {
                        state.retainedPhotoPace = nil
                        editSession.replace(clips: clips, title: title)
                    }
                    let timeline = TimelineFeature.State(title: editSession.title, clips: editSession.clips,
                                                         restoring: state.retainedPhotoPace)
                    state.retainedPhotoPace = nil
                    state.path.append(.timeline(timeline))
                    analyticsTracker.log(.timelineOpened)
                }
                return .none

            // MARK: Timeline delegate

            case let .path(.element(id: _, action: .timeline(.delegate(delegateAction)))):
                switch delegateAction {
                case .exportRequested:
                    state.path.append(.export(ExportFeature.State(resolution: filmOutputResolution.get())))
                    analyticsTracker.log(.exportScreenOpened)
                case let .clipAdjustRequested(clipID):
                    state.path.append(.clipAdjust(ClipAdjustFeature.State(clipID: clipID)))
                }
                return .none

            // MARK: Export delegate

            case let .path(.element(id: id, action: .export(.delegate(delegateAction)))):
                let temporaryMovie: URL? = if case let .export(export)? = state.path[id: id] {
                    export.exportedURL
                } else { nil }
                switch delegateAction {
                case .homeRequested:
                    editSession.clear()
                    state.path.removeAll()
                case .newFilmRequested:
                    guard canStartFilm(state: &state) else { return .none }
                    editSession.clear()
                    state.path.removeAll()
                    pushMediaPicker(state: &state)
                }
                guard let temporaryMovie else { return .none }
                return .run { _ in try? FileManager.default.removeItem(at: temporaryMovie) }

            case .studioUnlocked:
                // 인증이 늦었을 때도 사용자가 닫은 안내나 다른 화면에서 새 필름을 열지 않는다.
                guard state.quotaAlert != nil, exportQuotaClient.checkExport() == .allowed else { return .none }
                state.quotaAlert = nil
                if state.path.isEmpty, state.settings == nil, !state.showsStudio {
                    pushMediaPicker(state: &state)
                }
                return .none

            case .quotaAlert(.presented(.openStudio)):
                state.showsStudio = true
                return .none
            case let .studioPresented(presented):
                state.showsStudio = presented
                return .none
            case .home, .path, .settings, .quotaAlert:
                return .none
            }
        }
        .forEach(\.path, action: \.path)
        .ifLet(\.$settings, action: \.settings) { SettingsFeature() }
        .ifLet(\.$quotaAlert, action: \.quotaAlert)
    }

    // MARK: - Helpers

    private func canStartFilm(state: inout State) -> Bool {
        guard case let .blocked(reason) = exportQuotaClient.checkExport() else { return true }
        analyticsTracker.log(.exportQuotaBlocked(reason: reason.rawValue, stage: "film_entry"))
        state.quotaAlert = AlertState {
            TextState("필름 생성 한도에 도달했어요")
        } actions: {
            if StudioAccess.shared.canOffer {
                ButtonState(action: .openStudio) { TextState("찰나 스튜디오") }
            }
            ButtonState(role: .cancel) { TextState("확인") }
        } message: {
            TextState(verbatim: reason.message)
        }
        return false
    }

    private func pushMediaPicker(state: inout State) {
        let source = mediaPickerSource
        state.path.append(.mediaPicker(MediaPickerFeature.State(source: source)))
        let tag: MediaPickerSourceTag = switch source {
        case .photoLibrary: .photoLibrary
        case .devFixtures:  .devFixtures
        }
        analyticsTracker.log(.mediaPickerOpened(source: tag))
    }

    private var mediaPickerSource: MediaPickerSource {
        switch AppMode.current {
        case .real:    .photoLibrary
        case .devMock:
            #if DEBUG
            if ProcessInfo.processInfo.environment["CHALNA_UI_TEST_SYSTEM_PICKER"] == "1" {
                MediaPickerSource.photoLibrary
            } else {
                MediaPickerSource.devFixtures(BundledDevMediaSource())
            }
            #else
            .devFixtures(BundledDevMediaSource())
            #endif
        }
    }
}

import AnalyticsService
import AppCore
import ComposableArchitecture
import Foundation
import Models

@Reducer
public struct ExportFeature {
    public init() {}

    public enum ExportPhase: Equatable, Sendable {
        case idle, exporting, done, failed
        case limited(ExportQuotaBlockReason)
    }

    public enum SaveStatus: Equatable, Sendable {
        case idle, saving, saved, denied
        case failed(String)

        var allowsRetry: Bool {
            switch self {
            case .idle, .failed, .denied: true
            case .saving, .saved: false
            }
        }
    }

    @ObservableState
    public struct State: Equatable {
        public let resolution: FilmOutputResolution
        public var aspect: FilmOutputAspect = .story
        public var grade = FilmGrade()
        public var stamp: FilmStamp = .dateAndTime
        public var audio: FilmAudioLevel = .original
        public var phase: ExportPhase
        public var progress: Double
        public var exportedURL: URL?
        public var errorMessage: String?
        public var archiveStatus: SaveStatus = .idle
        public var photoStatus: SaveStatus = .idle
        public var storageMode: FilmStorageMode = .photosOnly
        public var photoAssetIdentifier: String?
        public var entry: FilmArchiveEntry?
        public var cover: Data?
        public var isPlayerPresented = false
        public var quotaUnlocked = false
        public var pendingExit: Action.Delegate?

        var isSaving: Bool { photoStatus == .saving || archiveStatus == .saving }
        fileprivate var needsDiscardConfirmation: Bool {
            phase == .done && exportedURL != nil && photoStatus != .saved && archiveStatus != .saved
        }

        public var canKeepAppCopy: Bool {
            guard needsDiscardConfirmation, !isSaving, entry != nil, storageMode == .photosOnly else { return false }
            switch photoStatus {
            case .denied, .failed: return true
            case .idle, .saving, .saved: return false
            }
        }

        public init(phase: ExportPhase = .idle, progress: Double = 0, exportedURL: URL? = nil,
                    resolution: FilmOutputResolution = .fullHD) {
            self.resolution = resolution
            self.phase = phase
            self.progress = progress
            self.exportedURL = exportedURL
        }
    }

    public enum Action {
        case confirmationAppeared
        case aspectSelected(FilmOutputAspect)
        case gradeApplied(FilmGrade)
        case stampSelected(FilmStamp)
        case audioSelected(FilmAudioLevel)
        case returnToConfirmation
        case startExport(clips: [Clip], rotations: [Clip.ID: ClipRotation], transforms: [Clip.ID: ClipTransform],
                         clipLabels: [Clip.ID: ClipLabel], lyrics: FilmLyrics? = nil, title: String = "")
        case exportProgress(Double)
        case exportCompleted(URL)
        case exportFailed(String)
        case keepAppCopyTapped
        case archiveRequested
        case archiveCompleted(TaskResult<Data?>)
        case saveToPhotoLibraryTapped
        case saveCompleted(FilmPhotoSaveResult)
        case playerPresentedChanged(Bool)
        case backToEditTapped
        case startAnotherTapped
        case homeTapped
        case discardConfirmed
        case discardCancelled
        case delegate(Delegate)

        public enum Delegate: Equatable {
            case homeRequested
            case newFilmRequested
        }
    }

    @Dependency(\.filmComposer) var composer
    @Dependency(\.photoWriter) var photoWriter
    @Dependency(\.analyticsTracker) var analyticsTracker
    @Dependency(\.exportQuotaClient) var exportQuotaClient
    @Dependency(\.filmArchive) var filmArchive
    @Dependency(\.filmStoragePreference) var filmStoragePreference
    @Dependency(\.uuid) var uuid
    @Dependency(\.date.now) var now
    @Dependency(\.dismiss) var dismiss

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .confirmationAppeared:
                state.quotaUnlocked = exportQuotaClient.isUnlocked()
                return .none

            case let .aspectSelected(aspect):
                guard state.phase == .idle else { return .none }
                state.aspect = aspect
                return .none

            case let .gradeApplied(grade):
                guard state.phase == .idle else { return .none }
                state.grade = grade.style == .original
                    ? FilmGrade()
                    : FilmGrade(style: grade.style, intensity: min(100, max(0, grade.intensity)))
                return .none

            case let .stampSelected(stamp):
                guard state.phase == .idle else { return .none }
                state.stamp = stamp
                return .none

            case let .audioSelected(level):
                guard state.phase == .idle else { return .none }
                state.audio = level
                return .none

            case .returnToConfirmation:
                guard state.phase == .failed, state.exportedURL == nil else { return .none }
                state.progress = 0
                state.errorMessage = nil
                state.entry = nil
                state.phase = .idle
                return .none

            case let .startExport(clips, rotations, transforms, clipLabels, lyrics, title):
                guard state.phase == .idle, !clips.isEmpty else { return .none }
                let id = uuid()
                if case let .blocked(reason) = exportQuotaClient.reserveExport(id) {
                    state.phase = .limited(reason)
                    state.errorMessage = reason.message
                    analyticsTracker.log(.exportFailed(reason: "quota_\(reason)"))
                    analyticsTracker.log(.exportQuotaBlocked(reason: reason.rawValue, stage: "export_start"))
                    return .none
                }
                state.storageMode = filmStoragePreference.load()
                state.entry = FilmArchiveEntry(
                    id: id, title: title.isEmpty ? "ChalNa" : title, createdAt: now,
                    thumbnail: clips.first?.thumbnailData, clipCount: clips.count,
                    liveCount: clips.filter { $0.kind == .live }.count,
                    duration: clips.reduce(0) { $0 + $1.duration },
                    photoCount: clips.filter { $0.kind == .photo }.count
                )
                state.phase = .exporting
                analyticsTracker.log(.exportStarted(clipCount: clips.count))
                let output = FilmVideoOutput(resolution: state.resolution, aspect: state.aspect,
                                             grade: state.grade, stamp: state.stamp, audio: state.audio)
                return .run { send in
                    // 예약은 합성 작업과 수명이 같다. 사진 앱 저장과 보관 재시도는 횟수에 영향을 주지 않는다.
                    var failure: String?
                    for await event in composer.export(clips: clips, rotations: rotations, transforms: transforms,
                                                       clipLabels: clipLabels, lyrics: lyrics, output: output) {
                        guard !Task.isCancelled else { break }
                        switch event {
                        case let .progress(p):
                            await send(.exportProgress(p))
                            continue
                        case let .completed(url):
                            exportQuotaClient.finishExport(id, true)
                            await send(.exportCompleted(url))
                            return
                        case let .failed(message):
                            failure = message
                        }
                        break
                    }
                    exportQuotaClient.finishExport(id, false)
                    guard !Task.isCancelled else { return }
                    await send(.exportFailed(failure ?? String(localized: "영상 만들기가 중단됐어요. 다시 시도해 주세요.",
                                                              bundle: AppLocalization.bundle, locale: AppLocalization.locale)))
                }

            case let .exportProgress(progress):
                guard state.phase == .exporting else { return .none }
                state.progress = progress
                return .none

            case let .exportCompleted(url):
                guard state.phase == .exporting else { return .none }
                state.progress = 1
                state.phase = .done
                state.exportedURL = url
                analyticsTracker.log(.exportCompleted(durationMs: nil))
                return startPhotoSave(state: &state)

            case let .exportFailed(message):
                guard state.phase == .exporting else { return .none }
                state.phase = .failed
                state.errorMessage = message
                analyticsTracker.log(.exportFailed(reason: message))
                return .none

            case .keepAppCopyTapped:
                guard state.canKeepAppCopy, state.pendingExit == nil else { return .none }
                // 이 필름의 저장 대상만 변경한다. 사진 앱 저장을 재시도할 때도 같은 사본을 유지한다.
                state.storageMode = .appAndPhotos
                return startArchive(state: &state)

            case .archiveRequested:
                return startArchive(state: &state)

            case let .archiveCompleted(result):
                guard state.archiveStatus == .saving else { return .none }
                switch result {
                case let .success(cover):
                    state.cover = cover
                    state.archiveStatus = .saved
                case let .failure(error):
                    state.archiveStatus = .failed(error.localizedDescription)
                }
                return .none

            case .saveToPhotoLibraryTapped:
                return startPhotoSave(state: &state)

            case let .saveCompleted(result):
                guard state.photoStatus == .saving else { return .none }
                switch result {
                case let .ok(localIdentifier):
                    state.photoAssetIdentifier = localIdentifier
                    state.photoStatus = .saved
                    analyticsTracker.log(.vlogSavedToLibrary)
                    if state.archiveStatus == .saved { state.archiveStatus = .idle }
                case .denied:
                    state.photoStatus = .denied
                    analyticsTracker.log(.vlogSaveFailed(reason: "denied"))
                case let .failed(message):
                    state.photoStatus = .failed(message)
                    analyticsTracker.log(.vlogSaveFailed(reason: message))
                }
                return startArchive(state: &state)

            case let .playerPresentedChanged(value):
                guard !value || (!state.isSaving && state.pendingExit == nil) else { return .none }
                state.isPlayerPresented = value
                return .none
            case .backToEditTapped:
                guard state.phase != .done, state.phase != .exporting, !state.isSaving else { return .none }
                return .run { _ in await dismiss() }
            case .startAnotherTapped:
                return requestExit(.newFilmRequested, state: &state)
            case .homeTapped:
                return requestExit(.homeRequested, state: &state)
            case .discardConfirmed:
                guard let destination = state.pendingExit, !state.isSaving else { return .none }
                state.pendingExit = nil
                return .send(.delegate(destination))
            case .discardCancelled:
                state.pendingExit = nil
                return .none
            case .delegate:
                return .none
            }
        }
    }

    private func requestExit(_ destination: Action.Delegate, state: inout State) -> Effect<Action> {
        guard state.phase == .done, !state.isSaving, state.pendingExit == nil else { return .none }
        guard state.needsDiscardConfirmation else { return .send(.delegate(destination)) }
        state.pendingExit = destination
        return .none
    }

    private func startArchive(state: inout State) -> Effect<Action> {
        let keepAppCopy = state.storageMode == .appAndPhotos
        let identifier = state.photoAssetIdentifier
        guard state.phase == .done, state.pendingExit == nil, let url = state.exportedURL, let entry = state.entry,
              keepAppCopy || identifier != nil, !state.isSaving, state.archiveStatus.allowsRetry else { return .none }
        state.archiveStatus = .saving
        return .run { send in
            await send(.archiveCompleted(TaskResult {
                try await filmArchive.archive(entry, photoAssetIdentifier: identifier, coverSource: url, keepAppCopy: keepAppCopy)
            }))
        }
    }

    private func startPhotoSave(state: inout State) -> Effect<Action> {
        guard state.phase == .done, state.pendingExit == nil, let url = state.exportedURL,
              !state.isSaving, state.photoStatus.allowsRetry else { return .none }
        state.photoStatus = .saving
        return .run { send in
            await send(.saveCompleted(photoWriter.saveVideo(at: url)))
        }
    }
}

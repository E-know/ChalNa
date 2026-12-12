import ComposableArchitecture
import Foundation
import Models
import PhotosService
import AnalyticsService

/// 시스템 선택기에서 고른 사진, Live Photo, 동영상을 장면으로 준비한다.
@Reducer
public struct MediaPickerFeature {
    public init() {}

    // MARK: - State

    @ObservableState
    public struct State {
        public let source: MediaPickerSource

        // 권한 + 사진 라이브러리
        public var photoAuthorizationStatus: PhotoLibraryAccess
        public var photoAssets: [PhotoLibraryAsset] = []
        public var assetThumbnails: [String: Data] = [:]
        public var media: [String: MediaLoadState] = [:]
        public var selectedAssetIDs: [String] = []
        /// 원본 목록과 별도로 보관한다. 같은 원본의 장면도 서로 떨어져 있을 수 있다.
        public fileprivate(set) var retainedClips: [Clip] = []
        public var isSystemPhotoPickerPresented: Bool = false
        public var isPreparingPickedMedia: Bool { preparingPickedMediaProgress != nil }
        public var preparingPickedMediaProgress: PreparingPickedMediaProgress?

        // Dev fixtures
        public var devAssets: [DevMediaAsset] = []
        public var selectedDevAssetIDs: [DevMediaAsset.ID] = []
        public var devErrorMessage: String?

        // 공통
        public var titleInput: String = ""
        public var isResolving: Bool = false

        /// 미리보기 시트로 띄울 선택된 미디어. nil 이면 시트가 닫혀 있음.
        public var previewAsset: PhotoLibraryAsset?

        public init(
            source: MediaPickerSource = .photoLibrary,
            photoAuthorizationStatus: PhotoLibraryAccess = .notDetermined
        ) {
            self.source = source
            self.photoAuthorizationStatus = photoAuthorizationStatus
        }
    }

    // MARK: - Action

    public enum Action {
        // Lifecycle
        case task
        case titleChanged(String)

        // Library launcher
        case photoLauncherTapped
        case systemPhotoPickerPresentedChanged(Bool)

        // Library data
        case systemPickerFinished([any PickedMediaLoading])
        case pickedMediaTransferProgress(importID: UUID, index: Int, fraction: Double)
        case pickedMediaLoaded(importID: UUID, index: Int, media: PickedMedia)
        case pickedMediaImportFinished(importID: UUID)
        case cancelPreparingPickedMedia
        case photoAssetTapped(PhotoLibraryAsset)

        // Preview
        case previewRequested(PhotoLibraryAsset)
        case previewDismissed

        // Media pipeline
        case startSyncingMedia(ids: [String])
        case mediaLoaded(id: String, MediaLoaded)

        // Dev fixtures
        case devAssetsLoaded([DevMediaAsset])
        case devAssetTapped(DevMediaAsset.ID)

        // Primary action
        case primaryActionTapped
        case devResolveCompleted(Result<[Clip], MediaPickerError>)

        case delegate(Delegate)

        /// 부모(AppFeature)가 화면 전환으로 해석하는 네비게이션 인텐트.
        public enum Delegate {
            /// 선택 확정 — 부모가 EditSession 에 싣고 Timeline 으로 push.
            case selectionConfirmed(clips: [Clip], title: String)
        }
    }

    public struct MediaLoaded: Equatable {
        public let thumbnail: Data?
        public let videoURL: URL?
        public let duration: TimeInterval?
        public let sourceStart: TimeInterval
        public let capturedAt: Date?
        public let displaySize: CGSize?

        public init(thumbnail: Data?, videoURL: URL?, duration: TimeInterval?, capturedAt: Date?, displaySize: CGSize?,
                    sourceStart: TimeInterval = 0) {
            self.thumbnail = thumbnail
            self.videoURL = videoURL
            self.duration = duration
            self.sourceStart = sourceStart
            self.capturedAt = capturedAt
            self.displaySize = displaySize
        }
    }

    public struct MediaPickerError: Error, Equatable {
        public let message: String
        public init(_ message: String) { self.message = message }
    }

    // MARK: - Dependencies

    @Dependency(\.photoLibraryClient) var photoLibraryClient
    @Dependency(\.analyticsTracker) var analyticsTracker
    @Dependency(\.uuid) var uuid

    private enum CancelID: Hashable {
        case importing(UUID)
    }

    private static let concurrentImports = 3

    // MARK: - Reducer

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .task:
                switch state.source {
                case .devFixtures(let source):
                    return .run { send in
                        let assets = await source.availableAssets()
                        await send(.devAssetsLoaded(assets))
                    }
                case .photoLibrary:
                    state.photoAuthorizationStatus = photoLibraryClient.authorizationStatus()
                    return .none
                }

            case let .titleChanged(title):
                state.titleInput = title
                return .none

            case .photoLauncherTapped:
                // PHPicker는 사용자가 고른 항목만 전달하므로 별도의 보관함 읽기 권한이 필요 없다.
                guard !state.isPreparingPickedMedia, !state.isSystemPhotoPickerPresented else { return .none }
                state.photoAuthorizationStatus = photoLibraryClient.authorizationStatus()
                state.isSystemPhotoPickerPresented = true
                return .none

            case let .systemPhotoPickerPresentedChanged(value):
                state.isSystemPhotoPickerPresented = value
                return .none

            case let .systemPickerFinished(selection):
                state.isSystemPhotoPickerPresented = false
                guard !state.isPreparingPickedMedia else { return .none }
                // 같은 원본을 다시 고르면 작업 파일과 선택 식별자를 그대로 재사용한다.
                var seen = Set<String>()
                let results = selection.filter {
                    seen.insert($0.id).inserted && state.media[$0.id]?.isReadyForTimeline != true
                }
                guard !results.isEmpty else { return .none }
                let importID = uuid()
                state.preparingPickedMediaProgress = .init(id: importID, total: results.count)
                return .run { send in
                    await withTaskGroup(of: (Int, PickedMedia).self) { group in
                        for (index, result) in results.enumerated() {
                            if index >= Self.concurrentImports, let (index, item) = await group.next() {
                                await send(.pickedMediaLoaded(importID: importID, index: index, media: item))
                            }
                            guard !Task.isCancelled else { return }
                            group.addTask {
                                let (updates, progress) = AsyncStream<Double>.makeStream(bufferingPolicy: .bufferingNewest(1))
                                async let reportProgress: Void = {
                                    for await fraction in updates {
                                        await send(.pickedMediaTransferProgress(importID: importID, index: index, fraction: fraction))
                                    }
                                }()
                                let picked = await result.load(progress: { progress.yield($0) }) ?? PickedMedia(
                                    id: result.id, kind: .unknown,
                                    thumbnailData: nil, videoURL: nil, capturedAt: nil,
                                    duration: nil, displaySize: nil
                                )
                                progress.finish()
                                await reportProgress
                                return (index, picked)
                            }
                        }
                        for await (index, picked) in group {
                            await send(.pickedMediaLoaded(importID: importID, index: index, media: picked))
                        }
                    }
                    // 마지막 타일이 채워진 뒤 선택 화면으로 돌아간다.
                    if results.count > 1 {
                        try await Task.sleep(for: .milliseconds(240))
                    }
                    await send(.pickedMediaImportFinished(importID: importID))
                }
                .cancellable(id: CancelID.importing(importID))

            case let .pickedMediaTransferProgress(importID, index, fraction):
                guard var progress = state.preparingPickedMediaProgress, progress.id == importID,
                      progress.completed[index] == nil, fraction.isFinite else { return .none }
                progress.transfers[index] = max(progress.transfers[index] ?? 0, min(fraction, 0.99))
                state.preparingPickedMediaProgress = progress
                return .none

            case let .pickedMediaLoaded(importID, index, item):
                guard var progress = state.preparingPickedMediaProgress, progress.id == importID else { return .none }
                progress.transfers[index] = nil
                progress.completed[index] = item
                state.preparingPickedMediaProgress = progress
                return .none

            case let .pickedMediaImportFinished(importID):
                guard let progress = state.preparingPickedMediaProgress,
                      progress.id == importID, progress.done == progress.total else { return .none }
                storePickedMedia(progress.orderedMedia, in: &state)
                state.preparingPickedMediaProgress = nil
                return .none

            case .cancelPreparingPickedMedia:
                guard let progress = state.preparingPickedMediaProgress,
                      progress.done < progress.total else { return .none }
                // 재시도 도중 취소하면 기존의 실패 자리와 선택을 그대로 둔다.
                if !state.hasUnavailableMedia {
                    storePickedMedia(progress.orderedMedia, in: &state, onlyReady: true)
                }
                state.preparingPickedMediaProgress = nil
                return .cancel(id: CancelID.importing(progress.id))

            case let .photoAssetTapped(asset):
                guard !state.isPreparingPickedMedia, state.selectedAssetIDs.contains(asset.id) else { return .none }
                state.removeSource(asset.id)
                return .none

            case let .previewRequested(asset):
                state.previewAsset = asset
                return .none

            case .previewDismissed:
                state.previewAsset = nil
                return .none

            case let .startSyncingMedia(ids):
                let retained = Set(ids)
                state.media = state.media.filter { retained.contains($0.key) }

                let toLoad: [(id: String, kind: PhotoLibraryAssetKind)] = ids.compactMap { id in
                    guard state.media[id] == nil else { return nil }
                    let kind = state.photoAssets.first(where: { $0.id == id })?.kind ?? .unknown
                    state.media[id] = MediaLoadState(kind: kind, thumbnail: state.assetThumbnails[id], isLoading: true)
                    return (id, kind)
                }

                guard !toLoad.isEmpty else { return .none }

                return .run { send in
                    await withTaskGroup(of: Void.self) { group in
                        for entry in toLoad {
                            group.addTask {
                                async let thumbnailTask: Data? = photoLibraryClient.loadThumbnail(entry.id)
                                async let videoURLTask: URL? = photoLibraryClient.loadVideoURL(entry.id, entry.kind)
                                async let capturedAtTask: Date? = photoLibraryClient.loadCapturedAt(entry.id)
                                let url = await videoURLTask
                                let timing: (sourceStart: TimeInterval, duration: TimeInterval)? = if let url {
                                    await photoLibraryClient.videoTiming(for: url)
                                } else { nil }
                                let size: CGSize? = if let url { await photoLibraryClient.loadDisplaySize(url) } else { nil }
                                let (thumbnail, capturedAt) = await (thumbnailTask, capturedAtTask)
                                let payload = MediaLoaded(
                                    thumbnail: thumbnail,
                                    videoURL: url,
                                    duration: timing?.duration,
                                    capturedAt: capturedAt,
                                    displaySize: size,
                                    sourceStart: timing?.sourceStart ?? 0
                                )
                                await send(.mediaLoaded(id: entry.id, payload))
                            }
                        }
                    }
                }

            case let .mediaLoaded(id, payload):
                guard var ms = state.media[id], ms.isLoading else { return .none }
                ms.thumbnail = payload.thumbnail ?? state.assetThumbnails[id]
                if let t = payload.thumbnail {
                    state.assetThumbnails[id] = t
                }
                ms.thumbnailFailed = (ms.thumbnail == nil)
                ms.videoURL = payload.videoURL
                ms.videoFailed = (payload.videoURL == nil)
                ms.duration = payload.duration
                ms.sourceStart = payload.sourceStart
                ms.capturedAt = payload.capturedAt
                ms.displaySize = payload.displaySize
                ms.isLoading = false
                state.media[id] = ms
                return .none

            case let .devAssetsLoaded(assets):
                state.devAssets = assets
                return .none

            case let .devAssetTapped(id):
                state.devErrorMessage = nil
                if let idx = state.selectedDevAssetIDs.firstIndex(of: id) {
                    state.selectedDevAssetIDs.remove(at: idx)
                } else {
                    state.selectedDevAssetIDs.append(id)
                }
                return .none

            case .primaryActionTapped:
                guard !state.isResolving else { return .none }
                switch state.source {
                case .photoLibrary:
                    return confirmPhotoLibrary(state: &state)
                case .devFixtures(let mediaSource):
                    return confirmDevFixtures(state: &state, source: mediaSource)
                }

            case let .devResolveCompleted(.success(clips)):
                state.isResolving = false
                guard !clips.isEmpty else { return .none }
                let ordered = clips.sorted { $0.capturedAt < $1.capturedAt }
                let trimmed = state.titleInput.trimmingCharacters(in: .whitespacesAndNewlines)
                analyticsTracker.log(.clipsConfirmed(count: ordered.count))
                return .send(.delegate(.selectionConfirmed(clips: ordered, title: trimmed)))

            case let .devResolveCompleted(.failure(error)):
                state.isResolving = false
                state.devErrorMessage = error.message
                return .none

            case .delegate:
                return .none
            }
        }
    }

    private func storePickedMedia(_ media: [PickedMedia], in state: inout State, onlyReady: Bool = false) {
        // 동일 식별자를 다시 고른 실패 자리는 먼저 예약한다. 식별자가 달라지는
        // 공급자의 결과만 나머지 실패 자리에 선택 순서대로 일대일 대응시킨다.
        let pickedIDs = Set(media.map(\.id))
        let slots = Dictionary(uniqueKeysWithValues: state.selectedAssetIDs.enumerated().map { ($0.element, $0.offset) })
        var assets = Dictionary(uniqueKeysWithValues: state.photoAssets.map { ($0.id, $0) })
        var retrySlots = state.selectedAssetIDs.indices.filter { index in
            let id = state.selectedAssetIDs[index]
            return !pickedIDs.contains(id) && state.media[id]?.didFailTimelinePreparation == true
        }.makeIterator()
        for item in media {
            guard state.media[item.id]?.isReadyForTimeline != true else { continue }
            let loaded = MediaLoadState(item)
            guard !onlyReady || loaded.isReadyForTimeline else { continue }
            if let slot = slots[item.id] ?? retrySlots.next() {
                // 다시 불러오지 못하면 실패 표시를 유지한다. 실패가 누적되지도 사라지지도 않는다.
                guard loaded.isReadyForTimeline else { continue }
                let previous = state.selectedAssetIDs[slot]
                assets[previous] = nil
                state.media[previous] = nil
                state.assetThumbnails[previous] = nil
                state.selectedAssetIDs[slot] = item.id
            } else {
                state.selectedAssetIDs.append(item.id)
            }
            assets[item.id] = PhotoLibraryAsset(
                id: item.id, kind: item.kind, capturedAt: item.capturedAt,
                pixelSize: item.displaySize ?? .zero
            )
            state.assetThumbnails[item.id] = item.thumbnailData
            state.media[item.id] = loaded
        }
        state.photoAssets = state.selectedAssetIDs.compactMap { assets[$0] }
    }

    // MARK: - Confirm helpers

    private func confirmPhotoLibrary(state: inout State) -> Effect<Action> {
        let ordered = state.timelineClips()
        guard !ordered.isEmpty else { return .none }
        let trimmed = state.titleInput.trimmingCharacters(in: .whitespacesAndNewlines)
        analyticsTracker.log(.clipsConfirmed(count: ordered.count))
        return .send(.delegate(.selectionConfirmed(clips: ordered, title: trimmed)))
    }

    private func confirmDevFixtures(state: inout State, source: any DevMediaSourcing) -> Effect<Action> {
        state.isResolving = true
        state.devErrorMessage = nil
        let ids = state.selectedDevAssetIDs
        return .run { send in
            do {
                let clips = try await source.resolve(assetIDs: ids)
                await send(.devResolveCompleted(.success(clips)))
            } catch {
                await send(.devResolveCompleted(.failure(MediaPickerError(error.localizedDescription))))
            }
        }
    }
}

// MARK: - Supporting types (View 와 공유)

public enum MediaPickerSource: Sendable {
    case photoLibrary
    case devFixtures(any DevMediaSourcing)
}

/// 한 번의 사진 가져오기에서 준비된 결과와 진행률을 원래 선택 위치로 기록한다.
public struct PreparingPickedMediaProgress: Equatable, Sendable {
    let id: UUID
    public let total: Int
    var completed: [Int: PickedMedia] = [:]
    var transfers: [Int: Double] = [:]

    public var done: Int { completed.count }
    public var fractionCompleted: Double {
        (Double(done) + transfers.values.reduce(0, +)) / Double(total)
    }

    func thumbnail(at index: Int) -> Data? {
        completed[index]?.thumbnailData
    }

    var orderedMedia: [PickedMedia] {
        completed.sorted { $0.key < $1.key }.map(\.value)
    }
}

private extension PhotoLibraryAssetKind {
    var clipKind: ClipKind? {
        switch self {
        case .image: .photo
        case .livePhoto: .live
        case .video: .video
        case .unknown: nil
        }
    }
}

public struct MediaLoadState: Equatable {
    public let selectionID: UUID
    public var kind: PhotoLibraryAssetKind = .unknown
    public var thumbnail: Data? = nil
    public var videoURL: URL? = nil
    public var lease: ClipSourceLease?
    public var duration: TimeInterval? = nil
    public var sourceStart: TimeInterval = 0
    public var capturedAt: Date? = nil
    public var displaySize: CGSize? = nil
    public var isLoading: Bool = false
    public var thumbnailFailed: Bool = false
    public var videoFailed: Bool = false

    public init(
        kind: PhotoLibraryAssetKind = .unknown,
        thumbnail: Data? = nil,
        isLoading: Bool = false,
        selectionID: UUID = UUID()
    ) {
        self.selectionID = selectionID
        self.kind = kind
        self.thumbnail = thumbnail
        self.isLoading = isLoading
    }

    init(_ item: PickedMedia) {
        self.init(kind: item.kind, thumbnail: item.thumbnailData)
        thumbnailFailed = item.thumbnailData == nil
        videoURL = item.videoURL
        videoFailed = item.videoURL == nil
        lease = item.lease
        duration = item.duration
        sourceStart = item.sourceStart
        capturedAt = item.capturedAt
        displaySize = item.displaySize
    }

    public var isFullyLoaded: Bool {
        !isLoading && (thumbnail != nil || thumbnailFailed) && (videoURL != nil || videoFailed)
    }

    public var isReadyForTimeline: Bool {
        // 길이를 알 수 없으면 임시 3초 구간을 실제 영상의 전체 길이로 잘못 저장할 수 있다.
        guard let duration, duration.isFinite, duration > 0,
              sourceStart.isFinite, sourceStart >= 0, (sourceStart + duration).isFinite else { return false }
        return !isLoading && kind.clipKind != nil && thumbnail != nil && videoURL != nil
    }

    public var didFailTimelinePreparation: Bool {
        !isLoading && !isReadyForTimeline
    }
}

extension MediaPickerFeature.State {
    /// 타임라인에 남은 원본만 첫 등장 순으로 되돌린다. 트림과 복제 순서는 별도로 유지한다.
    public mutating func resumeEditing(_ clips: [Clip]) {
        guard case .photoLibrary = source else { return }
        var sourceIDs: [UUID: String] = [:]
        for id in selectedAssetIDs {
            if let item = media[id], item.isReadyForTimeline { sourceIDs[item.selectionID] = id }
        }
        var orderedIDs = [String]()
        var used = Set<String>()
        retainedClips = clips.filter { clip in
            guard let selectionID = clip.selectionID, let id = sourceIDs[selectionID] else { return false }
            if used.insert(id).inserted { orderedIDs.append(id) }
            return true
        }
        selectedAssetIDs = orderedIDs
        photoAssets = selectedAssets
        media = media.filter { used.contains($0.key) }
        assetThumbnails = assetThumbnails.filter { used.contains($0.key) }
        previewAsset = nil
    }

    fileprivate mutating func removeSource(_ id: String) {
        if let selectionID = media[id]?.selectionID {
            retainedClips.removeAll { $0.selectionID == selectionID }
        }
        selectedAssetIDs.removeAll { $0 == id }
        photoAssets.removeAll { $0.id == id }
        media[id] = nil
        assetThumbnails[id] = nil
        if previewAsset?.id == id { previewAsset = nil }
    }

    public func retainedSceneCount(for assetID: String) -> Int {
        guard let selectionID = media[assetID]?.selectionID else { return 0 }
        return retainedClips.lazy.filter { $0.selectionID == selectionID }.count
    }

    public var isResuming: Bool { !retainedClips.isEmpty }

    public var sceneCount: Int {
        selectedCount + retainedClips.count - Set(retainedClips.compactMap(\.selectionID)).count
    }

    var selectedCount: Int {
        switch source {
        case .photoLibrary: return selectedAssetIDs.count
        case .devFixtures: return selectedDevAssetIDs.count
        }
    }

    var selectedAssets: [PhotoLibraryAsset] {
        let byID = Dictionary(uniqueKeysWithValues: photoAssets.map { ($0.id, $0) })
        return selectedAssetIDs.compactMap { byID[$0] }
    }

    var photoCount: Int { selectedAssetIDs.filter { media[$0]?.kind == .image }.count }
    var hasUndatedMedia: Bool { selectedAssetIDs.contains { media[$0]?.capturedAt == nil } }
    var liveCount: Int { selectedAssetIDs.filter { media[$0]?.kind == .livePhoto }.count }
    var videoCount: Int { selectedAssetIDs.filter { media[$0]?.kind == .video }.count }

    func timelineClips() -> [Clip] {
        guard canProceed else { return [] }
        let presetPool: [ThumbnailPreset] = [
            .jejuSea, .jejuOrange, .hallasan, .seoulSun,
            .field, .forest, .sunset, .cafe,
        ]
        let retainedIDs = Set(retainedClips.compactMap(\.selectionID))
        var clips = [Clip]()
        for (index, id) in selectedAssetIDs.enumerated() {
            guard let item = media[id], let kind = item.kind.clipKind else { return [] }
            guard !retainedIDs.contains(item.selectionID) else { continue }
            clips.append(Clip(
                kind: kind,
                capturedAt: item.capturedAt ?? .distantPast,
                duration: item.duration,
                preset: presetPool[index % presetPool.count],
                thumbnailData: item.thumbnail,
                videoURL: item.videoURL,
                displaySize: item.displaySize,
                hasCaptureDate: item.capturedAt != nil,
                lease: item.lease,
                selectionID: item.selectionID,
                sourceStart: item.sourceStart
            ))
        }
        // Swift의 안정 정렬로 시각이 같거나 없는 장면끼리는 선택 순서를 보존한다.
        return retainedClips + clips.sorted {
            if $0.hasCaptureDate != $1.hasCaptureDate { return $0.hasCaptureDate }
            return $0.hasCaptureDate && $0.capturedAt < $1.capturedAt
        }
    }

    var hasUnavailableMedia: Bool {
        selectedAssetIDs.contains { media[$0]?.didFailTimelinePreparation == true }
    }

    var canProceed: Bool {
        switch source {
        case .photoLibrary:
            return !isPreparingPickedMedia && !selectedAssetIDs.isEmpty
                && selectedAssetIDs.allSatisfy { media[$0]?.isReadyForTimeline == true }
        case .devFixtures:
            return !selectedDevAssetIDs.isEmpty
        }
    }
}

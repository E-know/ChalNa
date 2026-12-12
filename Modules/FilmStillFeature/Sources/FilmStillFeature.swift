import ComposableArchitecture
import Foundation
import Models

@Reducer
public struct FilmStillFeature {
    public init() {}

    public enum SaveStatus: Equatable, Sendable {
        case idle, saving, saved, denied, failed
    }

    @ObservableState
    public struct State: Equatable {
        public let url: URL
        public var duration: Double = 0
        public var seconds: Double = 0
        public var isStrip = false
        public var strip: FilmStripSelection?
        public var selectedIndex = 0
        public var activeSeconds: Double {
            guard isStrip, let strip, strip.frames.indices.contains(selectedIndex) else { return seconds }
            return strip.frames[selectedIndex].seconds
        }
        public var format: FilmStillFormat = .story
        public var grade = FilmGrade()
        public var isGrading = false
        public var swatches: [Data] = []
        public var thumbnails: [Data] = []
        public var jpeg: Data?
        public var isRendering = false
        public var loadFailed = false
        public var saveStatus: SaveStatus = .idle

        var canEdit: Bool { duration > 0 && saveStatus != .saving }

        // 같은 시각을 여러 번 선택하거나 저장을 재시도해도 이전 응답과 구분한다.
        var requestID = 0
        var swatchID = 0
        var source: FilmStillSource?

        public init(url: URL) { self.url = url }
    }

    public enum Action {
        case task
        case formatSelected(FilmStillFormat)
        case stripModeChanged(Bool)
        case gradingChanged(Bool)
        case printSelected(FilmPrint)
        case intensityChanged(Int)
        case selectFrame(Int)
        case positionChanged(index: Int, position: Double)
        case paperChanged(FilmStripPaper)
        case seek(Double)
        case saveTapped
        case retryTapped
        case cancelTapped
        case durationLoaded(Int, Double?)
        case thumbnailsLoaded([Data])
        case swatchesLoaded(Int, [Data])
        case frameRendered(Int, Data?)
        case saveFinished(Int, FilmPhotoSaveResult)
    }

    @Dependency(\.stillSource) private var makeSource
    @Dependency(\.stillWriter) private var writer
    @Dependency(\.continuousClock) private var clock
    private enum CancelID: Hashable { case load, frame(Int), swatches(Int) }

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .task:
                guard state.duration == 0, !state.isRendering, !state.loadFailed else { return .none }
                return load(&state)

            case let .durationLoaded(id, duration):
                guard state.requestID == id, state.isRendering else { return .none }
                guard let duration, duration.isFinite, duration > 0 else {
                    state.loadFailed = true
                    state.isRendering = false
                    return .none
                }
                state.duration = duration
                state.seconds = min(state.seconds, duration)
                return render(&state)

            case let .thumbnailsLoaded(images):
                // 썸네일은 전체 영상의 탐색 보조 자료라 선택한 사진과 독립적이다.
                guard state.duration > 0 else { return .none }
                state.thumbnails = images
                return .none

            case let .formatSelected(format):
                guard state.canEdit, state.format != format else { return .none }
                state.format = format
                return render(&state)

            case let .stripModeChanged(enabled):
                guard state.canEdit, state.isStrip != enabled else { return .none }
                if enabled && state.strip == nil {
                    state.strip = FilmStripSelection(duration: state.duration)
                }
                state.isStrip = enabled
                let frame = render(&state)
                return state.isGrading ? .merge(frame, refreshSwatches(&state)) : frame

            case let .gradingChanged(enabled):
                guard state.canEdit, state.isGrading != enabled else { return .none }
                state.isGrading = enabled
                return refreshSwatches(&state)

            case let .swatchesLoaded(id, images):
                guard state.isGrading, state.swatchID == id, images.count == FilmPrint.allCases.count,
                      images.allSatisfy({ !$0.isEmpty }) else { return .none }
                state.swatches = images
                return .none

            case let .printSelected(style):
                guard state.canEdit, state.isGrading, state.grade.style != style else { return .none }
                state.grade.style = style
                return render(&state)

            case let .intensityChanged(value):
                guard state.canEdit, state.isGrading, state.grade.style != .original else { return .none }
                let intensity = min(100, max(0, value))
                guard state.grade.intensity != intensity else { return .none }
                state.grade.intensity = intensity
                return render(&state, delay: .milliseconds(32))

            case let .selectFrame(index):
                guard state.canEdit, !state.isGrading, state.isStrip,
                      state.strip?.frames.indices.contains(index) == true else { return .none }
                // 선택 표시는 편집 화면에만 있으므로 JPEG를 바꾸지 않는다.
                state.selectedIndex = index
                return .none

            case let .positionChanged(index, position):
                guard state.canEdit, !state.isGrading, state.isStrip, position.isFinite,
                      var strip = state.strip, strip.frames.indices.contains(index) else { return .none }
                state.selectedIndex = index
                let clamped = min(max(position, 0), 1)
                guard strip.frames[index].position != clamped else { return .none }
                strip.frames[index].position = clamped
                state.strip = strip
                return render(&state, delay: .milliseconds(16))

            case let .paperChanged(paper):
                guard state.canEdit, state.isStrip, var strip = state.strip, strip.paper != paper else { return .none }
                strip.paper = paper
                state.strip = strip
                return render(&state)

            case let .seek(seconds):
                guard state.canEdit, !state.isGrading, seconds.isFinite else { return .none }
                let position = min(max(seconds, 0), state.duration)
                guard position != state.activeSeconds else { return .none }
                if state.isStrip {
                    guard var strip = state.strip, strip.frames.indices.contains(state.selectedIndex) else { return .none }
                    strip.frames[state.selectedIndex].seconds = position
                    state.strip = strip
                } else {
                    state.seconds = position
                }
                return render(&state, delay: .milliseconds(80))

            case let .frameRendered(id, data):
                guard state.requestID == id, state.isRendering else { return .none }
                state.isRendering = false
                guard let data, !data.isEmpty else {
                    state.loadFailed = true
                    return .none
                }
                state.jpeg = data
                return .none

            case .retryTapped:
                guard !state.isRendering, state.saveStatus != .saving else { return .none }
                if state.loadFailed { return state.duration > 0 ? render(&state) : load(&state) }
                guard state.saveStatus == .failed || state.saveStatus == .denied else { return .none }
                return save(&state)

            case .saveTapped:
                return save(&state)

            case let .saveFinished(id, result):
                guard state.requestID == id, state.saveStatus == .saving else { return .none }
                switch result {
                case .ok: state.saveStatus = .saved
                case .denied: state.saveStatus = .denied
                case .failed: state.saveStatus = .failed
                }
                return .none

            case .cancelTapped:
                guard state.saveStatus != .saving else { return .none }
                let previousID = state.requestID
                let previousSwatchID = state.swatchID
                state = State(url: state.url)
                state.requestID = previousID &+ 1
                state.swatchID = previousSwatchID &+ 1
                return .merge(.cancel(id: CancelID.load), .cancel(id: CancelID.frame(previousID)),
                              .cancel(id: CancelID.swatches(previousSwatchID)))
            }
        }
    }

    /// 견본은 선택 시각만 사용한다. 색감, 강도, 비율을 바꿔도 다시 만들지 않는다.
    private func refreshSwatches(_ state: inout State) -> Effect<Action> {
        let cancel = Effect<Action>.cancel(id: CancelID.swatches(state.swatchID))
        state.swatchID &+= 1
        state.swatches = []
        guard state.isGrading, let source = state.source else { return cancel }
        let effect = Effect<Action>.run { [id = state.swatchID, seconds = state.activeSeconds] send in
            try Task.checkCancellation()
            // 견본을 만들지 못해도 현재 사진의 저장과 공유는 유지한다.
            guard let images = try? await source.swatches(seconds) else { return }
            await send(.swatchesLoaded(id, images))
        }
        .cancellable(id: CancelID.swatches(state.swatchID))
        return .merge(cancel, effect)
    }

    private func load(_ state: inout State) -> Effect<Action> {
        let source = makeSource(state.url)
        state.source = source
        state.isRendering = true
        state.loadFailed = false
        state.requestID &+= 1
        return .run { [id = state.requestID] send in
            let duration = try? await source.duration()
            await send(.durationLoaded(id, duration))
            guard !Task.isCancelled, let duration, duration.isFinite, duration > 0 else { return }
            if let images = try? await source.thumbnails(8) {
                await send(.thumbnailsLoaded(images))
            }
        }
        .cancellable(id: CancelID.load, cancelInFlight: true)
    }

    private func render(_ state: inout State, delay: Duration? = nil) -> Effect<Action> {
        guard let source = state.source else { return .none }
        // 연속 입력 시 효과의 시작 순서가 바뀌어도 이전 요청이 마지막 요청을 취소하지 않게 한다.
        let previousID = state.requestID
        state.requestID &+= 1
        state.isRendering = true
        state.loadFailed = false
        state.saveStatus = .idle
        // 새 장면을 고른 즉시 이전 JPEG의 공유·저장을 차단한다.
        state.jpeg = nil
        let strip = state.isStrip ? state.strip : nil
        let effect = Effect<Action>.run { [id = state.requestID, seconds = state.seconds,
                                           format = state.format, grade = state.grade] send in
            if let delay { try await clock.sleep(for: delay) }
            try Task.checkCancellation()
            let data: Data?
            if let strip {
                data = try? await source.stripJPEG(strip, format, grade)
            } else {
                data = try? await source.jpeg(seconds, format, grade)
            }
            await send(.frameRendered(id, data))
        }
        .cancellable(id: CancelID.frame(state.requestID))
        return .merge(.cancel(id: CancelID.frame(previousID)), effect)
    }

    private func save(_ state: inout State) -> Effect<Action> {
        guard let data = state.jpeg, !state.isRendering, !state.loadFailed,
              state.saveStatus != .saving, state.saveStatus != .saved else { return .none }
        state.saveStatus = .saving
        state.requestID &+= 1
        return .run { [id = state.requestID] send in
            await send(.saveFinished(id, writer(data)))
        }
    }
}

/// 한 편집 화면에서 하나의 렌더러를 재사용하고 화면을 닫을 때 함께 해제한다.
struct FilmStillSource: Equatable, Sendable {
    let url: URL
    let duration: @Sendable () async throws -> Double
    let jpeg: @Sendable (Double, FilmStillFormat, FilmGrade) async throws -> Data
    let stripJPEG: @Sendable (FilmStripSelection, FilmStillFormat, FilmGrade) async throws -> Data
    let swatches: @Sendable (Double) async throws -> [Data]
    let thumbnails: @Sendable (Int) async throws -> [Data]

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.url == rhs.url }
}

private enum FilmStillSourceKey: DependencyKey {
    static let liveValue: @Sendable (URL) -> FilmStillSource = { url in
        let renderer = FilmStillRenderer(url: url)
        return FilmStillSource(
            url: url,
            duration: { try await renderer.duration() },
            jpeg: { try await renderer.jpeg(at: $0, format: $1, grade: $2) },
            stripJPEG: { try await renderer.stripJPEG($0, format: $1, grade: $2) },
            swatches: { try await renderer.swatches(at: $0) },
            thumbnails: { try await renderer.thumbnails(count: $0) }
        )
    }
}

extension DependencyValues {
    var stillSource: @Sendable (URL) -> FilmStillSource {
        get { self[FilmStillSourceKey.self] }
        set { self[FilmStillSourceKey.self] = newValue }
    }
}

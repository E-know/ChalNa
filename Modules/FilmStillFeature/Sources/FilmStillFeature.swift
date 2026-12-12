import ComposableArchitecture
import Foundation
import Models

@Reducer
public struct FilmStillFeature {
    public init() {}

    public enum SaveStatus: Equatable, Sendable {
        case idle, saving, saved, denied, failed
    }

    enum Mode: Equatable, Sendable { case single, strip, series }
    enum Editor: Equatable, Sendable { case scene, grading, cover }

    @ObservableState
    public struct State: Equatable {
        public let url: URL
        public var duration: Double = 0
        public var seconds: Double = 0
        var mode: Mode = .single
        public var isStrip: Bool { mode == .strip }
        public var isSeries: Bool { mode == .series }
        public var strip: FilmStripSelection?
        public var selectedIndex = 0
        public var activeSeconds: Double {
            guard mode != .single, let strip, strip.frames.indices.contains(selectedIndex) else { return seconds }
            return strip.frames[selectedIndex].seconds
        }
        public var format: FilmStillFormat = .story
        public var grade = FilmGrade()
        public var cover: PrintCover
        var currentStyle: SavedPrintStyle {
            SavedPrintStyle(format: format, grade: grade, coverPaper: cover.paper,
                            stripPaper: strip?.paper ?? .light)
        }
        var savedStyle: SavedPrintStyle?
        var styleWriteFailed = false
        var editor: Editor = .scene
        public var isGrading: Bool { editor == .grading }
        public var isDesigningCover: Bool { editor == .cover }
        public var swatches: [Data] = []
        public var thumbnails: [Data] = []
        // 한 장과 세 장 모두 렌더링에 성공한 전체 결과만 게시한다.
        var renderedJPEGs: [Data] = []
        public var seriesJPEGs: [Data] { isSeries ? renderedJPEGs : [] }
        public var jpeg: Data? {
            let index = isSeries ? selectedIndex : 0
            return renderedJPEGs.indices.contains(index) ? renderedJPEGs[index] : nil
        }
        public var isRendering = false
        public var loadFailed = false
        public var saveStatus: SaveStatus = .idle

        var canEdit: Bool { duration > 0 && saveStatus != .saving }

        // 같은 시각을 여러 번 선택하거나 저장을 재시도해도 이전 응답과 구분한다.
        var requestID = 0
        var swatchID = 0
        var source: FilmStillSource?

        public init(url: URL, title: String = "") {
            self.url = url
            self.cover = PrintCover(paper: .none, title: PrintCover.normalizedTitle(title))
        }
    }

    public enum Action {
        case task
        case refreshStyle
        case bookmarkStyle
        case removeStyle
        case applyStyle
        case formatSelected(FilmStillFormat)
        case stripModeChanged(Bool)
        case seriesModeChanged(Bool)
        case gradingChanged(Bool)
        case coverEditorChanged(Bool)
        case coverPaperSelected(PrintPaper)
        case coverTitleChanged(String)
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
        case seriesRendered(Int, [Data]?)
        case saveFinished(Int, FilmPhotoSaveResult)
        case seriesSaveFinished(Int, FilmPhotoBatchResult)
    }

    @Dependency(\.stillSource) private var makeSource
    @Dependency(\.stillWriter) private var writer
    @Dependency(\.seriesWriter) private var seriesWriter
    @Dependency(\.savedPrintStyle) private var styles
    @Dependency(\.continuousClock) private var clock
    private enum CancelID: Hashable { case load, frame(Int), swatches(Int) }

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .task, .refreshStyle:
                guard state.saveStatus != .saving else { return .none }
                state.savedStyle = styles.read()
                state.styleWriteFailed = false
                guard case .task = action, state.duration == 0, !state.isRendering, !state.loadFailed else { return .none }
                return load(&state)

            case .bookmarkStyle:
                return writeStyle(state.currentStyle, state: &state)

            case .removeStyle:
                return writeStyle(nil, state: &state)

            case .applyStyle:
                guard state.canEdit, let style = state.savedStyle else { return .none }
                let previous = state.currentStyle
                guard style != previous else { return .none }
                state.format = style.format
                if previous.grade != style.grade { state.grade = style.grade }
                state.cover.paper = style.coverPaper
                if style.stripPaper != previous.stripPaper {
                    if state.strip == nil { state.strip = FilmStripSelection(duration: state.duration) }
                    state.strip?.paper = style.stripPaper
                }
                // 강도 0은 원본과 같고, 세 컷 인화지는 표지가 없을 때만 보인다.
                let oldGrade = previous.grade.intensity == 0 ? FilmGrade() : previous.grade
                let newGrade = style.grade.intensity == 0 ? FilmGrade() : style.grade
                let paperChanged = state.isStrip && style.coverPaper == .none && style.stripPaper != previous.stripPaper
                guard previous.format != style.format || previous.coverPaper != style.coverPaper ||
                      oldGrade != newGrade || paperChanged else { return .none }
                return render(&state)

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
                return changeMode(enabled ? .strip : .single, state: &state)

            case let .seriesModeChanged(enabled):
                guard enabled || state.isSeries else { return .none }
                return changeMode(enabled ? .series : .strip, state: &state)

            case let .gradingChanged(enabled):
                return changeEditor(enabled ? .grading : .scene, state: &state)

            case let .coverEditorChanged(enabled):
                return changeEditor(enabled ? .cover : .scene, state: &state)

            case let .coverPaperSelected(paper):
                guard state.canEdit, state.isDesigningCover, state.cover.paper != paper else { return .none }
                // 표지를 꺼도 입력한 문구와 세 컷의 기존 인화지는 유지한다.
                state.cover.paper = paper
                return render(&state)

            case let .coverTitleChanged(input):
                guard state.canEdit, state.isDesigningCover, state.cover.paper != .none else { return .none }
                let title = PrintCover.normalizedTitle(input)
                guard state.cover.title != title else { return .none }
                state.cover.title = title
                return render(&state, delay: .milliseconds(100))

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
                guard state.canEdit, state.isSeries || (state.isStrip && state.editor == .scene), index != state.selectedIndex,
                      state.strip?.frames.indices.contains(index) == true else { return .none }
                // 이미 만든 세 장에서 미리보기만 바꾼다. 저장 완료 상태도 유지한다.
                state.selectedIndex = index
                return state.isGrading ? refreshSwatches(&state) : .none

            case let .positionChanged(index, position):
                guard state.canEdit, state.editor == .scene, state.isStrip, position.isFinite,
                      var strip = state.strip, strip.frames.indices.contains(index) else { return .none }
                state.selectedIndex = index
                let clamped = min(max(position, 0), 1)
                guard strip.frames[index].position != clamped else { return .none }
                strip.frames[index].position = clamped
                state.strip = strip
                return render(&state, delay: .milliseconds(16))

            case let .paperChanged(paper):
                guard state.canEdit, state.isStrip, state.cover.paper == .none,
                      var strip = state.strip, strip.paper != paper else { return .none }
                strip.paper = paper
                state.strip = strip
                return render(&state)

            case let .seek(seconds):
                guard state.canEdit, state.editor == .scene, seconds.isFinite else { return .none }
                let position = min(max(seconds, 0), state.duration)
                guard position != state.activeSeconds else { return .none }
                if state.mode != .single {
                    guard var strip = state.strip, strip.frames.indices.contains(state.selectedIndex) else { return .none }
                    strip.frames[state.selectedIndex].seconds = position
                    state.strip = strip
                } else {
                    state.seconds = position
                }
                return render(&state, delay: .milliseconds(80))

            case let .frameRendered(id, data):
                guard !state.isSeries, state.requestID == id, state.isRendering else { return .none }
                state.isRendering = false
                guard let data, !data.isEmpty else {
                    state.loadFailed = true
                    return .none
                }
                state.renderedJPEGs = [data]
                return .none

            case let .seriesRendered(id, images):
                guard state.isSeries, state.requestID == id, state.isRendering else { return .none }
                state.isRendering = false
                guard let images, images.count == 3, images.allSatisfy({ !$0.isEmpty }) else {
                    state.loadFailed = true
                    return .none
                }
                state.renderedJPEGs = images
                return .none

            case .retryTapped:
                guard !state.isRendering, state.saveStatus != .saving else { return .none }
                if state.loadFailed { return state.duration > 0 ? render(&state) : load(&state) }
                guard state.saveStatus == .failed || state.saveStatus == .denied else { return .none }
                return save(&state)

            case .saveTapped:
                return save(&state)

            case let .saveFinished(id, result):
                guard !state.isSeries, state.requestID == id, state.saveStatus == .saving else { return .none }
                switch result {
                case .ok: state.saveStatus = .saved
                case .denied: state.saveStatus = .denied
                case .failed: state.saveStatus = .failed
                }
                return .none

            case let .seriesSaveFinished(id, result):
                guard state.isSeries, state.requestID == id, state.saveStatus == .saving else { return .none }
                switch result {
                case .saved: state.saveStatus = .saved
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

    private func writeStyle(_ style: SavedPrintStyle?, state: inout State) -> Effect<Action> {
        guard state.canEdit else { return .none }
        state.styleWriteFailed = false
        guard style != state.savedStyle else { return .none }
        guard styles.write(style) else {
            state.styleWriteFailed = true
            return .none
        }
        state.savedStyle = style
        return .none
    }

    private func changeEditor(_ editor: Editor, state: inout State) -> Effect<Action> {
        guard state.canEdit, state.editor != editor else { return .none }
        let wasGrading = state.isGrading
        state.editor = editor
        return wasGrading || state.isGrading ? refreshSwatches(&state) : .none
    }

    private func changeMode(_ mode: Mode, state: inout State) -> Effect<Action> {
        guard state.canEdit, state.mode != mode else { return .none }
        if mode != .single && state.strip == nil {
            state.strip = FilmStripSelection(duration: state.duration)
        }
        state.mode = mode
        let frame = render(&state)
        return state.isGrading ? .merge(frame, refreshSwatches(&state)) : frame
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
        state.renderedJPEGs = []
        let effect = Effect<Action>.run { [id = state.requestID, seconds = state.seconds, mode = state.mode, strip = state.strip,
                                           format = state.format, grade = state.grade, cover = state.cover] send in
            if let delay { try await clock.sleep(for: delay) }
            try Task.checkCancellation()
            switch mode {
            case .single:
                let data = try? await source.jpeg(seconds, format, grade, cover)
                await send(.frameRendered(id, data))
            case .strip:
                guard let strip else { await send(.frameRendered(id, nil)); return }
                let data = try? await source.stripJPEG(strip, format, grade, cover)
                await send(.frameRendered(id, data))
            case .series:
                guard let strip else { await send(.seriesRendered(id, nil)); return }
                let images = try? await source.seriesJPEGs(strip, format, grade, cover)
                await send(.seriesRendered(id, images))
            }
        }
        .cancellable(id: CancelID.frame(state.requestID))
        return .merge(.cancel(id: CancelID.frame(previousID)), effect)
    }

    private func save(_ state: inout State) -> Effect<Action> {
        guard let data = state.jpeg, !state.isRendering, !state.loadFailed,
              state.saveStatus != .saving, state.saveStatus != .saved else { return .none }
        guard !state.isSeries || state.seriesJPEGs.count == 3 else { return .none }
        state.saveStatus = .saving
        state.requestID &+= 1
        if state.isSeries {
            return .run { [id = state.requestID, images = state.seriesJPEGs] send in
                await send(.seriesSaveFinished(id, seriesWriter(images)))
            }
        }
        return .run { [id = state.requestID] send in
            await send(.saveFinished(id, writer(data)))
        }
    }
}

/// 한 편집 화면에서 하나의 렌더러를 재사용하고 화면을 닫을 때 함께 해제한다.
struct FilmStillSource: Equatable, Sendable {
    let url: URL
    let duration: @Sendable () async throws -> Double
    let jpeg: @Sendable (Double, FilmStillFormat, FilmGrade, PrintCover) async throws -> Data
    let stripJPEG: @Sendable (FilmStripSelection, FilmStillFormat, FilmGrade, PrintCover) async throws -> Data
    let seriesJPEGs: @Sendable (FilmStripSelection, FilmStillFormat, FilmGrade, PrintCover) async throws -> [Data]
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
            jpeg: { try await renderer.jpeg(at: $0, format: $1, grade: $2, cover: $3) },
            stripJPEG: { try await renderer.stripJPEG($0, format: $1, grade: $2, cover: $3) },
            seriesJPEGs: { try await renderer.seriesJPEGs($0, format: $1, grade: $2, cover: $3) },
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

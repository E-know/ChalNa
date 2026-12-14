import ComposableArchitecture
import Foundation
import Models
import PhotosUI
import SwiftUI

@Reducer
public struct FilmStillFeature {
    public init() {}

    public enum SaveStatus: Equatable, Sendable {
        case idle, saving, saved, denied, failed
    }

    enum Mode: Equatable, Sendable { case single, strip, series, panorama }
    enum Editor: Equatable, Sendable { case scene, framing, grading, cover }
    /// 움직이는 인화. 칩은 화면에만 있고 ‘내 사진 스타일’에 저장하지 않는다.
    struct Motion: Equatable, Sendable {
        var isOn = false
        /// 사진 번호별 Live Photo 쌍 영상. nil 이면 아직 불러오지 않았다.
        var clips: [URL?]?
        var isLoading = false
        /// 모든 Live Photo를 불러오지 못해 칩을 다시 끈 상태.
        var loadFailed = false
        var output: MotionPrintOutput?
        var isRendering = false
        var progress: Double = 0
        var failed = false
        var id = 0
    }

    fileprivate enum Input: Equatable, Sendable {
        case movie(URL)
        case photos(PrintPhotoSet)
        case closed
    }

    @ObservableState
    public struct State: Equatable {
        fileprivate let input: Input
        public var url: URL? {
            guard case let .movie(url) = input else { return nil }
            return url
        }
        var photos: PrintPhotoSet? {
            guard case let .photos(photos) = input else { return nil }
            return photos
        }
        public var photoCount: Int { photos?.images.count ?? 0 }
        public var frameCount: Int { photos?.images.count ?? 3 }
        public var isReady: Bool { photos != nil || duration > 0 }
        public var duration: Double = 0
        public var seconds: Double = 0
        var mode: Mode = .single
        public var isStrip: Bool { mode == .strip }
        public var isSeries: Bool { mode == .series }
        public var isPanorama: Bool { mode == .panorama }
        public var panoramaCount = 2
        public var panoramaPosition: Double = 0.5
        public var panoramaPage: Int?
        public var outputCount: Int {
            switch mode {
            case .single, .strip: 1
            case .series: frameCount
            case .panorama: panoramaCount
            }
        }
        fileprivate var singleEditor: Editor = .grading
        public var strip: FilmStripSelection?
        public var selectedIndex = 0
        // 원본 선택 순서에 맞춰 한 컷과 낱장 인화에서만 공유한다. 합본의 칸 위치와는 독립적이다.
        fileprivate var framings: [PrintFraming] = []
        public var canFramePhoto: Bool {
            (mode == .single || mode == .series) && framings.indices.contains(selectedIndex)
        }
        public var isFraming: Bool { editor == .framing }
        public var activeFraming: PrintFraming {
            canFramePhoto ? framings[selectedIndex] : PrintFraming()
        }
        public var framingAxis: PrintFraming.Axis? {
            guard canFramePhoto, let photos else { return nil }
            return activeFraming.axis(aspect: photos.aspects[selectedIndex], format: format, paper: cover.paper)
        }
        public var activeSeconds: Double {
            guard photos == nil, mode != .single, let strip, strip.frames.indices.contains(selectedIndex) else { return seconds }
            return strip.frames[selectedIndex].seconds
        }
        // 렌더러가 쓰는 키만 사진 번호로 바꾼다. 사진에는 재생 시간과 탐색 위치가 없다.
        fileprivate var frameKey: Double { photos == nil ? activeSeconds : Double(selectedIndex) }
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
        // 모든 페이지의 렌더링에 성공한 결과만 게시한다.
        var renderedJPEGs: [Data] = []
        public var seriesJPEGs: [Data] { outputCount > 1 ? renderedJPEGs : [] }
        public var jpeg: Data? {
            let index = switch mode {
            case .single, .strip: 0
            case .series: selectedIndex
            case .panorama: panoramaPage ?? 0
            }
            return renderedJPEGs.indices.contains(index) ? renderedJPEGs[index] : nil
        }
        public var isRendering = false
        public var loadFailed = false
        public var saveStatus: SaveStatus = .idle
        var motion = Motion()

        /// 현재 결과에 들어가는 사진 번호. 필름 입력은 빈 배열이다.
        var outputPhotoIndices: [Int] {
            guard photos != nil else { return [] }
            switch mode {
            case .single: return [selectedIndex]
            case .strip, .series: return strip?.frames.compactMap { Int(exactly: $0.seconds) } ?? []
            case .panorama: return []
            }
        }

        func photoMoves(_ index: Int) -> Bool {
            guard let photos else { return true }
            if let clips = motion.clips { return clips.indices.contains(index) && clips[index] != nil }
            return photos.isLive(index)
        }

        /// 칩 표시. 필름은 항상, 사진은 현재 결과에 Live Photo가 있을 때만 움직일 수 있다.
        public var canMove: Bool {
            guard isReady, mode != .panorama else { return false }
            guard photos != nil else { return true }
            return outputPhotoIndices.contains(where: photoMoves)
        }

        /// 버튼 문구·상태 줄·저장 경로를 고르는 단일 기준.
        public var isMotionOutput: Bool { motion.isOn && canMove }

        /// 움직이는 결과에서 멈춘 채로 저장되는 사진 번호(1부터).
        public var stillPhotoNumbers: [Int] {
            guard isMotionOutput, !motion.isLoading else { return [] }
            return outputPhotoIndices.filter { !photoMoves($0) }.map { $0 + 1 }
        }

        /// 지금 미리보기에 보이는 장의 영상.
        var motionPage: MotionPrintOutput.Page? {
            guard isMotionOutput, let pages = motion.output?.pages else { return nil }
            let index = mode == .series ? selectedIndex : 0
            return pages.indices.contains(index) ? pages[index] : nil
        }

        /// 장면 띠에 표시할 움직임 구간(초). 합본·연작은 선택한 칸의 구간이다.
        public var motionWindow: ClosedRange<Double>? {
            guard isMotionOutput, url != nil, let windows = motion.output?.windows else { return nil }
            let index = mode == .single ? 0 : selectedIndex
            return windows.indices.contains(index) ? windows[index] : nil
        }

        var motionRequest: MotionRequest? {
            let layout: MotionLayout
            switch mode {
            case .single: layout = .single(key: frameKey, framing: activeFraming)
            case .strip:
                guard let strip else { return nil }
                layout = .strip(strip)
            case .series:
                guard let strip else { return nil }
                layout = .series(strip, framings: framings)
            case .panorama: return nil
            }
            return MotionRequest(layout: layout, format: format, grade: grade, cover: cover, clips: motion.clips ?? [])
        }

        var canEdit: Bool { isReady && saveStatus != .saving }

        // 같은 시각을 여러 번 선택하거나 저장을 재시도해도 이전 응답과 구분한다.
        var requestID = 0
        var swatchID = 0
        var source: FilmStillSource?

        public init(url: URL, title: String = "") {
            self.init(input: .movie(url), title: title)
        }

        init(photos: PrintPhotoSet) {
            self.init(input: .photos(photos))
            thumbnails = photos.thumbnails
            framings = Array(repeating: PrintFraming(), count: photos.images.count)
            let frames = photos.images.indices.map { FilmStripFrame(seconds: Double($0)) }
            strip = FilmStripSelection(frames: frames, paper: .light)
            if frames.count == 1 {
                editor = .grading
            } else {
                mode = .strip
            }
        }

        fileprivate init(input: Input, title: String = "") {
            self.input = input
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
        case panoramaChanged(Bool)
        case panoramaCountChanged(Int)
        case panoramaPositionChanged(Double)
        case panoramaPageSelected(Int?)
        case framingTapped
        case fillChanged(Bool)
        case framingPositionChanged(Double)
        case framingCentered
        case gradingChanged(Bool)
        case coverEditorChanged(Bool)
        case coverPaperSelected(PrintPaper)
        case coverTitleChanged(String)
        case printSelected(FilmPrint)
        case intensityChanged(Int)
        case photoSelected(Int)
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
        case motionToggled
        case motionLoaded([URL?])
        case motionProgress(Int, Double)
        case motionRendered(Int, MotionPrintOutput?)
    }

    @Dependency(\.stillSource) private var makeSource
    @Dependency(\.photoPrintSource) private var makePhotoSource
    @Dependency(\.stillWriter) private var writer
    @Dependency(\.seriesWriter) private var seriesWriter
    @Dependency(\.videoWriter) private var videoWriter
    @Dependency(\.videosWriter) private var videosWriter
    @Dependency(\.printMotionLoader) private var motionLoader
    @Dependency(\.savedPrintStyle) private var styles
    @Dependency(\.continuousClock) private var clock
    private enum CancelID: Hashable { case load, frame(Int), swatches(Int), motion, motionLoad }

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .task, .refreshStyle:
                guard state.saveStatus != .saving else { return .none }
                if !state.isPanorama {
                    state.savedStyle = styles.read()
                    state.styleWriteFailed = false
                }
                guard case .task = action, state.source == nil, !state.isRendering, !state.loadFailed else { return .none }
                return load(&state)

            case .bookmarkStyle:
                return writeStyle(state.currentStyle, state: &state)

            case .removeStyle:
                return writeStyle(nil, state: &state)

            case .applyStyle:
                guard state.canEdit, !state.isPanorama, let style = state.savedStyle else { return .none }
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
                guard state.url != nil, state.requestID == id, state.isRendering else { return .none }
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
                guard state.url != nil, state.duration > 0 else { return .none }
                state.thumbnails = images
                return .none

            case let .formatSelected(format):
                guard state.canEdit, !state.isPanorama, state.format != format else { return .none }
                state.format = format
                return render(&state)

            case let .stripModeChanged(enabled):
                return changeMode(enabled ? .strip : .single, state: &state)

            case let .seriesModeChanged(enabled):
                guard enabled || state.isSeries else { return .none }
                return changeMode(enabled ? .series : .strip, state: &state)

            case let .panoramaChanged(enabled):
                guard state.canEdit, state.photoCount == 1, state.isPanorama != enabled else { return .none }
                // 이어 보기에는 색감만 공유한다. 한 컷의 비율, 표지와 마지막 도구를 보존한다.
                if enabled { state.singleEditor = state.editor }
                state.mode = enabled ? .panorama : .single
                state.editor = enabled ? .scene : state.singleEditor
                state.panoramaPage = nil
                let frame = render(&state)
                return .merge(frame, refreshSwatches(&state))

            case let .panoramaCountChanged(count):
                guard state.canEdit, state.isPanorama, (2...3).contains(count),
                      state.panoramaCount != count else { return .none }
                state.panoramaCount = count
                state.panoramaPage = nil
                return render(&state)

            case let .panoramaPositionChanged(position):
                guard state.canEdit, state.isPanorama, state.editor == .scene, position.isFinite else { return .none }
                let clamped = min(max(position, 0), 1)
                guard clamped != state.panoramaPosition else { return .none }
                state.panoramaPosition = clamped
                return render(&state, delay: .milliseconds(16))

            case let .panoramaPageSelected(page):
                guard state.canEdit, state.isPanorama else { return .none }
                if let page, !(0..<state.panoramaCount).contains(page) { return .none }
                // 확대는 미리보기만 바꾼다. 저장과 공유에는 항상 모든 페이지를 쓴다.
                state.panoramaPage = page
                return .none

            case .framingTapped:
                guard state.canFramePhoto else { return .none }
                return changeEditor(.framing, state: &state)

            case let .fillChanged(fill):
                guard state.canEdit, state.canFramePhoto, state.isFraming, state.activeFraming.fill != fill else { return .none }
                state.framings[state.selectedIndex].fill = fill
                return render(&state)

            case let .framingPositionChanged(position):
                return movePhoto(to: position, state: &state)

            case .framingCentered:
                return movePhoto(to: 0.5, state: &state)

            case let .gradingChanged(enabled):
                return changeEditor(enabled ? .grading : .scene, state: &state)

            case let .coverEditorChanged(enabled):
                guard !state.isPanorama else { return .none }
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

            case let .photoSelected(index):
                guard state.canEdit, state.mode == .single, index != state.selectedIndex,
                      state.photos?.images.indices.contains(index) == true else { return .none }
                state.selectedIndex = index
                let frame = render(&state)
                return state.isGrading ? .merge(frame, refreshSwatches(&state)) : frame

            case let .selectFrame(index):
                guard state.canEdit, state.isSeries || (state.isStrip && state.editor == .scene), index != state.selectedIndex,
                      state.strip?.frames.indices.contains(index) == true else { return .none }
                // 이미 만든 사진에서 미리보기만 바꾼다. 저장 완료 상태도 유지한다.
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
                guard state.url != nil, state.canEdit, state.editor == .scene, seconds.isFinite else { return .none }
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
                guard state.outputCount == 1, state.requestID == id, state.isRendering else { return .none }
                state.isRendering = false
                guard let data, !data.isEmpty else {
                    state.loadFailed = true
                    return .none
                }
                state.renderedJPEGs = [data]
                return renderMotion(&state)

            case let .seriesRendered(id, images):
                guard state.outputCount > 1, state.requestID == id, state.isRendering else { return .none }
                state.isRendering = false
                guard let images, images.count == state.outputCount, images.allSatisfy({ !$0.isEmpty }) else {
                    state.loadFailed = true
                    return .none
                }
                state.renderedJPEGs = images
                return renderMotion(&state)

            case .retryTapped:
                guard !state.isRendering, state.saveStatus != .saving else { return .none }
                if state.loadFailed { return state.isReady ? render(&state) : load(&state) }
                if state.isMotionOutput, state.motion.failed { return renderMotion(&state) }
                guard state.saveStatus == .failed || state.saveStatus == .denied else { return .none }
                return save(&state)

            case .saveTapped:
                return save(&state)

            case let .saveFinished(id, result):
                guard state.outputCount == 1, state.requestID == id, state.saveStatus == .saving else { return .none }
                switch result {
                case .ok: state.saveStatus = .saved
                case .denied: state.saveStatus = .denied
                case .failed: state.saveStatus = .failed
                }
                return .none

            case let .seriesSaveFinished(id, result):
                guard state.outputCount > 1, state.requestID == id, state.saveStatus == .saving else { return .none }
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
                let previousMotionID = state.motion.id
                if let url = state.url { state = State(url: url) }
                else { state = State(input: .closed) }
                state.requestID = previousID &+ 1
                state.swatchID = previousSwatchID &+ 1
                state.motion.id = previousMotionID &+ 1
                return .merge(.cancel(id: CancelID.load), .cancel(id: CancelID.frame(previousID)),
                              .cancel(id: CancelID.swatches(previousSwatchID)),
                              .cancel(id: CancelID.motion), .cancel(id: CancelID.motionLoad))

            case .motionToggled:
                guard state.canEdit, state.canMove else { return .none }
                state.motion.isOn.toggle()
                state.motion.loadFailed = false
                // 저장 결과는 이전 종류(사진 또는 영상)의 것이다.
                state.saveStatus = .idle
                guard state.motion.isOn else { return stopMotion(&state) }
                if let photos = state.photos, state.motion.clips == nil {
                    return loadMotion(photos, state: &state)
                }
                return renderMotion(&state)

            case let .motionLoaded(clips):
                guard state.motion.isLoading, let photos = state.photos, clips.count == photos.images.count else { return .none }
                state.motion.isLoading = false
                let live = photos.images.indices.filter(photos.isLive)
                if live.allSatisfy({ clips[$0] == nil }) {
                    // 다음에 칩을 켜면 다시 불러온다.
                    state.motion.isOn = false
                    state.motion.loadFailed = true
                    return .none
                }
                state.motion.clips = clips
                return renderMotion(&state)

            case let .motionProgress(id, value):
                guard state.motion.id == id, state.motion.isRendering else { return .none }
                state.motion.progress = min(max(value, 0), 1)
                return .none

            case let .motionRendered(id, output):
                guard state.motion.id == id, state.motion.isRendering else { return .none }
                state.motion.isRendering = false
                guard let output, output.pages.count == state.outputCount else {
                    state.motion.failed = true
                    return .none
                }
                state.motion.output = output
                state.motion.progress = 1
                return .none
            }
        }
    }

    private func writeStyle(_ style: SavedPrintStyle?, state: inout State) -> Effect<Action> {
        guard state.canEdit, !state.isPanorama else { return .none }
        state.styleWriteFailed = false
        guard style != state.savedStyle else { return .none }
        guard styles.write(style) else {
            state.styleWriteFailed = true
            return .none
        }
        state.savedStyle = style
        return .none
    }

    private func movePhoto(to position: Double, state: inout State) -> Effect<Action> {
        guard state.canEdit, state.isFraming, position.isFinite, let axis = state.framingAxis else { return .none }
        var framing = state.activeFraming
        let clamped = min(max(position, 0), 1)
        // 비율이나 표지를 바꿔 자르는 방향이 달라져도 반대쪽 위치는 보존한다.
        switch axis {
        case .horizontal: framing.horizontal = clamped
        case .vertical: framing.vertical = clamped
        }
        guard framing != state.activeFraming else { return .none }
        state.framings[state.selectedIndex] = framing
        return render(&state, delay: .milliseconds(16))
    }

    private func changeEditor(_ requested: Editor, state: inout State) -> Effect<Action> {
        let editor: Editor = state.photoCount == 1 && !state.isPanorama && requested == .scene ? .grading : requested
        guard state.canEdit, state.editor != editor else { return .none }
        let wasGrading = state.isGrading
        state.editor = editor
        return wasGrading || state.isGrading ? refreshSwatches(&state) : .none
    }

    private func changeMode(_ mode: Mode, state: inout State) -> Effect<Action> {
        guard state.canEdit, state.mode != mode, state.frameCount > 1 else { return .none }
        if mode != .single && state.strip == nil {
            state.strip = FilmStripSelection(duration: state.duration)
        }
        state.mode = mode
        if state.isFraming && !state.canFramePhoto { state.editor = .scene }
        let frame = render(&state)
        return state.isGrading ? .merge(frame, refreshSwatches(&state)) : frame
    }

    /// 견본은 선택 시각만 사용한다. 색감, 강도, 비율을 바꿔도 다시 만들지 않는다.
    private func refreshSwatches(_ state: inout State) -> Effect<Action> {
        let cancel = Effect<Action>.cancel(id: CancelID.swatches(state.swatchID))
        state.swatchID &+= 1
        state.swatches = []
        guard state.isGrading, let source = state.source else { return cancel }
        let effect = Effect<Action>.run { [id = state.swatchID, key = state.frameKey] send in
            try Task.checkCancellation()
            // 견본을 만들지 못해도 현재 사진의 저장과 공유는 유지한다.
            guard let images = try? await source.swatches(key) else { return }
            await send(.swatchesLoaded(id, images))
        }
        .cancellable(id: CancelID.swatches(state.swatchID))
        return .merge(cancel, effect)
    }

    private func load(_ state: inout State) -> Effect<Action> {
        if let photos = state.photos {
            state.source = makePhotoSource(photos)
            let frame = render(&state)
            return state.isGrading ? .merge(frame, refreshSwatches(&state)) : frame
        }
        guard let url = state.url else { return .none }
        let source = makeSource(url)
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
        // 영상은 정지 렌더가 끝난 뒤 마지막 편집 기준으로 다시 만든다.
        let motion = stopMotion(&state)
        let effect = Effect<Action>.run { [id = state.requestID, key = state.frameKey, mode = state.mode, strip = state.strip,
                                           count = state.panoramaCount, position = state.panoramaPosition,
                                           framing = state.activeFraming, framings = state.framings,
                                           format = state.format, grade = state.grade, cover = state.cover] send in
            if let delay { try await clock.sleep(for: delay) }
            try Task.checkCancellation()
            switch mode {
            case .single:
                let data = try? await source.jpeg(key, format, grade, cover, framing)
                await send(.frameRendered(id, data))
            case .strip:
                guard let strip else { await send(.frameRendered(id, nil)); return }
                let data = try? await source.stripJPEG(strip, format, grade, cover)
                await send(.frameRendered(id, data))
            case .series:
                guard let strip else { await send(.seriesRendered(id, nil)); return }
                let images = try? await source.seriesJPEGs(strip, format, grade, cover, framings)
                await send(.seriesRendered(id, images))
            case .panorama:
                let images = try? await source.panoramaJPEGs(count, position, grade)
                await send(.seriesRendered(id, images))
            }
        }
        .cancellable(id: CancelID.frame(state.requestID))
        return .merge(.cancel(id: CancelID.frame(previousID)), motion, effect)
    }

    private func stopMotion(_ state: inout State) -> Effect<Action> {
        state.motion.id &+= 1
        state.motion.output = nil
        state.motion.isRendering = false
        state.motion.progress = 0
        state.motion.failed = false
        return .cancel(id: CancelID.motion)
    }

    /// 사진 입력에서 칩을 처음 켤 때 Live Photo의 쌍 영상을 불러온다. 편집과 무관하게 끝까지 불러온다.
    private func loadMotion(_ photos: PrintPhotoSet, state: inout State) -> Effect<Action> {
        guard !state.motion.isLoading, let source = state.source else { return .none }
        state.motion.isLoading = true
        let items = photos.images.indices.map(photos.livePhoto)
        return .run { [folder = source.motionFolder, loader = motionLoader] send in
            var clips: [URL?] = []
            for item in items {
                try Task.checkCancellation()
                if let item, let folder { clips.append(await loader(item, folder)) } else { clips.append(nil) }
            }
            try Task.checkCancellation()
            await send(.motionLoaded(clips))
        }
        .cancellable(id: CancelID.motionLoad, cancelInFlight: true)
    }

    /// 정지 미리보기가 준비된 뒤에만 같은 편집 값으로 영상을 만든다.
    private func renderMotion(_ state: inout State) -> Effect<Action> {
        guard state.isMotionOutput, let source = state.source, !state.isRendering, !state.loadFailed,
              state.renderedJPEGs.count == state.outputCount, !state.motion.isLoading,
              state.photos == nil || state.motion.clips != nil,
              let request = state.motionRequest else { return .none }
        state.motion.id &+= 1
        state.motion.isRendering = true
        state.motion.progress = 0
        state.motion.failed = false
        state.motion.output = nil
        return .run { [id = state.motion.id] send in
            let (updates, continuation) = AsyncStream.makeStream(of: Double.self, bufferingPolicy: .bufferingNewest(1))
            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    for await value in updates { await send(.motionProgress(id, value)) }
                }
                let output = try? await source.motion(request) { continuation.yield($0) }
                continuation.finish()
                await group.waitForAll()
                guard !Task.isCancelled else { return }
                await send(.motionRendered(id, output))
            }
        }
        .cancellable(id: CancelID.motion, cancelInFlight: true)
    }

    private func save(_ state: inout State) -> Effect<Action> {
        if state.isMotionOutput { return saveMotion(&state) }
        guard let data = state.jpeg, !state.isRendering, !state.loadFailed,
              state.saveStatus != .saving, state.saveStatus != .saved else { return .none }
        guard state.renderedJPEGs.count == state.outputCount else { return .none }
        state.saveStatus = .saving
        state.requestID &+= 1
        if state.outputCount > 1 {
            return .run { [id = state.requestID, images = state.seriesJPEGs] send in
                await send(.seriesSaveFinished(id, seriesWriter(images)))
            }
        }
        return .run { [id = state.requestID] send in
            await send(.saveFinished(id, writer(data)))
        }
    }

    private func saveMotion(_ state: inout State) -> Effect<Action> {
        guard let output = state.motion.output, output.pages.count == state.outputCount,
              !state.isRendering, !state.loadFailed, !state.motion.isRendering,
              state.saveStatus != .saving, state.saveStatus != .saved else { return .none }
        state.saveStatus = .saving
        state.requestID &+= 1
        let urls = output.pages.map(\.url)
        if urls.count > 1 {
            return .run { [id = state.requestID] send in
                await send(.seriesSaveFinished(id, videosWriter(urls)))
            }
        }
        return .run { [id = state.requestID] send in
            await send(.saveFinished(id, videoWriter(urls[0])))
        }
    }
}

/// 한 편집 화면에서 하나의 렌더러를 재사용하고 화면을 닫을 때 함께 해제한다.
struct FilmStillSource: Equatable, Sendable {
    let url: URL?
    var photoID: UUID? = nil
    let duration: @Sendable () async throws -> Double
    let jpeg: @Sendable (Double, FilmStillFormat, FilmGrade, PrintCover, PrintFraming) async throws -> Data
    let stripJPEG: @Sendable (FilmStripSelection, FilmStillFormat, FilmGrade, PrintCover) async throws -> Data
    let seriesJPEGs: @Sendable (FilmStripSelection, FilmStillFormat, FilmGrade, PrintCover, [PrintFraming]) async throws -> [Data]
    var panoramaJPEGs: @Sendable (Int, Double, FilmGrade) async throws -> [Data] = { _, _, _ in
        throw CocoaError(.featureUnsupported)
    }
    let swatches: @Sendable (Double) async throws -> [Data]
    let thumbnails: @Sendable (Int) async throws -> [Data]
    var motion: @Sendable (MotionRequest, @escaping @Sendable (Double) -> Void) async throws -> MotionPrintOutput = { _, _ in
        throw CocoaError(.featureUnsupported)
    }
    /// Live Photo 쌍 영상을 꺼낼 폴더. 편집기를 닫으면 렌더러와 함께 지운다.
    var motionFolder: URL? = nil

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.url == rhs.url && lhs.photoID == rhs.photoID
    }
}

private extension FilmStillSource {
    init(renderer: FilmStillRenderer, url: URL? = nil, photoID: UUID? = nil) {
        self.init(
            url: url, photoID: photoID,
            duration: { try await renderer.duration() },
            jpeg: { try await renderer.jpeg(at: $0, format: $1, grade: $2, cover: $3, framing: $4) },
            stripJPEG: { try await renderer.stripJPEG($0, format: $1, grade: $2, cover: $3) },
            seriesJPEGs: { try await renderer.seriesJPEGs($0, format: $1, grade: $2, cover: $3, framing: $4) },
            panoramaJPEGs: { try await renderer.panoramaJPEGs(count: $0, position: $1, grade: $2) },
            swatches: { try await renderer.swatches(at: $0) },
            thumbnails: { try await renderer.thumbnails(count: $0) },
            motion: { try await renderer.motionPrint($0, progress: $1) },
            motionFolder: renderer.motionDirectory.appendingPathComponent("live", isDirectory: true)
        )
    }
}

private enum FilmStillSourceKey: DependencyKey {
    static let liveValue: @Sendable (URL) -> FilmStillSource = { url in
        FilmStillSource(renderer: FilmStillRenderer(url: url), url: url)
    }
}

private enum PhotoPrintSourceKey: DependencyKey {
    static let liveValue: @Sendable (PrintPhotoSet) -> FilmStillSource = { photos in
        FilmStillSource(renderer: FilmStillRenderer(photos: photos), photoID: photos.id)
    }
}

extension DependencyValues {
    var stillSource: @Sendable (URL) -> FilmStillSource {
        get { self[FilmStillSourceKey.self] }
        set { self[FilmStillSourceKey.self] = newValue }
    }

    var photoPrintSource: @Sendable (PrintPhotoSet) -> FilmStillSource {
        get { self[PhotoPrintSourceKey.self] }
        set { self[PhotoPrintSourceKey.self] = newValue }
    }
}

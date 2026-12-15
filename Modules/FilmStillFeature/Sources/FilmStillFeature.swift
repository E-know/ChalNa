import ComposableArchitecture
import Foundation
import Models
import SwiftUI

@Reducer
public struct FilmStillFeature {
    public init() {}

    public enum SaveStatus: Equatable, Sendable {
        case idle, saving, saved, denied, failed
    }

    enum Mode: Equatable, Sendable { case single, strip, series, panorama }
    enum Editor: Equatable, Sendable { case scene, framing, layout, grading, cover }
    /// 편집기 안에서 다시 띄우는 선택기. 교체는 한 장, 추가는 남은 장수만큼 고른다.
    enum PhotoPicker: Equatable, Sendable {
        case replace(UUID)
        case add(limit: Int)

        var limit: Int {
            switch self {
            case .replace: 1
            case let .add(limit): limit
            }
        }
    }
    /// `위치 조정` 화면에 넘기는 사진 한 장. 화면은 이 값만으로 그리고 `적용`에서 `photoAdjusted`를 보낸다.
    struct PhotoAdjustment: Identifiable {
        /// 사진 ID. 화면을 연 뒤 다른 사진이 골라졌으면 `적용`을 받지 않는다.
        let id: UUID
        let image: CGImage
        let grade: FilmGrade
        /// 출력 픽셀의 칸 크기.
        let cell: CGSize
        let framing: PrintCellFraming

        var aspect: CGFloat { CGFloat(image.width) / CGFloat(image.height) }
        var cellAspect: CGFloat { cell.width / cell.height }
    }
    /// 교체·추가한 사진을 읽는 중. 그 자리에 진행 표시를 두고 사진 줄 편집과 저장을 잠근다.
    struct PhotoEdit: Equatable, Sendable {
        enum Kind: Equatable, Sendable {
            case replace(UUID)
            case add(count: Int)
        }

        let id: Int
        let kind: Kind
    }
    /// 움직이는 인화. 칩은 화면에만 있고 ‘내 사진 스타일’에 저장하지 않는다.
    struct Motion: Equatable, Sendable {
        var isOn = false
        /// 사진 ID별 Live Photo 쌍 영상. nil 이면 아직 불러오지 않았고, 값이 nil이면 받지 못한 사진이다.
        var clips: [UUID: URL?]?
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
        fileprivate var input: Input
        public var url: URL? {
            guard case let .movie(url) = input else { return nil }
            return url
        }
        var photos: PrintPhotoSet? {
            get {
                guard case let .photos(photos) = input else { return nil }
                return photos
            }
            set {
                guard case .photos = input, let newValue else { return }
                input = .photos(newValue)
            }
        }
        var photoIDs: [UUID] { photos?.photoIDs ?? [] }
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
        // 사진 ID별로 한 컷과 낱장 인화에서만 공유한다. 합본의 칸 구도와는 독립적이다.
        fileprivate var photoFramings: [UUID: PrintFraming] = [:]
        fileprivate var framings: [PrintFraming] {
            get { photoIDs.map { photoFramings[$0] ?? PrintFraming() } }
            set { for (id, framing) in zip(photoIDs, newValue) { photoFramings[id] = framing } }
        }
        /// 라이브 포토카드 합본의 배치. 장수가 2장 이상일 때만 쓴다.
        var layout = PrintLayout(shape: .stacked)
        /// 합본의 칸 구도(사진 ID별).
        var cellFramings: [UUID: PrintCellFraming] = [:]
        /// 사진 하나에만 준 색감(사진 ID별). 없으면 모든 사진의 색감을 따른다.
        var gradeOverrides: [UUID: FilmGrade] = [:]
        /// 색감 탭의 범위. nil이면 모든 사진이다.
        var gradeScope: UUID?
        var picker: PhotoPicker?
        var photoEdit: PhotoEdit?
        /// 교체·추가한 사진을 읽지 못했다. 사진 줄 아래에 알린다.
        var photoEditFailed = false
        var photoEditID = 0
        public var isLayoutEditing: Bool { editor == .layout }
        /// 사진 묶음을 바꿀 수 있는지. 저장 중이거나 사진을 읽는 중에는 잠근다.
        var canEditPhotos: Bool { canEdit && photos != nil && photoEdit == nil && !isPanorama }
        var selectedPhotoID: UUID? {
            photoIDs.indices.contains(selectedIndex) ? photoIDs[selectedIndex] : nil
        }
        var selectedCellFraming: PrintCellFraming {
            selectedPhotoID.flatMap { cellFramings[$0] } ?? PrintCellFraming()
        }
        /// 사진 번호의 실제 색감.
        func grade(at index: Int) -> FilmGrade {
            guard photoIDs.indices.contains(index) else { return grade }
            return gradeOverrides[photoIDs[index]] ?? grade
        }
        /// 색감 탭에서 고치는 색감. 범위가 사진 하나면 그 사진의 색감이다.
        public var activeGrade: FilmGrade {
            gradeScope.flatMap { gradeOverrides[$0] } ?? grade
        }
        public var gradeScopeIndex: Int? { gradeScope.flatMap { photos?.index(of: $0) } }
        /// 따로 정한 색감이 있는 사진 번호(1부터).
        public var overriddenPhotoNumbers: [Int] {
            photoIDs.enumerated().filter { gradeOverrides[$0.element] != nil }.map { $0.offset + 1 }
        }
        /// 렌더러에 넘기는 합본. 사진 입력은 현재 순서와 배치, 칸 구도, 사진별 색감을 담는다.
        var renderStrip: FilmStripSelection? {
            guard var strip else { return nil }
            guard photos != nil else { return strip }
            strip.frames = photoIDs.enumerated().map { index, id in
                FilmStripFrame(seconds: Double(index), cell: cellFramings[id] ?? PrintCellFraming(),
                               grade: gradeOverrides[id])
            }
            strip.layout = mode == .strip && layout.shape.count == photoIDs.count ? layout : nil
            return strip
        }
        /// 배치 탭의 후보. 첫 번째가 추천이다.
        var layoutCandidates: [PrintLayoutGeometry.Candidate] {
            guard let photos, photos.images.count > 1 else { return [] }
            return PrintLayoutGeometry.candidates(aspects: photos.aspects,
                                                  area: PrintLayoutGeometry.area(format: format, paper: cover.paper))
        }
        public var canFramePhoto: Bool {
            (mode == .single || mode == .series) && framings.indices.contains(selectedIndex)
        }
        public var isFraming: Bool { editor == .framing }
        public var activeFraming: PrintFraming {
            canFramePhoto ? framings[selectedIndex] : PrintFraming()
        }
        /// `위치 조정` 화면에 넘길 사진. 합본은 사진 탭에서 고른 칸, 한 컷·따로 저장은 구도 탭의 채우기일 때만 있다.
        /// 칸 크기는 출력 픽셀이고 화면은 비율만 쓴다.
        var photoAdjustment: PhotoAdjustment? {
            guard canEdit, photoEdit == nil, let photos, let id = selectedPhotoID,
                  let index = photos.index(of: id) else { return nil }
            let image = photos.images[index]
            if isStrip {
                guard editor == .scene, photos.images.count == layout.shape.count else { return nil }
                let area = PrintLayoutGeometry.area(format: format, paper: cover.paper)
                let rects = PrintLayoutGeometry.rects(layout.shape, aspects: photos.aspects, area: area, style: layout.style)
                guard rects.indices.contains(index) else { return nil }
                return PhotoAdjustment(id: id, image: image, grade: grade(at: index), cell: rects[index].size,
                                       framing: selectedCellFraming)
            }
            guard canFramePhoto, isFraming, activeFraming.fill else { return nil }
            return PhotoAdjustment(id: id, image: image, grade: grade(at: index),
                                   cell: PrintCoverGeometry(format: format, paper: cover.paper).photo.size,
                                   framing: activeFraming.crop)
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

        /// Live Photo의 움직임을 쓰는 사진인지. 불러오기 전에는 선택기에서 확인한 값을 쓴다.
        func photoHasLiveMotion(_ index: Int) -> Bool {
            guard let photos else { return true }
            guard photoIDs.indices.contains(index) else { return false }
            if let entry = motion.clips?[photoIDs[index]] { return entry != nil }
            return photos.isLive(index)
        }

        /// 쌍 영상을 아직 불러오지 않은 사진.
        var missingClipIDs: [UUID] {
            photoIDs.filter { motion.clips?[$0] == nil }
        }

        /// 칩 표시. 파노라마를 뺀 모든 결과가 움직인다. Live Photo가 아닌 칸은 천천히 확대·축소된다.
        public var canMove: Bool { isReady && mode != .panorama }

        /// 버튼 문구·상태 줄·저장 경로를 고르는 단일 기준.
        public var isMotionOutput: Bool { motion.isOn && canMove }

        /// 움직이는 결과에서 Live Photo 움직임 대신 천천히 확대·축소되는 사진 번호(1부터).
        public var zoomPhotoNumbers: [Int] {
            guard isMotionOutput, !motion.isLoading else { return [] }
            return outputPhotoIndices.filter { !photoHasLiveMotion($0) }.map { $0 + 1 }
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
            var look = grade
            switch mode {
            case .single:
                layout = .single(key: frameKey, framing: activeFraming)
                look = grade(at: selectedIndex)
            case .strip:
                guard let strip = renderStrip else { return nil }
                layout = .strip(strip)
            case .series:
                guard let strip = renderStrip else { return nil }
                layout = .series(strip, framings: framings)
            case .panorama: return nil
            }
            let clips = photos == nil ? [] : photoIDs.map { motion.clips?[$0] ?? nil }
            return MotionRequest(layout: layout, format: format, grade: look, cover: cover, clips: clips)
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
            let frames = photos.images.indices.map { FilmStripFrame(seconds: Double($0)) }
            strip = FilmStripSelection(frames: frames, paper: .light)
            if frames.count == 1 {
                editor = .grading
            } else {
                mode = .strip
            }
            let area = PrintLayoutGeometry.area(format: format, paper: cover.paper)
            if let shape = PrintLayoutGeometry.recommended(aspects: photos.aspects, area: area) {
                layout = PrintLayout(shape: shape)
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
        case motionLoaded([UUID: URL?])
        case layoutEditorChanged(Bool)
        case layoutSelected(PrintLayoutShape)
        case layoutStyleSelected(PrintLayoutStyle)
        case cellFramingChanged(PrintCellFraming)
        /// `위치 조정` 화면의 `적용`. 화면을 연 사진이 그대로 골라져 있을 때만 받는다.
        case photoAdjusted(id: UUID, PrintCellFraming)
        case cellCentered
        case photoMoved(from: Int, to: Int)
        case replaceTapped
        case addTapped
        case removeTapped
        case pickerDismissed
        case photosPicked([PickedPrintPhoto])
        case photosLoaded(Int, [PrintPhotoSet.Photo?], resizedFirst: CGImage?)
        case photoReloaded(UUID, CGImage?)
        case gradeScopeSelected(Int?)
        case gradeMatchAllTapped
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
    @Dependency(\.printPhotoLoader) private var photoLoader
    @Dependency(\.savedPrintStyle) private var styles
    @Dependency(\.continuousClock) private var clock
    private enum CancelID: Hashable { case load, frame(Int), swatches(Int), motion, motionLoad, photoLoad, reload }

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
                // 스타일은 모든 사진의 색감만 담는다. 적용하면 사진별 색감을 지운다.
                let hadOverrides = !state.gradeOverrides.isEmpty
                guard style != previous || hadOverrides else { return .none }
                state.gradeOverrides = [:]
                state.gradeScope = nil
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
                      oldGrade != newGrade || paperChanged || hadOverrides else { return .none }
                refreshLayout(&state)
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
                refreshLayout(&state)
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
                refreshLayout(&state)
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
                guard state.canEdit, state.isGrading, state.activeGrade.style != style else { return .none }
                if let id = state.gradeScope {
                    // 사진 하나에 처음 색감을 주면 모든 사진의 색감에서 출발한다.
                    var look = state.activeGrade
                    look.style = style
                    state.gradeOverrides[id] = look
                } else {
                    state.grade.style = style
                }
                return render(&state)

            case let .intensityChanged(value):
                guard state.canEdit, state.isGrading, state.activeGrade.style != .original else { return .none }
                let intensity = min(100, max(0, value))
                guard state.activeGrade.intensity != intensity else { return .none }
                if let id = state.gradeScope {
                    var look = state.activeGrade
                    look.intensity = intensity
                    state.gradeOverrides[id] = look
                } else {
                    state.grade.intensity = intensity
                }
                return render(&state, delay: .milliseconds(32))

            case let .gradeScopeSelected(index):
                guard state.canEdit, state.isGrading, let photos = state.photos, photos.images.count > 1 else { return .none }
                guard let index else {
                    state.gradeScope = nil
                    return .none
                }
                guard photos.photoIDs.indices.contains(index) else { return .none }
                state.gradeScope = photos.photoIDs[index]
                guard index != state.selectedIndex else { return .none }
                // 고른 사진을 미리보기와 견본에도 띄운다. 한 컷은 그 사진이 결과가 된다.
                state.selectedIndex = index
                let frame = state.mode == .single ? render(&state) : .none
                return .merge(frame, refreshSwatches(&state))

            case .gradeMatchAllTapped:
                guard state.canEdit, state.isGrading, let id = state.gradeScope,
                      state.gradeOverrides[id] != nil else { return .none }
                state.gradeOverrides[id] = nil
                return render(&state)

            case let .layoutEditorChanged(enabled):
                guard state.isStrip, state.photos != nil else { return .none }
                return changeEditor(enabled ? .layout : .scene, state: &state)

            case let .layoutSelected(shape):
                guard state.canEdit, state.isStrip, state.photos != nil, shape.count == state.photoCount,
                      state.layout.shape != shape else { return .none }
                state.layout.shape = shape
                state.layout.isManual = true
                return render(&state)

            case let .layoutStyleSelected(style):
                guard state.canEdit, state.isStrip, state.photos != nil, state.layout.style != style else { return .none }
                state.layout.style = style
                return render(&state)

            case let .cellFramingChanged(framing):
                guard state.canEdit, state.isStrip, state.editor == .scene, let id = state.selectedPhotoID else { return .none }
                let clamped = framing.clamped()
                guard clamped != state.selectedCellFraming else { return .none }
                state.cellFramings[id] = clamped.isCentered ? nil : clamped
                return render(&state, delay: .milliseconds(16))

            case let .photoAdjusted(id, framing):
                guard state.photoAdjustment?.id == id else { return .none }
                let clamped = framing.clamped()
                if state.isStrip {
                    guard clamped != state.selectedCellFraming else { return .none }
                    state.cellFramings[id] = clamped.isCentered ? nil : clamped
                } else {
                    var next = state.activeFraming
                    next.crop = clamped
                    guard next != state.activeFraming else { return .none }
                    state.framings[state.selectedIndex] = next
                }
                return render(&state)

            case .cellCentered:
                guard state.canEdit, state.isStrip, let id = state.selectedPhotoID,
                      state.cellFramings[id] != nil else { return .none }
                state.cellFramings[id] = nil
                return render(&state)

            case let .photoMoved(from, to):
                guard state.canEditPhotos, var photos = state.photos else { return .none }
                let selected = state.selectedPhotoID
                guard photos.move(from: from, to: to) else { return .none }
                state.photos = photos
                if let selected, let index = photos.index(of: selected) { state.selectedIndex = index }
                return photosChanged(&state, countChanged: false)

            case .replaceTapped:
                guard state.canEditPhotos, let id = state.selectedPhotoID else { return .none }
                state.photoEditFailed = false
                state.picker = .replace(id)
                return .none

            case .addTapped:
                guard state.canEditPhotos, state.photoCount < 3 else { return .none }
                state.photoEditFailed = false
                state.picker = .add(limit: 3 - state.photoCount)
                return .none

            case .pickerDismissed:
                state.picker = nil
                return .none

            case let .photosPicked(items):
                guard let picker = state.picker else { return .none }
                state.picker = nil
                guard state.canEditPhotos, let photos = state.photos, !items.isEmpty else { return .none }
                state.photoEditID &+= 1
                let id = state.photoEditID
                switch picker {
                case let .replace(photoID):
                    guard photos.index(of: photoID) != nil, let item = items.first else { return .none }
                    state.photoEdit = PhotoEdit(id: id, kind: .replace(photoID))
                    return .run { [single = photos.images.count == 1, loader = photoLoader] send in
                        let photo = try? await loader(item, single)
                        try Task.checkCancellation()
                        await send(.photosLoaded(id, [photo], resizedFirst: nil))
                    }
                    .cancellable(id: CancelID.photoLoad, cancelInFlight: true)
                case let .add(limit):
                    let added = Array(items.prefix(min(limit, 3 - photos.images.count)))
                    guard !added.isEmpty else { return .none }
                    state.photoEdit = PhotoEdit(id: id, kind: .add(count: added.count))
                    // 한 장 기준으로 읽은 큰 가로 사진은 여러 장의 상한으로 줄인다.
                    let first = photos.images.count == 1 ? photos.images[0] : nil
                    return .run { [loader = photoLoader] send in
                        var loaded: [PrintPhotoSet.Photo?] = []
                        for item in added {
                            try Task.checkCancellation()
                            loaded.append(try? await loader(item, false))
                        }
                        var resized: CGImage?
                        if let first, max(first.width, first.height) > PrintPhotoInput.maxSide(single: false, landscape: true) {
                            resized = try? PrintPhotoInput.bitmap(first, maxSide: PrintPhotoInput.maxSide(single: false, landscape: true))
                        }
                        try Task.checkCancellation()
                        await send(.photosLoaded(id, loaded, resizedFirst: resized))
                    }
                    .cancellable(id: CancelID.photoLoad, cancelInFlight: true)
                }

            case let .photosLoaded(id, results, resizedFirst):
                guard let edit = state.photoEdit, edit.id == id, var photos = state.photos else { return .none }
                state.photoEdit = nil
                let loaded = results.compactMap { $0 }
                state.photoEditFailed = loaded.count < results.count
                let oldCount = photos.images.count
                switch edit.kind {
                case let .replace(oldID):
                    guard let photo = loaded.first, let index = photos.index(of: oldID),
                          photos.replace(at: index, with: photo) else {
                        state.photoEditFailed = true
                        return .none
                    }
                    // 구도는 처음으로 돌리고 색감은 그 자리에 남긴다.
                    state.cellFramings[oldID] = nil
                    state.photoFramings[oldID] = nil
                    state.gradeOverrides[photo.id] = state.gradeOverrides.removeValue(forKey: oldID)
                    if state.gradeScope == oldID { state.gradeScope = photo.id }
                    state.motion.clips?[oldID] = nil
                case .add:
                    guard !loaded.isEmpty, photos.append(loaded, resizedFirst: oldCount == 1 ? resizedFirst : nil) else {
                        state.photoEditFailed = true
                        return .none
                    }
                }
                state.photos = photos
                if oldCount == 1, photos.images.count > 1, state.mode == .single || state.mode == .panorama {
                    // 한 장에서 여러 장이 되면 합본으로 보여 준다.
                    if state.isPanorama { state.editor = .scene }
                    state.mode = .strip
                    state.panoramaPage = nil
                    if state.isFraming { state.editor = .scene }
                }
                return photosChanged(&state, countChanged: oldCount != photos.images.count)

            case .removeTapped:
                guard state.canEditPhotos, var photos = state.photos, photos.images.count > 1,
                      let id = state.selectedPhotoID, let index = photos.index(of: id),
                      photos.remove(at: index) else { return .none }
                state.photos = photos
                state.photoEditFailed = false
                state.cellFramings[id] = nil
                state.photoFramings[id] = nil
                state.gradeOverrides[id] = nil
                if state.gradeScope == id { state.gradeScope = nil }
                state.motion.clips?[id] = nil
                state.selectedIndex = min(index, photos.images.count - 1)
                if photos.images.count == 1 {
                    state.mode = .single
                    if state.editor == .layout { state.editor = .scene }
                    // 한 장이면 범위 선택이 없다. 남은 사진의 색감을 모든 사진의 색감으로 옮긴다.
                    if let last = photos.photoIDs.first, let look = state.gradeOverrides.removeValue(forKey: last) {
                        state.grade = look
                    }
                    state.gradeOverrides = [:]
                }
                let changed = photosChanged(&state, countChanged: true)
                return .merge(changed, reloadSingle(&state))

            case let .photoReloaded(id, image):
                guard let image, var photos = state.photos, photos.images.count == 1, photos.photoIDs == [id],
                      photos.reload(id, image: image) else { return .none }
                state.photos = photos
                return photosChanged(&state, countChanged: false)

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
                // 라이브 포토카드 합본은 칸마다 확대와 두 축 이동을 쓴다(`cellFramingChanged`).
                guard state.photos == nil, state.canEdit, state.editor == .scene, state.isStrip, position.isFinite,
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
                              .cancel(id: CancelID.motion), .cancel(id: CancelID.motionLoad),
                              .cancel(id: CancelID.photoLoad), .cancel(id: CancelID.reload))

            case .motionToggled:
                guard state.canEdit, state.canMove else { return .none }
                state.motion.isOn.toggle()
                state.motion.loadFailed = false
                // 저장 결과는 이전 종류(사진 또는 영상)의 것이다.
                state.saveStatus = .idle
                guard state.motion.isOn else { return stopMotion(&state) }
                if state.photos != nil, !state.missingClipIDs.isEmpty {
                    return loadMotion(&state)
                }
                return renderMotion(&state)

            case let .motionLoaded(clips):
                guard state.motion.isLoading, let photos = state.photos else { return .none }
                state.motion.isLoading = false
                let live = clips.filter { id, _ in photos.index(of: id).map(photos.isLive) ?? false }
                if state.motion.clips == nil, !live.isEmpty, live.allSatisfy({ $0.value == nil }) {
                    // Live Photo를 하나도 받지 못했다(대개 오프라인). 다음에 칩을 켜면 다시 불러온다.
                    state.motion.isOn = false
                    state.motion.loadFailed = true
                    return .none
                }
                state.motion.clips = (state.motion.clips ?? [:]).merging(clips) { $1 }
                // 불러오는 사이에 사진이 바뀌었으면 새 사진만 이어서 불러온다.
                if state.motion.isOn, !state.missingClipIDs.isEmpty { return loadMotion(&state) }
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

    private func changeEditor(_ editor: Editor, state: inout State) -> Effect<Action> {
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
        if state.isLayoutEditing && !state.isStrip { state.editor = .scene }
        let frame = render(&state)
        return state.isGrading ? .merge(frame, refreshSwatches(&state)) : frame
    }

    /// 견본은 선택 시각만 사용한다. 색감, 강도, 비율을 바꿔도 다시 만들지 않는다.
    private func refreshSwatches(_ state: inout State) -> Effect<Action> {
        let cancel = Effect<Action>.cancel(id: CancelID.swatches(state.swatchID))
        state.swatchID &+= 1
        state.swatches = []
        guard state.isGrading, let source = state.source else { return cancel }
        let effect = Effect<Action>.run { [id = state.swatchID, key = state.frameKey, photos = state.photos] send in
            try Task.checkCancellation()
            if let photos { await source.update(photos) }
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
        let effect = Effect<Action>.run { [id = state.requestID, key = state.frameKey, mode = state.mode,
                                           strip = state.renderStrip, photos = state.photos,
                                           count = state.panoramaCount, position = state.panoramaPosition,
                                           framing = state.activeFraming, framings = state.framings,
                                           format = state.format, cover = state.cover,
                                           grade = state.mode == .single ? state.grade(at: state.selectedIndex) : state.grade] send in
            if let delay { try await clock.sleep(for: delay) }
            try Task.checkCancellation()
            if let photos { await source.update(photos) }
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

    /// 사진 입력에서 칩을 켤 때 아직 불러오지 않은 Live Photo의 쌍 영상만 불러온다.
    /// 편집과 무관하게 끝까지 불러온다. 이미 받은 사진의 영상은 다시 받지 않는다.
    private func loadMotion(_ state: inout State) -> Effect<Action> {
        guard !state.motion.isLoading, let source = state.source, let photos = state.photos else { return .none }
        let missing = state.missingClipIDs
        guard !missing.isEmpty else { return .none }
        state.motion.isLoading = true
        let items = missing.map { id in (id, photos.index(of: id).flatMap(photos.livePhoto)) }
        return .run { [folder = source.motionFolder, loader = motionLoader] send in
            var clips: [UUID: URL?] = [:]
            for (id, item) in items {
                try Task.checkCancellation()
                if let item, let folder { clips[id] = await loader(item, folder) } else { clips[id] = .some(nil) }
            }
            try Task.checkCancellation()
            await send(.motionLoaded(clips))
        }
        .cancellable(id: CancelID.motionLoad, cancelInFlight: true)
    }

    /// 사진 묶음이 바뀐 뒤 칸·배치·미리보기·움직임을 다시 맞춘다.
    private func photosChanged(_ state: inout State, countChanged: Bool) -> Effect<Action> {
        guard let photos = state.photos else { return .none }
        state.thumbnails = photos.thumbnails
        let frames = photos.images.indices.map { FilmStripFrame(seconds: Double($0)) }
        state.strip = FilmStripSelection(frames: frames, paper: state.strip?.paper ?? .light)
        state.selectedIndex = min(max(0, state.selectedIndex), photos.images.count - 1)
        if photos.images.count == 1, state.isStrip || state.isSeries { state.mode = .single }
        if state.isLayoutEditing && !state.isStrip { state.editor = .scene }
        if state.isFraming && !state.canFramePhoto { state.editor = .scene }
        refreshLayout(&state, reset: countChanged)
        let frame = render(&state)
        let swatches = state.isGrading ? refreshSwatches(&state) : .none
        let motion = state.motion.isOn && !state.missingClipIDs.isEmpty ? loadMotion(&state) : .none
        return .merge(frame, swatches, motion)
    }

    /// 장수가 바뀌면 추천 배치로, 같으면 사용자가 고른 배치를 유지한다.
    /// 직접 고르지 않았으면 사진·형식·표지가 바뀔 때마다 추천을 따른다.
    private func refreshLayout(_ state: inout State, reset: Bool = false) {
        guard let photos = state.photos, photos.images.count > 1 else { return }
        let countChanged = state.layout.shape.count != photos.images.count
        if state.layout.isManual, !reset, !countChanged { return }
        let area = PrintLayoutGeometry.area(format: state.format, paper: state.cover.paper)
        guard let shape = PrintLayoutGeometry.recommended(aspects: photos.aspects, area: area) else { return }
        state.layout.shape = shape
        state.layout.isManual = false
    }

    /// 한 장이 되면 그 사진을 한 장 기준 해상도로 다시 읽는다. 실패하면 줄인 사진을 그대로 쓴다.
    private func reloadSingle(_ state: inout State) -> Effect<Action> {
        guard let photos = state.photos, photos.images.count == 1, let photo = photos.photos.first,
              let item = photo.item, photo.image.width > photo.image.height else { return .none }
        return .run { [id = photo.id, loader = photoLoader] send in
            let reloaded = try? await loader(item, true)
            try Task.checkCancellation()
            await send(.photoReloaded(id, reloaded?.image))
        }
        .cancellable(id: CancelID.reload, cancelInFlight: true)
    }

    /// 정지 미리보기가 준비된 뒤에만 같은 편집 값으로 영상을 만든다.
    private func renderMotion(_ state: inout State) -> Effect<Action> {
        guard state.isMotionOutput, let source = state.source, !state.isRendering, !state.loadFailed,
              state.renderedJPEGs.count == state.outputCount, !state.motion.isLoading,
              state.photos == nil || state.missingClipIDs.isEmpty,
              let request = state.motionRequest else { return .none }
        state.motion.id &+= 1
        state.motion.isRendering = true
        state.motion.progress = 0
        state.motion.failed = false
        state.motion.output = nil
        return .run { [id = state.motion.id, photos = state.photos] send in
            if let photos { await source.update(photos) }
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
        // 사진을 읽는 동안에는 바뀔 결과를 저장하지 않는다.
        guard state.photoEdit == nil else { return .none }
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
    /// 사진 묶음이 바뀌면 렌더러의 묶음을 바꾼다. 옛 묶음은 받지 않는다.
    var update: @Sendable (PrintPhotoSet) async -> Void = { _ in }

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
            motionFolder: renderer.motionDirectory.appendingPathComponent("live", isDirectory: true),
            update: { await renderer.update(photos: $0) }
        )
    }
}

private enum FilmStillSourceKey: DependencyKey {
    static let liveValue: @Sendable (URL) -> FilmStillSource = { url in
        FilmStillSource(renderer: FilmStillRenderer(url: url), url: url)
    }
}

/// 편집기에서 교체·추가할 사진을 읽는다. 두 번째 값은 한 장 기준 해상도로 읽을지다.
private enum PrintPhotoLoaderKey: DependencyKey {
    static let liveValue: @Sendable (PickedPrintPhoto, Bool) async throws -> PrintPhotoSet.Photo = { item, single in
        try await PrintPhotoSet.loadPhoto(item, single: single)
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

    var printPhotoLoader: @Sendable (PickedPrintPhoto, Bool) async throws -> PrintPhotoSet.Photo {
        get { self[PrintPhotoLoaderKey.self] }
        set { self[PrintPhotoLoaderKey.self] = newValue }
    }
}

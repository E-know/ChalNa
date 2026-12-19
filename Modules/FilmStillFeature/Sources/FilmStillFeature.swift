import AppCore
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

    /// 필름은 세 모드를 오가고, 라이브 포토카드는 언제나 합본(`strip`)이다.
    enum Mode: Equatable, Sendable { case single, strip, series }
    enum Editor: Equatable, Sendable { case scene, layout, grading, cover }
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
    /// `길이 조절` 화면에 넘기는 Live Photo 쌍 영상. 화면은 이 값만으로 그리고 `완료`에서 `trimApplied`를 보낸다.
    struct LivePhotoTrim: Identifiable, Equatable, Sendable {
        /// 사진 ID. 화면을 연 뒤 사진이 바뀌었으면 `완료`를 받지 않는다.
        let id: UUID
        let url: URL
        /// 지금 반복하는 구간. nil이면 영상 전체다.
        let range: ClosedRange<Double>?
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
    /// 움직이는 인화. ‘내 사진 스타일’에 저장하지 않는다. 필름은 미리보기의 칩으로 켜고 끄며,
    /// 라이브 포토카드는 칩 없이 늘 켜져 있다 — Live Photo 영상은 언제나 재생한다(2026-12-16 사용자 결정).
    /// 라이브 포토카드는 편집하는 동안 완성 영상을 미리 만들지 않는다. 미리보기는 칸마다 Live Photo 영상을
    /// 그대로 반복 재생하고(`PrintLiveCells`), 영상은 저장·공유를 누른 순간 만든다(2026-12-17 사용자 결정).
    struct Motion: Equatable, Sendable {
        /// 영상을 다 만든 뒤 이어서 할 일. 라이브 포토카드의 저장·공유가 누른 순간 영상을 만들 때만 있다.
        enum Pending: Equatable, Sendable {
            case save
            case share
        }

        var isOn = false
        /// 사진 ID별 Live Photo 쌍 영상. nil 이면 아직 불러오지 않았고, 값이 nil이면 받지 못한 사진이다.
        var clips: [UUID: URL?]?
        var isLoading = false
        /// Live Photo 영상을 하나도 받지 못한 상태. 결과는 정지 인화이고 `다시 시도`로 다시 받는다.
        var loadFailed = false
        var output: MotionPrintOutput?
        /// 사진 ID별로 반복할 쌍 영상 구간(`길이 조절`). 없으면 영상 전체다. ‘내 사진 스타일’에 저장하지 않는다.
        var trims: [UUID: ClosedRange<Double>] = [:]
        /// 사진 ID별 쌍 영상의 프레임 수(30fps). 영상을 만들기 전에 저장될 영상의 길이를 계산한다.
        var frames: [UUID: Int] = [:]
        var pending: Pending?
        var isRendering = false
        var progress: Double = 0
        var failed = false
        var id = 0
    }
    /// 공유 화면에 넘길 결과. 라이브 포토카드만 쓴다 — 공유를 마치면 완성 알림을 띄운다.
    struct Sharing: Equatable, Identifiable, Sendable {
        let id: Int
        let videos: [URL]
        let photo: Data?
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
        public var outputCount: Int {
            switch mode {
            case .single, .strip: 1
            case .series: frameCount
            }
        }
        public var strip: FilmStripSelection?
        public var selectedIndex = 0
        /// 라이브 포토카드 합본의 배치.
        var layout = PrintLayout()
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
        var canEditPhotos: Bool { canEdit && photos != nil && photoEdit == nil }
        /// 한 장 더할 수 있는지(3장일 때).
        var canAddPhoto: Bool { photoCount < PrintPhotoSet.counts.upperBound }
        /// 한 장 뺄 수 있는지(4장일 때).
        var canRemovePhoto: Bool { photoCount > PrintPhotoSet.counts.lowerBound }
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
            strip.layout = layout.shape.count == photoIDs.count ? layout : nil
            return strip
        }
        /// 배치 탭의 후보. 첫 번째가 추천이다.
        var layoutCandidates: [PrintLayoutGeometry.Candidate] {
            guard let photos else { return [] }
            return PrintLayoutGeometry.candidates(aspects: photos.aspects,
                                                  area: PrintLayoutGeometry.area(format: format, paper: cover.paper))
        }
        /// `위치 조정` 화면에 넘길 사진. 사진 탭에서 고른 칸이다. 칸 크기는 출력 픽셀이고 화면은 비율만 쓴다.
        var photoAdjustment: PhotoAdjustment? {
            guard canEdit, photoEdit == nil, editor == .scene, let photos, let id = selectedPhotoID,
                  let index = photos.index(of: id), photos.images.count == layout.shape.count else { return nil }
            let area = PrintLayoutGeometry.area(format: format, paper: cover.paper)
            let rects = PrintLayoutGeometry.rects(layout.shape, aspects: photos.aspects, area: area, style: layout.style)
            guard rects.indices.contains(index) else { return nil }
            return PhotoAdjustment(id: id, image: photos.images[index], grade: grade(at: index), cell: rects[index].size,
                                   framing: selectedCellFraming)
        }
        /// 고른 사진이 Live Photo라 `길이 조절`을 열 수 있는지. 쌍 영상을 받지 못한 사진은 열지 않는다.
        var canTrimSelected: Bool {
            guard canEditPhotos, editor == .scene, let photos, let id = selectedPhotoID,
                  let index = photos.index(of: id), photos.isLive(index) else { return false }
            if let entry = motion.clips?[id] { return entry != nil }
            return true
        }
        /// 고른 사진의 반복 구간(초). 길이를 조절하지 않았으면 nil이다.
        var selectedTrim: ClosedRange<Double>? { selectedPhotoID.flatMap { motion.trims[$0] } }
        /// 열려 있는 `길이 조절` 화면.
        var trimEditor: LivePhotoTrim?
        /// `길이 조절`을 눌러 쌍 영상을 불러오는 중인 사진.
        var trimPending: UUID?
        /// 쌍 영상을 받지 못해 `길이 조절`을 열지 못했다.
        var trimFailed = false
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
                            coverColor: cover.paper == .custom ? cover.color : nil,
                            stripPaper: strip?.paper ?? .light)
        }
        /// 표지 탭에 보이는 종이. 라이브 포토카드에는 `없음`이 없다.
        var paperChoices: [PrintPaper] { photos == nil ? PrintPaper.film : PrintPaper.photocard }
        var savedStyle: SavedPrintStyle?
        var styleWriteFailed = false
        var editor: Editor = .scene
        public var isGrading: Bool { editor == .grading }
        public var isDesigningCover: Bool { editor == .cover }
        var isLoadingSwatches = false
        var isLoadingThumbnails = false
        public var swatches: [Data] = []
        public var thumbnails: [Data] = []
        // 모든 페이지의 렌더링에 성공한 결과만 게시한다.
        var renderedJPEGs: [Data] = []
        public var seriesJPEGs: [Data] { outputCount > 1 ? renderedJPEGs : [] }
        public var jpeg: Data? {
            let index = mode == .series ? selectedIndex : 0
            return renderedJPEGs.indices.contains(index) ? renderedJPEGs[index] : nil
        }
        public var isRendering = false
        public var loadFailed = false
        public var saveStatus: SaveStatus = .idle
        var motion = Motion()
        /// 열려 있는 공유 화면. 라이브 포토카드만 쓴다.
        var sharing: Sharing?
        var shareID = 0
        /// 라이브 포토카드를 공유 화면에서 보냈다. 저장과 같이 완성 알림을 띄운다.
        var shared = false

        /// 현재 결과에 들어가는 사진 번호. 필름 입력은 빈 배열이다.
        var outputPhotoIndices: [Int] {
            guard photos != nil else { return [] }
            return strip?.frames.compactMap { Int(exactly: $0.seconds) } ?? []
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

        /// 필름은 언제나, 라이브 포토카드는 Live Photo 영상이 있는 사진이 있을 때만 움직일 수 있다.
        /// Live Photo가 아닌 칸은 정지 인화 그대로 멈춰 있다(확대·축소로 움직이는 척하지 않는다).
        public var canMove: Bool {
            guard isReady else { return false }
            guard photos != nil else { return true }
            return outputPhotoIndices.contains(where: photoHasLiveMotion)
        }

        /// 버튼 문구·상태 줄·저장 경로를 고르는 단일 기준.
        public var isMotionOutput: Bool { motion.isOn && !motion.loadFailed && canMove }
        /// 라이브 포토카드를 사진 앱에 저장했거나 공유했다. 편집기는 완성 알림을 띄우고 `홈으로` 에서 흐름을 닫는다.
        /// 필름의 정지 사진·영상은 저장해도 편집기에 남는다.
        var isPhotocardDone: Bool { photos != nil && (saveStatus == .saved || shared) }

        /// 저장·공유를 누른 뒤 영상을 만드는 중이다(라이브 포토카드).
        var isExporting: Bool { motion.pending != nil }

        /// 저장될 라이브 포토카드 영상의 길이(초). 영상을 만들기 전에 렌더러와 같은 규칙으로 계산한다 —
        /// 칸마다 쌍 영상(또는 `길이 조절` 구간)을 0.5초로 맞춘 주기, 그 최소공배수를 5초 이상으로 이어 붙인 길이.
        /// 쌍 영상의 길이를 아직 모르면 nil이다.
        var plannedMotionSeconds: Double? {
            guard photos != nil, isMotionOutput, !motion.isLoading else { return nil }
            var periods: [Int?] = []
            for index in outputPhotoIndices {
                guard photoIDs.indices.contains(index) else { return nil }
                let id = photoIDs[index]
                guard let entry = motion.clips?[id] else { return nil }
                guard entry != nil else {
                    periods.append(nil)
                    continue
                }
                guard let count = motion.frames[id] else { return nil }
                let range = MotionClip.frames(trim: motion.trims[id], frameCount: count)
                periods.append(MotionLoop.livePeriod(frames: range.count))
            }
            guard periods.contains(where: { $0 != nil }) else { return nil }
            return Double(MotionLoop.timing(longest: periods).fileLength) / Double(MotionLoop.fps)
        }

        /// 라이브 포토카드에서 아직 받지 않은 Live Photo 영상을 받아야 하는지.
        var needsMotionClips: Bool { motion.isOn && canMove && !missingClipIDs.isEmpty }

        /// 움직이는 결과에서 멈춰 있는 사진 번호(1부터). Live Photo가 아니거나 쌍 영상을 받지 못한 사진이다.
        public var stillPhotoNumbers: [Int] {
            guard isMotionOutput, !motion.isLoading else { return [] }
            return outputPhotoIndices.filter { !photoHasLiveMotion($0) }.map { $0 + 1 }
        }

        /// 지금 미리보기에 보이는 장의 영상. 필름만 만든 영상을 미리보기에서 재생한다.
        var motionPage: MotionPrintOutput.Page? {
            guard photos == nil, isMotionOutput, let pages = motion.output?.pages else { return nil }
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
            case .single:
                layout = .single(key: frameKey)
            case .strip:
                guard let strip = renderStrip else { return nil }
                layout = .strip(strip)
            case .series:
                guard let strip = renderStrip else { return nil }
                layout = .series(strip)
            }
            let clips = photos == nil ? [] : photoIDs.map { motion.clips?[$0] ?? nil }
            let trims = photos == nil ? [] : photoIDs.map { motion.trims[$0] }
            return MotionRequest(layout: layout, format: format, grade: grade, cover: cover, clips: clips, trims: trims)
        }

        var canEdit: Bool { isReady && saveStatus != .saving && motion.pending == nil && sharing == nil }

        // 같은 시각을 여러 번 선택하거나 저장을 재시도해도 이전 응답과 구분한다.
        var requestID = 0
        var swatchID = 0
        var source: FilmStillSource?

        public init(url: URL, title: String = "") {
            self.init(input: .movie(url), title: title)
        }

        /// `clips` 는 사진 확인 화면에서 미리 읽은 쌍 영상이다. 일반 사진은 `nil` 항목이고,
        /// 받지 못한 Live Photo는 항목이 없어 편집기를 열 때 다시 읽는다.
        init(photos: PrintPhotoSet, clips: [UUID: URL?]) {
            self.init(photos: photos)
            if !clips.isEmpty { motion.clips = clips }
        }

        init(photos: PrintPhotoSet) {
            self.init(input: .photos(photos))
            motion.isOn = true
            thumbnails = photos.thumbnails
            let frames = photos.images.indices.map { FilmStripFrame(seconds: Double($0)) }
            strip = FilmStripSelection(frames: frames, paper: .light)
            mode = .strip
            // 표지 없이는 흰 종이와 같아서 라이브 포토카드는 먹지 표지로 시작한다.
            cover.paper = .ink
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
        case gradingChanged(Bool)
        case coverEditorChanged(Bool)
        case coverPaperSelected(PrintPaper)
        case coverTitleChanged(String)
        /// iOS 색 선택기에서 고른 색. 끄는 동안 여러 번 온다.
        case coverColorChanged(PrintPaperColor)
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
        case photosLoaded(Int, [PrintPhotoSet.Photo?])
        case trimTapped
        case trimDismissed
        /// `길이 조절` 화면의 `완료`. nil은 영상 전체다.
        case trimApplied(id: UUID, ClosedRange<Double>?)
        case gradeScopeSelected(Int?)
        case gradeMatchAllTapped
        case motionProgress(Int, Double)
        case motionRendered(Int, MotionPrintOutput?)
        case motionFramesLoaded([UUID: Int])
        /// 라이브 포토카드의 공유. 영상이 없으면 먼저 만든다.
        case shareTapped
        /// 공유 화면이 닫혔다. `completed` 면 보낸 것이다.
        case shareFinished(completed: Bool)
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
    @Dependency(\.photocardArchive) private var photocardArchive
    private enum CancelID: Hashable { case load, frame(Int), swatches(Int), motion, motionLoad, motionFrames, photoLoad }

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .task, .refreshStyle:
                guard state.saveStatus != .saving else { return .none }
                state.savedStyle = styles.read()
                state.styleWriteFailed = false
                guard case .task = action, state.source == nil, !state.isRendering, !state.loadFailed else { return .none }
                return load(&state)

            case .bookmarkStyle:
                return writeStyle(state.currentStyle, state: &state)

            case .removeStyle:
                return writeStyle(nil, state: &state)

            case .applyStyle:
                guard state.canEdit, let style = state.savedStyle else { return .none }
                let previous = state.currentStyle
                // 스타일은 모든 사진의 색감만 담는다. 적용하면 사진별 색감을 지운다.
                let hadOverrides = !state.gradeOverrides.isEmpty
                guard style != previous || hadOverrides else { return .none }
                state.gradeOverrides = [:]
                state.gradeScope = nil
                state.format = style.format
                if previous.grade != style.grade { state.grade = style.grade }
                // 라이브 포토카드에는 `없음`이 없다. 표지 없는 스타일은 그 인화지 색의 표지로 쓴다.
                state.cover.paper = state.paperChoices.contains(style.coverPaper) ? style.coverPaper
                    : PrintPaper(matching: style.stripPaper)
                if let color = style.coverColor { state.cover.color = color }
                if style.stripPaper != previous.stripPaper {
                    if state.strip == nil { state.strip = FilmStripSelection(duration: state.duration) }
                    state.strip?.paper = style.stripPaper
                }
                // 강도 0은 원본과 같고, 세 컷 인화지는 표지가 없을 때만 보인다.
                let oldGrade = previous.grade.intensity == 0 ? FilmGrade() : previous.grade
                let newGrade = style.grade.intensity == 0 ? FilmGrade() : style.grade
                let paperChanged = state.isStrip && style.coverPaper == .none && style.stripPaper != previous.stripPaper
                guard previous.format != style.format || previous.coverPaper != state.cover.paper ||
                      previous.coverColor != state.currentStyle.coverColor ||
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
                state.isLoadingThumbnails = true
                state.seconds = min(state.seconds, duration)
                return render(&state)

            case let .thumbnailsLoaded(images):
                // 썸네일은 전체 영상의 탐색 보조 자료라 선택한 사진과 독립적이다.
                guard state.url != nil, state.duration > 0 else { return .none }
                state.isLoadingThumbnails = false
                state.thumbnails = images
                return .none

            case let .formatSelected(format):
                guard state.canEdit, state.format != format else { return .none }
                state.format = format
                refreshLayout(&state)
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
                guard state.canEdit, state.isDesigningCover, state.cover.paper != paper,
                      state.paperChoices.contains(paper) else { return .none }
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

            case let .coverColorChanged(color):
                guard state.canEdit, state.isDesigningCover,
                      state.cover.paper != .custom || state.cover.color != color else { return .none }
                let resized = state.cover.paper == .none
                state.cover.paper = .custom
                state.cover.color = color
                if resized { refreshLayout(&state) }
                // 선택기에서 끄는 동안 연달아 온다. 마지막 색만 그린다.
                return render(&state, delay: .milliseconds(100))

            case let .swatchesLoaded(id, images):
                guard state.isGrading, state.swatchID == id else { return .none }
                state.isLoadingSwatches = false
                guard images.count == FilmPrint.allCases.count, images.allSatisfy({ !$0.isEmpty }) else { return .none }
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
                // 고른 사진을 견본에도 띄운다.
                state.selectedIndex = index
                return refreshSwatches(&state)

            case .gradeMatchAllTapped:
                guard state.canEdit, state.isGrading, let id = state.gradeScope,
                      state.gradeOverrides[id] != nil else { return .none }
                state.gradeOverrides[id] = nil
                return render(&state)

            case let .layoutEditorChanged(enabled):
                guard state.photos != nil else { return .none }
                return changeEditor(enabled ? .layout : .scene, state: &state)

            case let .layoutSelected(shape):
                guard state.canEdit, state.photos != nil, shape.count == state.photoCount,
                      state.layout.shape != shape else { return .none }
                state.layout.shape = shape
                state.layout.isManual = true
                return render(&state)

            case let .layoutStyleSelected(style):
                guard state.canEdit, state.photos != nil, state.layout.style != style else { return .none }
                state.layout.style = style
                return render(&state)

            case let .cellFramingChanged(framing):
                guard state.canEdit, state.photos != nil, state.editor == .scene, let id = state.selectedPhotoID
                else { return .none }
                let clamped = framing.clamped()
                guard clamped != state.selectedCellFraming else { return .none }
                state.cellFramings[id] = clamped.isCentered ? nil : clamped
                return render(&state, delay: .milliseconds(16))

            case let .photoAdjusted(id, framing):
                guard state.photoAdjustment?.id == id else { return .none }
                let clamped = framing.clamped()
                guard clamped != state.selectedCellFraming else { return .none }
                state.cellFramings[id] = clamped.isCentered ? nil : clamped
                return render(&state)

            case .cellCentered:
                guard state.canEdit, state.photos != nil, let id = state.selectedPhotoID,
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
                guard state.canEditPhotos, state.canAddPhoto else { return .none }
                state.photoEditFailed = false
                state.picker = .add(limit: PrintPhotoSet.counts.upperBound - state.photoCount)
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
                    return .run { [loader = photoLoader] send in
                        let photo = try? await loader(item)
                        try Task.checkCancellation()
                        await send(.photosLoaded(id, [photo]))
                    }
                    .cancellable(id: CancelID.photoLoad, cancelInFlight: true)
                case let .add(limit):
                    let added = Array(items.prefix(min(limit, PrintPhotoSet.counts.upperBound - photos.images.count)))
                    guard !added.isEmpty else { return .none }
                    state.photoEdit = PhotoEdit(id: id, kind: .add(count: added.count))
                    return .run { [loader = photoLoader] send in
                        var loaded: [PrintPhotoSet.Photo?] = []
                        for item in added {
                            try Task.checkCancellation()
                            loaded.append(try? await loader(item))
                        }
                        try Task.checkCancellation()
                        await send(.photosLoaded(id, loaded))
                    }
                    .cancellable(id: CancelID.photoLoad, cancelInFlight: true)
                }

            case let .photosLoaded(id, results):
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
                    // 구도와 영상 길이는 처음으로 돌리고 색감은 그 자리에 남긴다.
                    state.cellFramings[oldID] = nil
                    state.gradeOverrides[photo.id] = state.gradeOverrides.removeValue(forKey: oldID)
                    if state.gradeScope == oldID { state.gradeScope = photo.id }
                    state.motion.clips?[oldID] = nil
                    state.motion.trims[oldID] = nil
                    state.motion.frames[oldID] = nil
                case .add:
                    guard !loaded.isEmpty, photos.append(loaded) else {
                        state.photoEditFailed = true
                        return .none
                    }
                }
                state.photos = photos
                return photosChanged(&state, countChanged: oldCount != photos.images.count)

            case .removeTapped:
                guard state.canEditPhotos, state.canRemovePhoto, var photos = state.photos,
                      let id = state.selectedPhotoID, let index = photos.index(of: id),
                      photos.remove(at: index) else { return .none }
                state.photos = photos
                state.photoEditFailed = false
                state.cellFramings[id] = nil
                state.gradeOverrides[id] = nil
                if state.gradeScope == id { state.gradeScope = nil }
                state.motion.clips?[id] = nil
                state.motion.trims[id] = nil
                state.motion.frames[id] = nil
                state.selectedIndex = min(index, photos.images.count - 1)
                return photosChanged(&state, countChanged: true)

            case .trimTapped:
                guard state.canTrimSelected, let id = state.selectedPhotoID else { return .none }
                state.trimFailed = false
                if let entry = state.motion.clips?[id], let url = entry {
                    state.trimEditor = LivePhotoTrim(id: id, url: url, range: state.motion.trims[id])
                    return .none
                }
                // 쌍 영상은 편집기를 열 때와 같은 경로로 한 번만 받는다.
                state.trimPending = id
                return state.motion.isLoading ? .none : loadMotion(&state)

            case .trimDismissed:
                state.trimEditor = nil
                return .none

            case let .trimApplied(id, range):
                guard state.trimEditor?.id == id else { return .none }
                state.trimEditor = nil
                guard state.canEdit, state.photos?.index(of: id) != nil else { return .none }
                let trim = range.flatMap { $0.lowerBound.isFinite && $0.upperBound.isFinite && $0.upperBound > $0.lowerBound ? $0 : nil }
                let changed = state.motion.trims[id] != trim
                state.motion.trims[id] = trim
                // 길이는 움직이는 인화에만 쓰인다. 바뀐 구간으로 영상을 다시 만든다.
                guard changed else { return .none }
                let stop = stopMotion(&state)
                return .merge(stop, state.missingClipIDs.isEmpty ? renderMotion(&state) : loadMotion(&state))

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
                // 라이브 포토카드는 저장·공유를 다시 누르면 다시 만든다.
                if state.isMotionOutput, state.motion.failed { return state.photos == nil ? renderMotion(&state) : .none }
                if state.motion.loadFailed {
                    // 받지 못한 Live Photo 영상을 다시 받는다. 받으면 영상으로 돌아간다.
                    state.motion.loadFailed = false
                    state.saveStatus = .idle
                    return state.needsMotionClips ? loadMotion(&state) : renderMotion(&state)
                }
                guard state.saveStatus == .failed || state.saveStatus == .denied else { return .none }
                return save(&state)

            case .saveTapped:
                return save(&state)

            case let .saveFinished(id, result):
                guard state.outputCount == 1, state.requestID == id, state.saveStatus == .saving else { return .none }
                switch result {
                case .ok:
                    state.saveStatus = .saved
                    return archivePhotocard(state)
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
                              .cancel(id: CancelID.motionFrames), .cancel(id: CancelID.photoLoad))

            case .motionToggled:
                // 칩은 필름에만 있다. 라이브 포토카드는 늘 움직인다.
                guard state.photos == nil, state.canEdit, state.canMove else { return .none }
                state.motion.isOn.toggle()
                state.motion.loadFailed = false
                // 저장 결과는 이전 종류(사진 또는 영상)의 것이다.
                state.saveStatus = .idle
                guard state.motion.isOn else { return stopMotion(&state) }
                return renderMotion(&state)

            case let .motionLoaded(clips):
                guard state.motion.isLoading, let photos = state.photos else { return .none }
                state.motion.isLoading = false
                let live = clips.filter { id, _ in photos.index(of: id).map(photos.isLive) ?? false }
                let received = state.motion.clips?.values.contains { $0 != nil } ?? false
                if !received, !live.isEmpty, live.allSatisfy({ $0.value == nil }) {
                    // Live Photo 영상을 하나도 받지 못했다(대개 오프라인). 움직일 칸이 없으니 정지 인화로 두고
                    // 실패를 알린다. 받은 것으로 기록하지 않으므로 `다시 시도`·`길이 조절`·사진 바꾸기에서 다시 받는다.
                    // 사진 확인 화면이 일반 사진의 빈 항목만 넘긴 경우도 받은 영상이 없는 것으로 본다.
                    state.motion.loadFailed = true
                    if state.trimPending != nil {
                        state.trimPending = nil
                        state.trimFailed = true
                    }
                    return .none
                }
                state.motion.clips = (state.motion.clips ?? [:]).merging(clips) { $1 }
                if state.motion.loadFailed {
                    // 실패한 뒤 `길이 조절`이 영상을 받아 왔다. 정지 인화의 저장 결과는 지운다.
                    state.motion.loadFailed = false
                    state.saveStatus = .idle
                }
                if let id = state.trimPending {
                    if let entry = state.motion.clips?[id] {
                        state.trimPending = nil
                        if let url = entry {
                            // 기다리는 사이 다른 사진을 골랐으면 열지 않는다.
                            if state.selectedPhotoID == id {
                                state.trimEditor = LivePhotoTrim(id: id, url: url, range: state.motion.trims[id])
                            }
                        } else {
                            state.trimFailed = true
                        }
                    } else if state.photos?.index(of: id) == nil {
                        state.trimPending = nil
                    }
                }
                let frames = loadFrames(state)
                // 불러오는 사이에 사진이 바뀌었으면 새 사진만 이어서 불러온다.
                if state.needsMotionClips || (state.trimPending != nil && !state.missingClipIDs.isEmpty) {
                    return .merge(frames, loadMotion(&state))
                }
                return .merge(frames, renderMotion(&state))

            case let .motionProgress(id, value):
                guard state.motion.id == id, state.motion.isRendering else { return .none }
                state.motion.progress = min(max(value, 0), 1)
                return .none

            case let .motionRendered(id, output):
                guard state.motion.id == id, state.motion.isRendering else { return .none }
                state.motion.isRendering = false
                let pending = state.motion.pending
                state.motion.pending = nil
                guard let output, output.pages.count == state.outputCount else {
                    state.motion.failed = true
                    return .none
                }
                state.motion.output = output
                state.motion.progress = 1
                switch pending {
                case .save: return saveMotion(&state)
                case .share: return share(&state)
                case nil: return .none
                }

            case let .motionFramesLoaded(frames):
                state.motion.frames.merge(frames) { $1 }
                return .none

            case .shareTapped:
                return share(&state)

            case let .shareFinished(completed):
                guard state.sharing != nil else { return .none }
                state.sharing = nil
                guard completed, !state.shared else { return .none }
                state.shared = true
                return archivePhotocard(state)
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

    /// 필름만 모드를 바꾼다. 라이브 포토카드는 언제나 합본이다.
    private func changeMode(_ mode: Mode, state: inout State) -> Effect<Action> {
        guard state.canEdit, state.photos == nil, state.mode != mode else { return .none }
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
        state.isLoadingSwatches = state.isGrading && state.source != nil
        guard state.isGrading, let source = state.source else { return cancel }
        let effect = Effect<Action>.run { [id = state.swatchID, key = state.frameKey, photos = state.photos] send in
            try Task.checkCancellation()
            if let photos { await source.update(photos) }
            // 견본을 만들지 못해도 현재 사진의 저장과 공유는 유지한다.
            let images = try? await source.swatches(key)
            if !Task.isCancelled { await send(.swatchesLoaded(id, images ?? [])) }
        }
        .cancellable(id: CancelID.swatches(state.swatchID))
        return .merge(cancel, effect)
    }

    private func load(_ state: inout State) -> Effect<Action> {
        if let photos = state.photos {
            state.source = makePhotoSource(photos)
            let frame = render(&state)
            let swatches = state.isGrading ? refreshSwatches(&state) : .none
            // 정지 미리보기를 만드는 동안 Live Photo 영상을 받아 둔다. 미리보기는 그 영상을 칸마다 반복 재생하고,
            // 완성 영상은 저장·공유를 누를 때 만든다.
            let motion = state.needsMotionClips ? loadMotion(&state) : .none
            return .merge(frame, swatches, motion, loadFrames(state))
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
            let images = try? await source.thumbnails(8)
            if !Task.isCancelled { await send(.thumbnailsLoaded(images ?? [])) }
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
                                           format = state.format, cover = state.cover, grade = state.grade] send in
            if let delay { try await clock.sleep(for: delay) }
            try Task.checkCancellation()
            if let photos { await source.update(photos) }
            switch mode {
            case .single:
                let data = try? await source.jpeg(key, format, grade, cover)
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
        return .merge(.cancel(id: CancelID.frame(previousID)), motion, effect)
    }

    private func stopMotion(_ state: inout State) -> Effect<Action> {
        state.motion.id &+= 1
        state.motion.pending = nil
        state.motion.output = nil
        state.motion.isRendering = false
        state.motion.progress = 0
        state.motion.failed = false
        return .cancel(id: CancelID.motion)
    }

    /// 라이브 포토카드의 저장·공유가 누른 순간 영상을 만든다. 다 만들면 `pending` 을 이어서 한다.
    private func exportMotion(_ state: inout State, then pending: Motion.Pending) -> Effect<Action> {
        guard state.photos != nil, state.motion.pending == nil, !state.motion.isLoading,
              state.renderedJPEGs.count == state.outputCount else { return .none }
        state.motion.pending = pending
        let effect = renderMotion(&state)
        // 만들 수 없는 상태(사진을 다시 읽는 중 등)면 기다리지 않는다.
        if !state.motion.isRendering { state.motion.pending = nil }
        return effect
    }

    /// 라이브 포토카드를 공유 화면으로 보낸다. Live Photo가 있으면 영상(없으면 먼저 만든다), 없으면 사진이다.
    private func share(_ state: inout State) -> Effect<Action> {
        guard state.photos != nil, state.photoEdit == nil, state.sharing == nil, state.motion.pending == nil,
              !state.isRendering, !state.loadFailed, state.saveStatus != .saving,
              state.renderedJPEGs.count == state.outputCount else { return .none }
        if state.isMotionOutput {
            guard let output = state.motion.output, output.pages.count == state.outputCount,
                  !state.motion.isRendering else { return exportMotion(&state, then: .share) }
            state.shareID &+= 1
            state.sharing = Sharing(id: state.shareID, videos: output.pages.map(\.url), photo: nil)
            return .none
        }
        guard let jpeg = state.jpeg else { return .none }
        state.shareID &+= 1
        state.sharing = Sharing(id: state.shareID, videos: [], photo: jpeg)
        return .none
    }

    /// 사진 앱에 저장했거나 공유한 라이브 포토카드를 앱 보관함에도 남겨 홈에 보인다.
    /// 저장·공유한 것과 같은 결과다 — 영상이면 만든 영상, 사진이면 정지 인화(JPEG).
    private func archivePhotocard(_ state: State) -> Effect<Action> {
        guard state.photos != nil else { return .none }
        let file: PhotocardFile
        if state.isMotionOutput {
            guard let url = state.motion.output?.pages.first?.url else { return .none }
            file = .video(url)
        } else {
            guard let jpeg = state.jpeg else { return .none }
            file = .photo(jpeg)
        }
        // 영상은 렌더러의 임시 폴더에 있고 렌더러가 해제되면 폴더째 지워진다. `홈으로` 가 편집기를 바로 닫아도
        // 복사가 끝날 때까지 렌더러를 붙잡아 둔다(소스의 클로저가 렌더러를 잡고 있다).
        return .run { [archive = photocardArchive, count = state.photoCount, source = state.source] _ in
            try? await archive.archive(file, photoCount: count)
            withExtendedLifetime(source) {}
        }
    }

    /// 받아 둔 쌍 영상의 프레임 수를 읽는다. 저장될 영상의 길이를 미리 보여 주는 데만 쓴다.
    private func loadFrames(_ state: State) -> Effect<Action> {
        guard let source = state.source, state.photos != nil else { return .none }
        let items = (state.motion.clips ?? [:]).compactMap { id, url -> (UUID, URL)? in
            guard let url, state.motion.frames[id] == nil else { return nil }
            return (id, url)
        }
        guard !items.isEmpty else { return .none }
        return .run { send in
            var frames: [UUID: Int] = [:]
            for (id, url) in items {
                try Task.checkCancellation()
                if let count = await source.clipFrames(url) { frames[id] = count }
            }
            await send(.motionFramesLoaded(frames))
        }
        .cancellable(id: CancelID.motionFrames)
    }

    /// 라이브 포토카드에서 아직 불러오지 않은 Live Photo의 쌍 영상만 불러온다.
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
        refreshLayout(&state, reset: countChanged)
        let frame = render(&state)
        let swatches = state.isGrading ? refreshSwatches(&state) : .none
        // 영상을 받지 못했던 뒤라도 새 묶음에서 다시 받아 본다.
        if state.needsMotionClips { state.motion.loadFailed = false }
        let motion = state.needsMotionClips ? loadMotion(&state) : .none
        return .merge(frame, swatches, motion)
    }

    /// 장수가 바뀌면 추천 배치로, 같으면 사용자가 고른 배치를 유지한다.
    /// 직접 고르지 않았으면 사진·형식·표지가 바뀔 때마다 추천을 따른다.
    private func refreshLayout(_ state: inout State, reset: Bool = false) {
        guard let photos = state.photos else { return }
        let countChanged = state.layout.shape.count != photos.images.count
        if state.layout.isManual, !reset, !countChanged { return }
        let area = PrintLayoutGeometry.area(format: state.format, paper: state.cover.paper)
        guard let shape = PrintLayoutGeometry.recommended(aspects: photos.aspects, area: area) else { return }
        state.layout.shape = shape
        state.layout.isManual = false
    }

    /// 정지 미리보기가 준비된 뒤에만 같은 편집 값으로 영상을 만든다.
    /// 필름은 편집할 때마다 다시 만들고, 라이브 포토카드는 저장·공유를 누른 뒤(`motion.pending`)에만 만든다.
    private func renderMotion(_ state: inout State) -> Effect<Action> {
        guard state.photos == nil || state.motion.pending != nil else { return .none }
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
        // 사진을 읽는 동안, 영상을 만드는 동안, 공유 화면이 떠 있는 동안에는 저장하지 않는다.
        guard state.photoEdit == nil, state.motion.pending == nil, state.sharing == nil else { return .none }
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
        guard !state.isRendering, !state.loadFailed, !state.motion.isRendering,
              state.saveStatus != .saving, state.saveStatus != .saved else { return .none }
        guard let output = state.motion.output, output.pages.count == state.outputCount else {
            return exportMotion(&state, then: .save)
        }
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
    let jpeg: @Sendable (Double, FilmStillFormat, FilmGrade, PrintCover) async throws -> Data
    let stripJPEG: @Sendable (FilmStripSelection, FilmStillFormat, FilmGrade, PrintCover) async throws -> Data
    let seriesJPEGs: @Sendable (FilmStripSelection, FilmStillFormat, FilmGrade, PrintCover) async throws -> [Data]
    let swatches: @Sendable (Double) async throws -> [Data]
    let thumbnails: @Sendable (Int) async throws -> [Data]
    var motion: @Sendable (MotionRequest, @escaping @Sendable (Double) -> Void) async throws -> MotionPrintOutput = { _, _ in
        throw CocoaError(.featureUnsupported)
    }
    /// Live Photo 쌍 영상을 꺼낼 폴더. 편집기를 닫으면 렌더러와 함께 지운다.
    var motionFolder: URL? = nil
    /// 사진 묶음이 바뀌면 렌더러의 묶음을 바꾼다. 옛 묶음은 받지 않는다.
    var update: @Sendable (PrintPhotoSet) async -> Void = { _ in }
    /// Live Photo 쌍 영상의 프레임 수(30fps). 읽지 못하면 nil이다.
    var clipFrames: @Sendable (URL) async -> Int? = { _ in nil }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.url == rhs.url && lhs.photoID == rhs.photoID
    }
}

private extension FilmStillSource {
    init(renderer: FilmStillRenderer, url: URL? = nil, photoID: UUID? = nil) {
        self.init(
            url: url, photoID: photoID,
            duration: { try await renderer.duration() },
            jpeg: { try await renderer.jpeg(at: $0, format: $1, grade: $2, cover: $3) },
            stripJPEG: { try await renderer.stripJPEG($0, format: $1, grade: $2, cover: $3) },
            seriesJPEGs: { try await renderer.seriesJPEGs($0, format: $1, grade: $2, cover: $3) },
            swatches: { try await renderer.swatches(at: $0) },
            thumbnails: { try await renderer.thumbnails(count: $0) },
            motion: { try await renderer.motionPrint($0, progress: $1) },
            motionFolder: renderer.motionDirectory.appendingPathComponent("live", isDirectory: true),
            update: { await renderer.update(photos: $0) },
            clipFrames: { try? await FilmStillRenderer.livePhotoClip($0).frameCount }
        )
    }
}

private enum FilmStillSourceKey: DependencyKey {
    static let liveValue: @Sendable (URL) -> FilmStillSource = { url in
        FilmStillSource(renderer: FilmStillRenderer(url: url), url: url)
    }
}

/// 편집기에서 교체·추가할 사진을 읽는다.
private enum PrintPhotoLoaderKey: DependencyKey {
    static let liveValue: @Sendable (PickedPrintPhoto) async throws -> PrintPhotoSet.Photo = { item in
        try await PrintPhotoSet.loadPhoto(item)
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

    var printPhotoLoader: @Sendable (PickedPrintPhoto) async throws -> PrintPhotoSet.Photo {
        get { self[PrintPhotoLoaderKey.self] }
        set { self[PrintPhotoLoaderKey.self] = newValue }
    }
}

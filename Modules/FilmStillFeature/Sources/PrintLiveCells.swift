import AVFoundation
import ComposableArchitecture
import CoreImage
import DesignSystem
import Models
import SwiftUI
import Synchronization

/// 라이브 포토카드 편집 중의 움직임. 완성 영상을 미리 만들지 않고, 정지 미리보기의 칸마다 그 Live Photo 영상을
/// 소리 없이 반복 재생한다(2026-12-17 사용자 결정). 영상은 저장·공유를 누를 때 같은 배치로 만든다.
/// 칸·구도·색감은 정지 렌더와 같은 함수(`PrintLayoutGeometry.rects`, `PrintPhotoAdjust.photoRect`,
/// `FilmGrade.apply`)로 맞춘다. 영상이 없는 칸(일반 사진, 받지 못한 Live Photo)은 아래의 정지 사진 그대로다.
struct PrintLiveCells: View {
    let store: StoreOf<FilmStillFeature>
    /// 편집기 위에 다른 화면(위치 조정·길이 조절·선택기·공유·완성 알림)이 떠 있으면 멈춘다.
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var userPlaying = false

    var body: some View {
        // 동작 줄이기에서는 재생 버튼을 누를 때만 영상을 띄운다. 그 전에는 아래의 정지 사진이 보인다.
        let shows = !reduceMotion || userPlaying
        let playing = shows && active && scenePhase == .active
        GeometryReader { proxy in
            if shows, let cells = cells(width: proxy.size.width) {
                ForEach(cells) { cell in
                    LiveCellPlayer(url: cell.url, trim: cell.trim, grade: cell.grade, playing: playing)
                        .frame(width: cell.photo.width, height: cell.photo.height)
                        .position(x: cell.photo.midX, y: cell.photo.midY)
                        .frame(width: cell.window.width, height: cell.window.height)
                        .clipped()
                        .position(x: cell.window.midX, y: cell.window.midY)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .overlay {
            if reduceMotion, hasMotion {
                Button {
                    userPlaying.toggle()
                } label: {
                    Image(systemName: userPlaying ? "pause.fill" : "play.fill")
                        .font(ChalNaTypography.title)
                        .foregroundStyle(ChalNaColor.onMedia)
                        .frame(width: 56, height: 56)
                        .background(ChalNaColor.scrim, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(userPlaying ? Text("일시 정지") : Text("재생"))
                .accessibilityIdentifier("filmStill.motionPlay")
            }
        }
    }

    private struct Cell: Identifiable {
        let id: UUID
        let url: URL
        let trim: ClosedRange<Double>?
        let grade: FilmGrade
        /// 미리보기 좌상단을 원점으로 한 칸.
        let window: CGRect
        /// 칸 좌상단을 원점으로 사진이 놓이는 사각형. 칸 밖은 잘린다.
        let photo: CGRect
    }

    private var hasMotion: Bool {
        guard store.isMotionOutput, let clips = store.motion.clips else { return false }
        return store.photoIDs.contains { clips[$0].flatMap { $0 } != nil }
    }

    private func cells(width: CGFloat) -> [Cell]? {
        guard store.isMotionOutput, let photos = store.photos, let clips = store.motion.clips,
              photos.images.count == store.layout.shape.count, width > 0 else { return nil }
        let scale = width / CGFloat(store.format.width)
        let area = PrintLayoutGeometry.area(format: store.format, paper: store.cover.paper)
        let rects = PrintLayoutGeometry.rects(store.layout.shape, aspects: photos.aspects, area: area,
                                              style: store.layout.style)
        guard rects.count == photos.photoIDs.count else { return nil }
        return rects.enumerated().compactMap { index, rect -> Cell? in
            let id = photos.photoIDs[index]
            guard let entry = clips[id], let url = entry else { return nil }
            let window = CGRect(x: rect.minX * scale, y: rect.minY * scale,
                                width: rect.width * scale, height: rect.height * scale)
            let photo = PrintPhotoAdjust.photoRect(store.cellFramings[id] ?? PrintCellFraming(),
                                                   aspect: photos.aspects[index], window: window.size)
            return Cell(id: id, url: url, trim: store.motion.trims[id], grade: store.gradeOverrides[id] ?? store.grade,
                        window: window, photo: photo)
        }
    }
}

private struct LiveCellPlayer: UIViewRepresentable {
    let url: URL
    let trim: ClosedRange<Double>?
    let grade: FilmGrade
    let playing: Bool

    func makeUIView(context: Context) -> LiveCellPlayerView { LiveCellPlayerView() }

    func updateUIView(_ view: LiveCellPlayerView, context: Context) {
        view.show(url, trim: trim, grade: grade, playing: playing)
    }

    static func dismantleUIView(_ view: LiveCellPlayerView, coordinator: ()) {
        view.stop()
    }
}

/// 재생 중에 색감을 바꾸면 다음 프레임부터 바로 반영한다. 영상 합성 처리기는 다른 스레드에서 읽는다.
private final class LiveCellGrade: Sendable {
    private let value = Mutex(FilmGrade())

    var grade: FilmGrade {
        get { value.withLock { $0 } }
        set { value.withLock { $0 = newValue } }
    }
}

/// Live Photo 쌍 영상 한 칸. 사진과 같은 비율로 칸의 사진 사각형을 채우고(가운데 맞춤), `길이 조절` 구간만 반복한다.
final class LiveCellPlayerView: UIView {
    private struct Source: Equatable {
        let url: URL
        let trim: ClosedRange<Double>?
    }

    override class var layerClass: AnyClass { AVPlayerLayer.self }
    private var playerLayer: AVPlayerLayer? { layer as? AVPlayerLayer }
    private let grade = LiveCellGrade()
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var source: Source?
    private var setup: Task<Void, Never>?
    private var playing = false

    func show(_ url: URL, trim: ClosedRange<Double>?, grade: FilmGrade, playing: Bool) {
        self.grade.grade = grade
        self.playing = playing
        playerLayer?.videoGravity = .resizeAspectFill
        let source = Source(url: url, trim: trim)
        if source != self.source {
            stop()
            self.source = source
            let player = AVQueuePlayer()
            player.isMuted = true
            player.preventsDisplaySleepDuringVideoPlayback = false
            playerLayer?.player = player
            self.player = player
            setup = Task { [weak self, box = self.grade] in
                let asset = AVURLAsset(url: url)
                let composition = try? await Self.gradedComposition(asset) { box.grade }
                let range = await Self.timeRange(asset, trim: trim)
                guard let self, !Task.isCancelled, self.source == source, let player = self.player else { return }
                let item = AVPlayerItem(asset: asset)
                item.videoComposition = composition
                self.looper = AVPlayerLooper(player: player, templateItem: item, timeRange: range)
                if self.playing { player.play() }
            }
        }
        if playing { player?.play() } else { player?.pause() }
    }

    func stop() {
        setup?.cancel()
        setup = nil
        player?.pause()
        looper?.disableLooping()
        looper = nil
        playerLayer?.player = nil
        player = nil
        source = nil
    }

    /// 색감은 사진에만 입힌다. 정지 렌더와 같은 함수(`FilmGrade.apply`)이고, 프레임마다 `grade` 를 다시 읽어
    /// 재생 중에 바꾼 색감이 다음 프레임부터 보인다. 쌍 영상의 회전(`preferredTransform`)은 AVFoundation 이 먼저 적용한다
    /// (`LiveCellCompositionTests` 가 회전한 영상으로 확인한다).
    static func gradedComposition(_ asset: AVAsset,
                                  grade: @escaping @Sendable () -> FilmGrade) async throws -> AVVideoComposition {
        try await AVVideoComposition.videoComposition(with: asset, applyingCIFiltersWithHandler: { request in
            let image = request.sourceImage
            request.finish(with: grade().apply(to: image).cropped(to: image.extent), context: nil)
        })
    }

    /// `길이 조절` 구간(쌍 영상 첫 프레임부터의 초)을 영상 시각으로 바꾼다. 없으면 영상 전체다.
    private static func timeRange(_ asset: AVURLAsset, trim: ClosedRange<Double>?) async -> CMTimeRange {
        guard let trim, let track = try? await asset.loadTracks(withMediaType: .video).first,
              let range = try? await track.load(.timeRange), range.start.isNumeric else { return .invalid }
        let start = range.start + CMTime(seconds: trim.lowerBound, preferredTimescale: 600)
        let end = range.start + CMTime(seconds: trim.upperBound, preferredTimescale: 600)
        guard end > start else { return .invalid }
        return CMTimeRange(start: start, end: min(end, range.end))
    }
}

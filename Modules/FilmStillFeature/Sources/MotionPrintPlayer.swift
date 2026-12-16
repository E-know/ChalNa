import AVFoundation
import ComposableArchitecture
import CoreTransferable
import DesignSystem
import SwiftUI
import UniformTypeIdentifiers

/// 저장·공유할 MP4 파일 자체를 소리 없이 반복 재생한다.
/// 0번 프레임이 정지 미리보기와 같아서 준비되기 전에는 아래의 정지 사진이 그대로 보인다.
struct MotionPrintPlayer: View {
    let page: MotionPrintOutput.Page
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var userPlaying = false

    var body: some View {
        MotionPlayerLayer(url: page.url, playing: scenePhase == .active && (!reduceMotion || userPlaying))
            .accessibilityHidden(true)
            .overlay {
                if reduceMotion {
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
            .onChange(of: page.url) { _, _ in userPlaying = false }
    }
}

private struct MotionPlayerLayer: UIViewRepresentable {
    let url: URL
    let playing: Bool

    func makeUIView(context: Context) -> MotionPlayerView { MotionPlayerView() }

    func updateUIView(_ view: MotionPlayerView, context: Context) {
        view.show(url, playing: playing)
    }

    static func dismantleUIView(_ view: MotionPlayerView, coordinator: ()) {
        view.stop()
    }
}

final class MotionPlayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    private var playerLayer: AVPlayerLayer? { layer as? AVPlayerLayer }
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var url: URL?

    func show(_ url: URL, playing: Bool, gravity: AVLayerVideoGravity = .resizeAspect) {
        playerLayer?.videoGravity = gravity
        if url != self.url {
            stop()
            let player = AVQueuePlayer()
            player.isMuted = true
            player.preventsDisplaySleepDuringVideoPlayback = false
            looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
            playerLayer?.player = player
            self.player = player
            self.url = url
        }
        if playing { player?.play() } else { player?.pause() }
    }

    func stop() {
        player?.pause()
        looper?.disableLooping()
        looper = nil
        playerLayer?.player = nil
        player = nil
        url = nil
    }
}

/// 필름 미리보기 좌상단의 움직임 칩. 화면에만 있고 출력에 그리지 않는다.
/// 라이브 포토카드에는 없다 — Live Photo 영상은 늘 재생한다.
struct MotionChip: View {
    let store: StoreOf<FilmStillFeature>

    var body: some View {
        if store.photos == nil, store.canMove {
            let isOn = store.motion.isOn
            Button {
                store.send(.motionToggled)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: isOn ? "livephoto" : "livephoto.slash")
                        .font(ChalNaTypography.caption)
                        .accessibilityHidden(true)
                    Text(isOn ? LocalizedStringKey("움직임") : "멈춤")
                        .font(ChalNaTypography.label)
                        .lineLimit(1)
                }
                .foregroundStyle(ChalNaColor.onMedia)
                .padding(.horizontal, 10)
                .frame(minHeight: 26)
                .background(ChalNaColor.scrim, in: Capsule())
                .fixedSize()
                .chalNaHitTarget()
            }
            .buttonStyle(.plain)
            // 큰 글자에서도 사진의 절반을 덮지 않도록 칩만 상한을 둔다.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .disabled(store.saveStatus == .saving || store.motion.isLoading)
            .accessibilityLabel(Text("움직이는 사진"))
            .accessibilityValue(isOn ? Text("켬") : Text("끔"))
            .accessibilityAddTraits(.isToggle)
            .accessibilityIdentifier("filmStill.motion")
            .padding(.horizontal, 8)
        }
    }
}

/// 한 장은 `ChalNa.mp4`, 연작은 `ChalNa-01.mp4`… 로 공유한다. 미리보기는 0번 프레임 JPEG다.
struct SharedMotion: Transferable {
    let url: URL
    let poster: Data
    let filename: String

    static func items(_ output: MotionPrintOutput) -> [Self] {
        let pages = output.pages
        return pages.enumerated().map { index, page in
            SharedMotion(url: page.url, poster: page.poster,
                         filename: pages.count == 1 ? "ChalNa.mp4" : "ChalNa-0\(index + 1).mp4")
        }
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .mpeg4Movie) { value in
            SentTransferredFile(value.url)
        }
        .suggestedFileName { $0.filename }
    }
}

import SwiftUI
import AppCore
import AVFoundation
import UIKit
import ComposableArchitecture
import DesignSystem
import PhotosService
import Models

/// 정지 사진은 고정된 화면으로, Live Photo와 동영상은 반복 재생으로 보여준다.
struct MediaPreviewSheet: View {
    let asset: PhotoLibraryAsset
    let store: StoreOf<MediaPickerFeature>

    @State private var controller = PreviewPlaybackController()

    /// 시트가 떠 있는 동안 store에서 reactively 읽는 미디어 상태.
    private var media: MediaLoadState {
        store.media[asset.id] ?? MediaLoadState(kind: asset.kind)
    }

    var body: some View {
        ZStack {
            ChalNaColor.surfaceRaised.ignoresSafeArea()

            VStack(alignment: .leading, spacing: 16) {
                metaRow
                stage
                hint
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(ChalNaRadius.lg)
        .presentationBackground(ChalNaColor.surfaceRaised)
        .onAppear { startIfPossible() }
        .onDisappear { controller.stop() }
        .onChange(of: media.videoURL) { _, _ in startIfPossible() }
    }

    // MARK: - Meta

    private var metaRow: some View {
        HStack(spacing: 8) {
            switch media.kind {
            case .livePhoto: ChalNaTag("LIVE", variant: .live)
            case .video:     ChalNaTag("VIDEO", variant: .video, icon: .video)
            case .image:
                ChalNaTag(String(localized: "사진", bundle: AppLocalization.bundle, locale: AppLocalization.locale))
            case .unknown: EmptyView()
            }

            if let duration = media.duration, duration.isFinite, duration > 0 {
                // 문자열에 한글 '초'(ja 는 '秒')가 들어가므로 mono 를 쓸 수 없다 —
                // SF Mono 에 해당 글리프가 없어 폴백되며 자간·베이스라인이 어긋난다.
                // 이것이 감사 #11 이 지적한 바로 그 증상이고, mono 토큰의 문서 계약도
                // "한글에 쓰지 않는다" 로 못박고 있다.
                Text(String(format: String(localized: "%.1f초", bundle: AppLocalization.bundle, locale: AppLocalization.locale), duration))
                    .font(ChalNaTypography.label)
                    .foregroundColor(ChalNaColor.textSecondary)
            }

            Spacer()
        }
    }

    // MARK: - Preview

    private var stage: some View {
        ZStack {
            ChalNaColor.canvas

            if media.didFailTimelinePreparation {
                failureContent
            } else if media.isLoading {
                thumbnailImage.chalNaLoading("장면을 불러오는 중이에요")
            } else if media.kind == .image {
                thumbnailImage
                    .accessibilityLabel("사진")
            } else {
                Button { controller.toggle() } label: {
                    ZStack {
                        PreviewPlayerLayerView(player: controller.player)
                        if !controller.isPlaying { pausedOverlay }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(controller.isPlaying ? LocalizedStringKey("재생 중. 탭하면 멈춰요") : LocalizedStringKey("일시정지. 탭하면 재생돼요"))
            }
        }
        .aspectRatio(stageAspectRatio, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: ChalNaRadius.md, style: .continuous))
        .frame(maxWidth: .infinity, maxHeight: 380)
    }

    private var pausedOverlay: some View {
        Circle()
            .fill(ChalNaColor.surfaceRaised.opacity(0.92))
            .frame(width: 64, height: 64)
            .overlay(ChalNaIcon(.play, size: 26).foregroundColor(ChalNaColor.textPrimary).offset(x: 2))
    }

    private var failureContent: some View {
        VStack(spacing: 10) {
            thumbnailImage
            Text("장면을 불러오지 못했어요")
                .font(ChalNaTypography.label)
                .foregroundColor(ChalNaColor.textPrimary)
        }
        .padding(16)
    }

    @ViewBuilder
    private var thumbnailImage: some View {
        if let data = media.thumbnail, let ui = UIImage(data: data) {
            Image(uiImage: ui).resizable().scaledToFit()
                .overlay {
                    if media.isLoading { ProgressView().tint(ChalNaColor.accent) }
                }
        } else if media.isLoading {
            ChalNaSkeleton(radius: 0)
        } else {
            ChalNaColor.surface
        }
    }

    @ViewBuilder
    private var hint: some View {
        if media.isReadyForTimeline {
            Text(media.kind == .image ? LocalizedStringKey("사진 한 장은 소리 없이 3초 동안 보여요.") : LocalizedStringKey("영상을 탭하면 재생/일시정지돼요."))
                .font(ChalNaTypography.caption)
                .foregroundColor(ChalNaColor.textSecondary)
        }
    }

    // MARK: - Derived

    private var stageAspectRatio: CGFloat {
        if let size = media.displaySize, size.width > 0, size.height > 0 {
            return size.width / size.height
        }
        if asset.pixelSize.width > 0, asset.pixelSize.height > 0 {
            return asset.pixelSize.width / asset.pixelSize.height
        }
        return 3.0 / 4.0
    }

    private func startIfPossible() {
        guard media.kind.hasMotion, media.isReadyForTimeline, let url = media.videoURL, let duration = media.duration else {
            controller.stop()
            return
        }
        controller.start(url: url, duration: duration, sourceStart: media.sourceStart)
    }
}

// MARK: - Playback controller

/// 미리보기용 단일 AVPlayer 루프 재생 컨트롤러. GCD 미사용 — 종료 감지는 NotificationCenter만 사용.
@Observable
final class PreviewPlaybackController {
    let player = AVPlayer()
    private(set) var isPlaying = false

    private var endObserver: NSObjectProtocol?
    private var currentURL: URL?
    private var currentRange: CMTimeRange?

    func start(url: URL, duration: TimeInterval, sourceStart: TimeInterval = 0) {
        let start = CMTime(seconds: sourceStart, preferredTimescale: 60_000)
        let end = CMTime(seconds: sourceStart + duration, preferredTimescale: 60_000)
        let range = CMTimeRange(start: start, end: end)
        if currentURL == url, currentRange == range, player.currentItem != nil {
            player.playWithFilmAudio()
            isPlaying = true
            return
        }
        stop()
        currentURL = url
        currentRange = range

        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let item = AVPlayerItem(asset: asset)
        item.forwardPlaybackEndTime = range.end
        player.replaceCurrentItem(with: item)
        player.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero)
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            guard let self, isPlaying, player.currentItem === item else { return }
            player.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero)
            player.playWithFilmAudio()
        }
        player.playWithFilmAudio()
        isPlaying = true
    }

    func toggle() {
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            player.playWithFilmAudio()
            isPlaying = true
        }
    }

    func stop() {
        player.pause()
        isPlaying = false
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = nil
        player.replaceCurrentItem(with: nil)
        currentURL = nil
        currentRange = nil
    }

    deinit {
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
    }
}

// MARK: - AVPlayerLayer 래퍼 (TimelineFeature PlayerLayerView 의 로컬 미러)

private struct PreviewPlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PreviewPlayerHostView {
        let view = PreviewPlayerHostView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: PreviewPlayerHostView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }
}

private final class PreviewPlayerHostView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

// MARK: - Preview

#Preview("MediaPreviewSheet — 영상 없음") {
    let asset = PhotoLibraryAsset(id: "p1", kind: .livePhoto, capturedAt: nil, pixelSize: .zero)
    var state = MediaPickerFeature.State(source: .photoLibrary)
    state.photoAssets = [asset]
    state.selectedAssetIDs = [asset.id]
    var loaded = MediaLoadState(kind: .livePhoto)
    loaded.videoFailed = true   // 캔버스엔 실제 영상 URL이 없으니 실패 상태로 시각 검증
    loaded.duration = 1.5
    state.media[asset.id] = loaded

    return Color.clear.sheet(isPresented: .constant(true)) {
        MediaPreviewSheet(
            asset: asset,
            store: Store(initialState: state) { MediaPickerFeature() }
        )
    }
}

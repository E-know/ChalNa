import AppCore
import AVFoundation
import DesignSystem
import Models
import SwiftUI

struct ClipTrimView: View {
    enum SaveAction { case update, add }

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    let clip: Clip
    let onCommit: (SaveAction, ClosedRange<TimeInterval>, Data?) -> Void
    let onCancel: () -> Void

    @State private var draft: Clip
    @State private var player = AVPlayer()
    @State private var item: AVPlayerItem?
    @State private var thumbnails = Array<CGImage?>(repeating: nil, count: ChalNaTrimStrip.frameCount)
    private let fallbackThumbnail: CGImage?
    @State private var aspect: CGFloat = 9.0 / 16
    @State private var ready = false
    @State private var failed = false
    @State private var playing = false
    @State private var playhead: TimeInterval
    @State private var resumeAfterScrub: Bool?
    @State private var timeObserver: Any?
    @State private var pendingSave: SaveAction?
    @State private var seekTask: Task<Void, Never>?
    @State private var requestedSeek: CMTime?

    init(clip: Clip, onCommit: @escaping (SaveAction, ClosedRange<TimeInterval>, Data?) -> Void, onCancel: @escaping () -> Void) {
        self.clip = clip
        self.onCommit = onCommit
        self.onCancel = onCancel
        fallbackThumbnail = clip.thumbnailData.flatMap { UIImage(data: $0)?.cgImage }
        _draft = State(initialValue: clip)
        _playhead = State(initialValue: clip.trimRange.lowerBound)
    }

    var body: some View {
        Group {
            if failed {
                Text("동영상을 불러올 수 없어요.").multilineTextAlignment(.center)
            } else if let item {
                let layout = verticalSizeClass == .compact
                    ? AnyLayout(HStackLayout(spacing: 24))
                    : AnyLayout(VStackLayout(spacing: 16))
                layout {
                    preview
                    controls
                }
                .padding(.vertical, 16)
                .onReceive(item.publisher(for: \.status).receive(on: DispatchQueue.main)) { status in
                    ready = status == .readyToPlay
                    if status == .failed { stop(); failed = true }
                }
                .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime, object: item)) { _ in
                    guard playing, seekTask == nil else { return }
                    playhead = draft.trimRange.upperBound
                    playing = false
                }
                .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemFailedToPlayToEndTime, object: item)) { _ in
                    stop()
                    failed = true
                }
            } else {
                ChalNaTrimSkeleton(aspect: aspect, horizontal: verticalSizeClass == .compact)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 24)
        .foregroundStyle(ChalNaColor.textPrimary)
        .chalNaScreen()
        .navigationTitle("동영상 자르기")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("취소", systemImage: "xmark") {
                    pendingSave = nil
                    stop()
                    onCancel()
                }
                .accessibilityIdentifier("trim.cancel")
            }
            ToolbarItem(placement: donePlacement) {
                Button("완료", systemImage: "checkmark") { pendingSave = .update }
                    .tint(ChalNaColor.accent)
                    .disabled(!ready || failed || pendingSave != nil)
                    .accessibilityIdentifier("trim.done")
            }
        }
        .task { await prepare() }
        .task(id: pendingSave) { if let pendingSave { await commit(pendingSave) } }
        .onDisappear {
            pendingSave = nil
            stop()
            seekTask?.cancel()
            seekTask = nil
            requestedSeek = nil
            if let timeObserver {
                player.removeTimeObserver(timeObserver)
                self.timeObserver = nil
            }
            player.currentItem?.cancelPendingSeeks()
            player.replaceCurrentItem(with: nil)
        }
    }

    private var donePlacement: ToolbarItemPlacement {
        if #available(iOS 27.0, *) { return .topBarPinnedTrailing }
        return .confirmationAction
    }

    private var preview: some View {
        PlayerLayerView(player: player)
            .aspectRatio(aspect, contentMode: .fit)
            .background(ChalNaColor.canvas)
            .clipShape(RoundedRectangle(cornerRadius: ChalNaRadius.xs))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityHidden(true)
    }

    private var controls: some View {
        let inlineAdd = horizontalSizeClass == .regular && verticalSizeClass != .compact
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { togglePlayback() } label: {
                    ChalNaIcon(playing ? .pause : .play, size: 16, weight: .semibold)
                        .foregroundStyle(ChalNaColor.onAccent)
                        .frame(width: 44, height: 44)
                        .background(ChalNaColor.accentFill, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(playing ? Text("일시정지") : Text("선택 구간 재생"))
                .accessibilityIdentifier("trim.play")
                Text("선택 길이").font(ChalNaTypography.label).foregroundStyle(ChalNaColor.textSecondary)
                Spacer(minLength: 4)
                Text(verbatim: chalNaClock(draft.duration)).font(ChalNaTypography.title).monospacedDigit()
                    .accessibilityIdentifier("trim.duration")
                if inlineAdd { addClipButton(fillWidth: false) }
            }
            ChalNaTrimStrip(range: draft.trimRange, duration: draft.sourceDuration, playhead: playhead,
                          thumbnails: thumbnails, fallbackThumbnail: fallbackThumbnail, onScrub: scrub) { edge, time in
                switch edge {
                case .start: draft.setTrimStart(time)
                case .end: draft.setTrimEnd(time)
                }
                stop()
                seekPreview(to: edge == .start ? draft.trimRange.lowerBound : draft.trimRange.upperBound)
            }
            if !inlineAdd {
                addClipButton(fillWidth: true).padding(.top, 12)
            }
        }
        .padding(.bottom, 8)
        .disabled(!ready || pendingSave != nil)
    }

    private func addClipButton(fillWidth: Bool) -> some View {
        Button("새 클립으로 추가") { pendingSave = .add }
            .buttonStyle(.chalNa(.secondary, size: .lg, fillWidth: fillWidth))
            .accessibilityIdentifier("trim.add")
    }

    private func prepare() async {
        guard let url = clip.videoURL, clip.sourceDuration.isFinite, clip.sourceDuration > 0 else { failed = true; return }
        do {
            let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            guard try await asset.load(.isPlayable), let track = try await asset.loadTracks(withMediaType: .video).first else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let size = try await track.load(.naturalSize)
            let transformed = size.applying(try await track.load(.preferredTransform))
            try Task.checkCancellation()
            if transformed.height != 0 { aspect = abs(transformed.width / transformed.height) }
            let newItem = AVPlayerItem(asset: asset)
            item = newItem
            player.replaceCurrentItem(with: newItem)
            seekPreview(to: draft.trimRange.lowerBound)
            let interval = CMTime(value: 1, timescale: FilmVideoOutput.framesPerSecond)
            timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { _ in
                MainActor.assumeIsolated {
                    if playing { updatePlaybackPosition() }
                }
            }
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 144, height: 144)
            let count = ChalNaTrimStrip.frameCount
            // Bound the allowed seek error to one tile, so neighboring tiles represent different moments.
            let tolerance = cmTime(clip.sourceDuration / Double(count * 2))
            generator.requestedTimeToleranceBefore = tolerance
            generator.requestedTimeToleranceAfter = tolerance
            for index in 0..<count {
                let time = clip.sourceDuration * (Double(index) + 0.5) / Double(count)
                let result = try? await generator.image(at: fileTime(time))
                try Task.checkCancellation()
                thumbnails[index] = result?.image
            }
        } catch {
            if !Task.isCancelled { stop(); failed = true }
        }
    }

    private func togglePlayback() {
        if playing {
            updatePlaybackPosition()
            stop()
        } else {
            play(from: playhead >= draft.trimRange.upperBound ? draft.trimRange.lowerBound : playhead)
        }
    }

    private func play(from time: TimeInterval) {
        guard let item else { return }
        item.forwardPlaybackEndTime = fileTime(draft.trimRange.upperBound)
        playhead = time
        playing = true
        requestSeek(to: fileTime(time))
    }

    private func updatePlaybackPosition() {
        let time = player.currentTime()
        guard player.rate > 0, time.isNumeric else { return }
        playhead = min(max(time.seconds - clip.sourceStart, draft.trimRange.lowerBound), draft.trimRange.upperBound)
    }

    private func stop() {
        player.pause()
        playing = false
    }

    private func scrub(to time: TimeInterval, phase: ChalNaTrimStrip.ScrubPhase) {
        if phase == .cancelled {
            resumeAfterScrub = nil
            return
        }
        if resumeAfterScrub == nil {
            resumeAfterScrub = playing
            stop()
        }
        seekPreview(to: time)
        if phase == .ended {
            let resume = resumeAfterScrub == true && playhead < draft.trimRange.upperBound
            resumeAfterScrub = nil
            if resume { play(from: playhead) }
        }
    }

    private func seekPreview(to time: TimeInterval) {
        let range = draft.trimRange
        playhead = min(max(time, range.lowerBound), range.upperBound)
        item?.forwardPlaybackEndTime = .invalid
        // The end marker represents the exclusive boundary. Show the last kept frame there.
        let frameTime = min(playhead, max(range.lowerBound, range.upperBound - 1.0 / 600))
        requestSeek(to: fileTime(frameTime))
    }

    private func requestSeek(to time: CMTime) {
        // Finish decoding the current frame before seeking to the newest drag position.
        requestedSeek = time
        guard seekTask == nil else { return }
        seekTask = Task { @MainActor in
            guard !Task.isCancelled else { return }
            while let target = requestedSeek {
                requestedSeek = nil
                let reached = await player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
                guard !Task.isCancelled else { return }
                if let newer = requestedSeek, newer != target { continue }
                requestedSeek = nil
                if playing {
                    if reached { player.playWithFilmAudio() } else { playing = false }
                }
            }
            seekTask = nil
        }
    }

    private func commit(_ action: SaveAction) async {
        guard pendingSave == action, !Task.isCancelled, ready, !failed else { return }
        stop()
        let range = draft.trimRange
        guard range.lowerBound != clip.trimRange.lowerBound, let asset = item?.asset else {
            onCommit(action, range, nil)
            return
        }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 620)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let start = fileTime(range.lowerBound)
        var image = try? await generator.image(at: start).image
        guard pendingSave == action, !Task.isCancelled else { return }
        if image == nil {
            // A variable-frame-rate source can lack a decodable sample exactly at the boundary.
            generator.requestedTimeToleranceAfter = cmTime(max(0, range.upperBound - range.lowerBound - 1.0 / 600))
            image = try? await generator.image(at: start).image
        }
        guard pendingSave == action, !Task.isCancelled, !failed else { return }
        let jpeg = image.flatMap { UIImage(cgImage: $0).jpegData(compressionQuality: 0.8) }
        onCommit(action, range, jpeg)
    }

    /// 편집기의 상대 시각만 원본 시각으로 변환한다. 탐색 허용 오차는 길이이므로 변환하지 않는다.
    private func fileTime(_ seconds: TimeInterval) -> CMTime {
        cmTime(clip.fileTime(for: seconds))
    }

    private func cmTime(_ seconds: TimeInterval) -> CMTime {
        CMTime(seconds: seconds, preferredTimescale: 60_000)
    }
}

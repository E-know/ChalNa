import AVFoundation
import DesignSystem
import SwiftUI

/// `길이 조절`의 구간 계산. 시각은 쌍 영상의 영상 트랙 시작부터의 초다(렌더러의 프레임 번호와 같은 기준).
enum LivePhotoTrimRange {
    /// 움직이는 인화가 반복하려면 주기 1초와 끝을 잇는 겹침 0.4초가 필요하다.
    static let minimum = Double(MotionLoop.minPeriod + MotionLoop.crossfade) / Double(MotionLoop.fps)

    static func canTrim(duration: Double) -> Bool { duration.isFinite && duration >= minimum }

    /// 화면을 열 때의 구간. 저장한 구간이 없거나 영상과 맞지 않으면 전체다.
    static func initial(_ stored: ClosedRange<Double>?, duration: Double) -> ClosedRange<Double> {
        let all = 0...max(0, duration)
        guard let stored, stored.lowerBound >= 0, stored.upperBound <= duration,
              stored.upperBound - stored.lowerBound >= minimum - 1e-9 else { return all }
        return stored
    }

    /// 한쪽 끝을 옮긴다. 다른 끝은 그대로 두고 최소 길이를 지킨다.
    static func moving(_ edge: ChalNaTrimStrip.Edge, to time: Double, in range: ClosedRange<Double>,
                       duration: Double) -> ClosedRange<Double> {
        guard time.isFinite, canTrim(duration: duration) else { return range }
        switch edge {
        case .start:
            let start = min(max(0, time), range.upperBound - minimum)
            return max(0, start)...range.upperBound
        case .end:
            let end = max(min(duration, time), range.lowerBound + minimum)
            return range.lowerBound...min(duration, end)
        }
    }

    /// 움직이는 인화가 이 구간에서 반복하는 길이(초). 렌더러와 같은 규칙(`MotionLoop.livePeriod(frames:)`)으로
    /// 구간 길이를 가장 가까운 0.5초로 맞춘 값이다. 반복할 수 없을 만큼 짧으면 nil.
    static func loopSeconds(_ range: ClosedRange<Double>) -> Double? {
        let frames = MotionClip.frames(trim: range, frameCount: .max).count
        return MotionLoop.livePeriod(frames: frames).map { Double($0) / Double(MotionLoop.fps) }
    }

    /// 편집기에 남길 값. 영상 전체와 한 프레임 안쪽으로 같으면 nil(전체)이다.
    static func stored(_ range: ClosedRange<Double>, duration: Double) -> ClosedRange<Double>? {
        let frame = 1 / Double(MotionLoop.fps)
        return range.lowerBound < frame && range.upperBound > duration - frame ? nil : range
    }
}

/// 라이브 포토카드의 `길이 조절`. 필름의 `동영상 자르기`처럼 필름띠의 양 끝을 끌어 Live Photo 쌍 영상에서
/// 반복할 구간을 고른다. 움직이는 인화에는 소리가 없어 미리보기도 소리 없이 재생한다.
struct LivePhotoTrimView: View {
    private enum Phase { case loading, ready, failed, tooShort }

    @Environment(\.dismiss) private var dismiss
    let trim: FilmStillFeature.LivePhotoTrim
    let apply: (ClosedRange<Double>?) -> Void

    @State private var player = AVPlayer()
    @State private var item: AVPlayerItem?
    @State private var phase = Phase.loading
    /// 영상 트랙의 시작 시각. 구간의 0초다.
    @State private var origin = CMTime.zero
    @State private var duration: Double = 0
    @State private var range: ClosedRange<Double> = 0...0
    @State private var playhead: Double = 0
    @State private var playing = false
    @State private var resumeAfterScrub: Bool?
    @State private var thumbnails = [CGImage?](repeating: nil, count: ChalNaTrimStrip.frameCount)
    @State private var aspect: CGFloat = 3.0 / 4
    @State private var seekTask: Task<Void, Never>?
    @State private var requestedSeek: CMTime?

    var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case .loading:
                    ChalNaTrimSkeleton(aspect: aspect)
                case .failed:
                    Text("영상을 불러올 수 없어요.").multilineTextAlignment(.center)
                case .tooShort:
                    Text("이 Live Photo는 너무 짧아 길이를 조절할 수 없어요.").multilineTextAlignment(.center)
                case .ready:
                    VStack(spacing: 16) {
                        preview
                        controls
                    }
                    .padding(.vertical, 16)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 24)
            .font(ChalNaTypography.body)
            .foregroundStyle(ChalNaColor.textPrimary)
            .chalNaScreen()
            .navigationTitle("길이 조절")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소", systemImage: "xmark") {
                        stop()
                        dismiss()
                    }
                    .accessibilityIdentifier("trim.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("완료", systemImage: "checkmark") {
                        stop()
                        apply(LivePhotoTrimRange.stored(range, duration: duration))
                        dismiss()
                    }
                    .tint(ChalNaColor.accent)
                    .disabled(phase != .ready)
                    .accessibilityIdentifier("trim.done")
                }
            }
        }
        .task { await prepare() }
        .task(id: playing) { await followPlayback() }
        .onDisappear {
            stop()
            seekTask?.cancel()
            seekTask = nil
            requestedSeek = nil
            player.replaceCurrentItem(with: nil)
        }
    }

    private var preview: some View {
        TrimPlayerLayer(player: player)
            .aspectRatio(aspect, contentMode: .fit)
            .background(ChalNaColor.canvas)
            .clipShape(RoundedRectangle(cornerRadius: ChalNaRadius.xs))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityHidden(true)
    }

    private var controls: some View {
        VStack(spacing: 12) {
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
                Text("반복 길이").font(ChalNaTypography.label).foregroundStyle(ChalNaColor.textSecondary)
                Spacer(minLength: 4)
                // 고른 구간 길이가 아니라 카드에서 실제로 반복하는 0.5초 단위 길이를 보인다.
                Text("\(FilmStillView.loopSeconds(LivePhotoTrimRange.loopSeconds(range) ?? 0))초")
                    .font(ChalNaTypography.title).monospacedDigit()
                    .accessibilityIdentifier("trim.duration")
            }
            ChalNaTrimStrip(range: range, duration: duration, playhead: playhead, thumbnails: thumbnails,
                            onScrub: scrub) { edge, time in
                range = LivePhotoTrimRange.moving(edge, to: time, in: range, duration: duration)
                stop()
                seekPreview(to: edge == .start ? range.lowerBound : range.upperBound)
            }
            HStack(spacing: 8) {
                Text("움직이는 인화가 이 구간에서 0.5초 단위로 가장 길게 반복해요")
                    .font(ChalNaTypography.caption)
                    .foregroundStyle(ChalNaColor.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if LivePhotoTrimRange.stored(range, duration: duration) != nil {
                    Button("전체 길이로") {
                        range = 0...duration
                        stop()
                        seekPreview(to: 0)
                    }
                    .buttonStyle(.chalNa(.ghost, size: .sm))
                    .accessibilityIdentifier("trim.reset")
                }
            }
            .frame(minHeight: 36)
        }
        .padding(.bottom, 8)
    }

    // MARK: - 불러오기

    private func prepare() async {
        do {
            let asset = AVURLAsset(url: trim.url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            guard try await asset.load(.isPlayable), let track = try await asset.loadTracks(withMediaType: .video).first
            else { throw CocoaError(.fileReadCorruptFile) }
            let timeRange = try await track.load(.timeRange)
            let size = try await track.load(.naturalSize).applying(try await track.load(.preferredTransform))
            try Task.checkCancellation()
            guard timeRange.start.isNumeric, timeRange.duration.isNumeric else { throw CocoaError(.fileReadCorruptFile) }
            origin = timeRange.start
            duration = timeRange.duration.seconds
            guard LivePhotoTrimRange.canTrim(duration: duration) else {
                phase = .tooShort
                return
            }
            if size.height != 0 { aspect = abs(size.width / size.height) }
            range = LivePhotoTrimRange.initial(trim.range, duration: duration)
            let newItem = AVPlayerItem(asset: asset)
            item = newItem
            player.isMuted = true
            player.replaceCurrentItem(with: newItem)
            phase = .ready
            seekPreview(to: range.lowerBound)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 144, height: 144)
            let count = ChalNaTrimStrip.frameCount
            // 칸마다 다른 순간이 보이도록 허용 오차를 칸 하나로 묶는다.
            let tolerance = CMTime(seconds: duration / Double(count * 2), preferredTimescale: 60_000)
            generator.requestedTimeToleranceBefore = tolerance
            generator.requestedTimeToleranceAfter = tolerance
            for index in 0..<count {
                let time = duration * (Double(index) + 0.5) / Double(count)
                let result = try? await generator.image(at: fileTime(time))
                try Task.checkCancellation()
                thumbnails[index] = result?.image
            }
        } catch {
            if !Task.isCancelled, phase != .ready { phase = .failed }
        }
    }

    // MARK: - 재생

    private func togglePlayback() {
        if playing {
            stop()
        } else {
            play(from: playhead >= range.upperBound - 0.05 ? range.lowerBound : playhead)
        }
    }

    private func play(from time: Double) {
        guard let item else { return }
        item.forwardPlaybackEndTime = fileTime(range.upperBound)
        playhead = time
        playing = true
        requestSeek(to: fileTime(time))
    }

    private func stop() {
        player.pause()
        playing = false
    }

    /// 재생하는 동안 재생 머리를 따라 옮기고, 구간 끝에서 멈추면 끝에 둔다.
    private func followPlayback() async {
        guard playing else { return }
        var started = false
        while playing, !Task.isCancelled {
            let time = player.currentTime()
            if player.rate > 0 {
                started = true
                if time.isNumeric {
                    playhead = min(max((time - origin).seconds, range.lowerBound), range.upperBound)
                }
            } else if started, seekTask == nil {
                playhead = range.upperBound
                playing = false
                return
            }
            try? await Task.sleep(for: .milliseconds(33))
        }
    }

    private func scrub(to time: Double, phase: ChalNaTrimStrip.ScrubPhase) {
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
            let resume = resumeAfterScrub == true && playhead < range.upperBound
            resumeAfterScrub = nil
            if resume { play(from: playhead) }
        }
    }

    private func seekPreview(to time: Double) {
        playhead = min(max(time, range.lowerBound), range.upperBound)
        item?.forwardPlaybackEndTime = .invalid
        // 끝 표시는 그 시각을 넣지 않는 경계다. 끝에서는 마지막으로 남는 프레임을 보인다.
        let frameTime = min(playhead, max(range.lowerBound, range.upperBound - 1.0 / 600))
        requestSeek(to: fileTime(frameTime))
    }

    /// 지금 프레임을 다 그린 뒤 가장 최근에 끈 위치로 간다.
    private func requestSeek(to time: CMTime) {
        requestedSeek = time
        guard seekTask == nil else { return }
        seekTask = Task { @MainActor in
            while let target = requestedSeek, !Task.isCancelled {
                requestedSeek = nil
                let reached = await player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
                guard !Task.isCancelled else { return }
                if let newer = requestedSeek, newer != target { continue }
                requestedSeek = nil
                if playing {
                    if reached { player.play() } else { playing = false }
                }
            }
            seekTask = nil
        }
    }

    private func fileTime(_ seconds: Double) -> CMTime {
        origin + CMTime(seconds: seconds, preferredTimescale: 60_000)
    }
}

/// 쌍 영상 미리보기. 영상 비율 그대로의 상자에 놓아 잘리지 않는다.
private struct TrimPlayerLayer: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> TrimPlayerView {
        let view = TrimPlayerView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ view: TrimPlayerView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }
}

final class TrimPlayerView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

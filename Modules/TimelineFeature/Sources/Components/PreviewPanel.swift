import SwiftUI
import ComposableArchitecture
import AppCore
import Models
import DesignSystem

/// 영상 프리뷰 패널.
///
/// **고정 높이를 갖지 않는다** — 부모(TimelineView)가 준 공간을 채우고
/// `ChalNaCanvas` 가 9:16 으로 aspect-fit 한다. 이것이 SE 세로 예산의 핵심이다.
/// (기존에는 `previewHeight = 300` 고정이라 SE 에서 세로가 넘쳤다)
struct PreviewPanel: View {
    private static let render = CGSize(width: 1080, height: 1920)

    @Environment(EditSession.self) private var session
    @Dependency(\.filmOutputResolution) private var outputResolution

    let store: StoreOf<TimelineFeature>
    let playback: ClipPlaybackController

    private var currentRotation: ClipRotation {
        guard let id = store.currentClip?.id else { return .r0 }
        return session.rotation(for: id)
    }

    private var currentLabel: ClipLabel {
        guard let id = store.currentClip?.id else { return .default }
        return session.label(for: id)
    }

    var body: some View {
        ChalNaCanvas(cornerRadius: ChalNaRadius.xxs) { box in
            clipContent(box: box)
        } overlay: { box in
            ZStack {
                autoLabelsOverlay(box: box)
                labelOverlay(box: box)
                if let lyrics = session.lyrics, store.playheadSeconds < store.totalDuration,
                   let text = lyrics.text(at: store.playheadSeconds) {
                    LyricsOverlay(text: text, box: box, renderSize: outputResolution.get().renderSize)
                        .equatable()
                        .allowsHitTesting(false)
                }
            }
        }
        .accessibilityIdentifier("timeline.preview")
    }

    // MARK: - Clip content

    @ViewBuilder
    private func clipContent(box: CGSize) -> some View {
        if let clip = store.currentClip {
            let transform = session.transform(for: clip.id)
            let rrect = ClipFraming.resolvedRect(
                display: clip.displaySize ?? CGSize(width: 9, height: 16),
                rotation: currentRotation,
                render: Self.render,
                transform: transform
            )
            let factor = box.width / Self.render.width

            RotatableContent(rotation: currentRotation) {
                if clip.videoURL != nil && playback.hasVideo {
                    PlayerLayerView(player: playback.player)
                } else {
                    clip.thumbnailView(contentMode: .fill)
                }
            }
            .frame(width: rrect.width * factor, height: rrect.height * factor)
            .position(x: rrect.midX * factor, y: rrect.midY * factor)
        }
    }

    // MARK: - Overlays

    /// 자동 시간/날짜 라벨을 출력과 동일하게 표시(읽기 전용).
    /// 자동 라벨은 크롭 상태와 무관하게 항상 캔버스 전체 기준으로 앉는다(합성의 `placedRect` 가
    /// 늘 캔버스 전체인 것과 같은 이유) — 그래서 캔버스 박스를 그대로 renderSize 로 넘긴다.
    @ViewBuilder
    private func autoLabelsOverlay(box: CGSize) -> some View {
        if let clip = store.currentClip, clip.hasCaptureDate {
            AutoLabelsOverlay(box: box, capturedAt: clip.capturedAt)
                .frame(width: box.width, height: box.height)
                .allowsHitTesting(false)
        }
    }

    /// 현재 클립 라벨을 에디터와 동일한 정규화 좌표·렌더러로 표시(WYSIWYG).
    @ViewBuilder
    private func labelOverlay(box: CGSize) -> some View {
        let label = currentLabel
        if store.currentClip != nil, label.isVisible {
            ClipLabelText(label: label, fontPx: label.fontPx(canvasHeight: box.height))
                .position(x: label.position.x * box.width,
                          y: label.position.y * box.height)
                .frame(width: box.width, height: box.height)
                .allowsHitTesting(false)
        }
    }

}

/// 재생 시간이 바뀌어도 같은 줄은 다시 그리지 않는다.
private struct LyricsOverlay: View, Equatable {
    let text: String
    let box: CGSize
    let renderSize: CGSize

    var body: some View {
        if let stamp = LyricsStamp(text: text, renderSize: renderSize) {
            let scale = box.width / renderSize.width
            Image(decorative: stamp.image, scale: 1)
                .resizable()
                .frame(width: stamp.frame.width * scale, height: stamp.frame.height * scale)
                .position(x: stamp.frame.midX * scale, y: stamp.frame.midY * scale)
                .accessibilityLabel(Text(verbatim: text))
        }
    }
}

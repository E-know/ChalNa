import DesignSystem
import SwiftUI

/// ‘찍는 법’ 그림. 카메라 화면 위쪽의 Live Photo 버튼 자리와 켜짐·꺼짐 모양을 보여 준다.
struct LivePhotoButtonIllustration: View {
    let style: LivePhotoGuide.CameraStyle

    var body: some View {
        VStack(spacing: 0) {
            topBar.frame(height: 40)
            LivePhotoViewfinder()
            HStack(spacing: 28) {
                state("켜짐", symbol: "livephoto", tint: style.liveTint, dimmed: false)
                state("꺼짐", symbol: "livephoto.slash", tint: ChalNaColor.onMedia, dimmed: true)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(ChalNaColor.onMedia.opacity(0.1))
        }
        .cameraCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("카메라 화면 그림. 화면 위쪽에 Live Photo 버튼이 있어요. 켜져 있으면 빗금이 없고, 꺼져 있으면 빗금이 있어요."))
        .accessibilityAddTraits(.isImage)
        .accessibilityIdentifier("livePhotoGuide.buttonIllustration")
    }

    @ViewBuilder private var topBar: some View {
        let flash = LivePhotoCameraSymbol(name: "bolt.slash.fill", size: 18)
            .foregroundStyle(ChalNaColor.onMedia)
            .opacity(0.6)
        switch style {
        case .indicators:
            HStack(spacing: 14) {
                flash
                liveButton
            }
        case .topBar:
            HStack {
                flash
                Spacer(minLength: 0)
                liveButton
            }
            .padding(.horizontal, 18)
        }
    }

    private var liveButton: some View {
        LivePhotoCameraSymbol(name: "livephoto", size: 20)
            .foregroundStyle(style.liveTint)
            .padding(5)
            .overlay {
                Circle().stroke(ChalNaColor.onMedia, lineWidth: 1.5)
            }
    }

    private func state(_ title: LocalizedStringKey, symbol: String, tint: Color, dimmed: Bool) -> some View {
        HStack(spacing: 6) {
            LivePhotoCameraSymbol(name: symbol, size: 18)
                .foregroundStyle(tint)
                .opacity(dimmed ? 0.6 : 1)
            Text(title)
                .font(ChalNaTypography.fixed(13))
                .foregroundStyle(ChalNaColor.onMedia)
                .opacity(dimmed ? 0.7 : 1)
        }
    }
}

private extension View {
    func cameraCard() -> some View {
        frame(maxWidth: 420)
            .background(ChalNaColor.canvas)
            .clipShape(RoundedRectangle(cornerRadius: ChalNaRadius.md))
            .frame(maxWidth: .infinity)
    }
}

private struct LivePhotoViewfinder: View {
    var body: some View {
        GeometryReader { proxy in
            Image(decorative: "live_photo_guide")
                .resizable()
                .scaledToFill()
                .frame(width: proxy.size.width, height: proxy.size.height)
                .clipped()
        }
        .frame(height: 124)
    }
}

/// 카메라나 사진 보관함에 접근하지 않는 셔터 연습.
struct LivePhotoCapturePractice: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var viewfinderVisible = false
    @State private var phase = LivePhotoGuide.CapturePractice.ready

    var body: some View {
        VStack(spacing: 0) {
            LivePhotoViewfinder()
                .onScrollVisibilityChange(threshold: 0.99) { viewfinderVisible = $0 }
                .overlay(alignment: .top) {
                    if phase.isRecording && viewfinderVisible {
                        liveBadge.padding(.top, 10)
                    }
                }
            HStack(spacing: 14) {
                segment("누르기 전 1.5초", before: true)
                Button {
                    phase.press(at: .now)
                } label: {
                    Circle().fill(ChalNaColor.onMedia)
                        .frame(width: 48, height: 48)
                }
                .buttonStyle(PracticeShutterStyle())
                .disabled(phase.isRecording)
                .accessibilityLabel("연습용 셔터")
                .accessibilityValue(Text(instruction))
                .accessibilityIdentifier("livePhotoGuide.shutter")
                segment("누른 뒤 1.5초", before: false)
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)
            HStack(spacing: 6) {
                // 사진 위쪽이 가려져도 셔터 옆에서 녹화가 끝나는 순간을 확인할 수 있다.
                if phase.isRecording && !viewfinderVisible {
                    liveBadge
                }
                Text(instruction)
                    .font(ChalNaTypography.label)
                    .foregroundStyle(phase.isRecording ? ChalNaColor.liveIndicator : ChalNaColor.onMedia)
                    .multilineTextAlignment(.center)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 22)
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 14)
        }
        .cameraCard()
        .task(id: phase) {
            guard phase.isRecording else { return }
            do {
                try await Task.sleep(for: .seconds(LivePhotoGuide.CapturePractice.duration))
                phase = .finished
            } catch { return }
        }
        .onDisappear { phase = .ready }
    }

    private var liveBadge: some View {
        Text(verbatim: "LIVE")
            .font(ChalNaTypography.fixed(12))
            .foregroundStyle(ChalNaColor.onMediaDark)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(ChalNaColor.liveIndicator, in: RoundedRectangle(cornerRadius: ChalNaRadius.xs))
            .accessibilityIdentifier("livePhotoGuide.live")
    }

    private var instruction: LocalizedStringKey {
        switch phase {
        case .ready: "가운데 셔터를 눌러 보세요"
        case .recording: "그대로 잠깐 멈춰요"
        case .finished: "이제 카메라를 내려도 돼요"
        }
    }

    private func segment(_ title: LocalizedStringKey, before: Bool) -> some View {
        VStack(spacing: 8) {
            Text(title)
                .font(ChalNaTypography.caption)
                .lineLimit(2, reservesSpace: typeSize.isAccessibilitySize)
                .multilineTextAlignment(.center)
                .foregroundStyle(ChalNaColor.onMedia)
            Capsule()
                .fill(ChalNaColor.onMedia.opacity(0.25))
                .frame(height: 5)
                .overlay(alignment: .leading) {
                    if before {
                        Capsule().fill(ChalNaColor.onMedia)
                    } else if phase.isRecording && !reduceMotion {
                        TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                            Capsule().fill(ChalNaColor.liveIndicator)
                                .scaleEffect(x: phase.progress(at: context.date), anchor: .leading)
                        }
                    } else if phase != .ready {
                        Capsule().fill(ChalNaColor.liveIndicator)
                    }
                }
        }
        .frame(maxWidth: .infinity)
    }
}

/// 바깥 고리는 고정하고 손가락이 닿아 있는 동안만 안쪽 원을 눌러 보인다.
private struct PracticeShutterStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.92 : 1)
            .animation(reduceMotion || configuration.isPressed ? nil : ChalNaMotion.fast,
                       value: configuration.isPressed)
            .padding(5)
            .overlay(Circle().strokeBorder(ChalNaColor.onMedia, lineWidth: 3))
            .contentShape(Circle())
    }
}

/// 카메라 화면의 기호. 글자 크기 설정과 무관하게 정해진 크기로 그린다.
private struct LivePhotoCameraSymbol: View {
    let name: String
    let size: CGFloat

    var body: some View {
        Image(systemName: name)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

private extension LivePhotoGuide.CameraStyle {
    /// 켜진 Live Photo 버튼의 색. iOS 26부터 노란색이고 그 전에는 흰색이다.
    var liveTint: Color {
        switch self {
        case .indicators: ChalNaColor.liveIndicator
        case .topBar: ChalNaColor.onMedia
        }
    }
}

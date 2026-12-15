import DesignSystem
import Models
import SwiftUI

/// ‘찍는 법’ 그림. 카메라 화면 위쪽의 Live Photo 버튼 자리와 켜짐·꺼짐 모양을 보여 준다.
struct LivePhotoButtonIllustration: View {
    let style: LivePhotoGuide.CameraStyle

    var body: some View {
        LivePhotoCameraCard(style: style, marksLiveButton: true, moment: nil) {
            HStack(spacing: 28) {
                state("켜짐", symbol: "livephoto", tint: style.liveTint, dimmed: false)
                state("꺼짐", symbol: "livephoto.slash", tint: ChalNaColor.onMedia, dimmed: true)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("카메라 화면 그림. 화면 위쪽에 Live Photo 버튼이 있어요. 켜져 있으면 빗금이 없고, 꺼져 있으면 빗금이 있어요."))
        .accessibilityAddTraits(.isImage)
        .accessibilityIdentifier("livePhotoGuide.buttonIllustration")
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

/// ‘잘 찍는 법’ 그림. 셔터를 누르면 노란 `LIVE` 표시가 떠서 1.5초 뒤 사라지는 모습을 반복한다.
struct LivePhotoCaptureIllustration: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()
    let style: LivePhotoGuide.CameraStyle

    var body: some View {
        Group {
            if reduceMotion {
                card(at: LivePhotoGuide.CaptureLoop.stillTime)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                    card(at: max(0, context.date.timeIntervalSince(start)))
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("셔터를 누르면 화면 위에 노란 LIVE 표시가 1.5초 동안 떠 있다가 사라지는 그림."))
        .accessibilityAddTraits(.isImage)
        .accessibilityIdentifier("livePhotoGuide.captureIllustration")
    }

    private func card(at elapsed: TimeInterval) -> some View {
        let moment = LivePhotoGuide.CaptureLoop.moment(at: elapsed)
        return LivePhotoCameraCard(style: style, marksLiveButton: false, moment: moment) {
            LivePhotoCaptureTrack(progress: moment.progress)
                .padding(.horizontal, 20)
                .frame(maxWidth: .infinity, minHeight: 62)
        }
    }
}

/// 위 줄(플래시·Live Photo 버튼) → 뷰파인더 → 셔터 → 설명 띠. 치수는 Figma `319:3065`와 같다.
/// 글자 크기 설정에 따라 커지지 않는다. 같은 내용을 그림 아래 글이 설명한다.
private struct LivePhotoCameraCard<Footer: View>: View {
    let style: LivePhotoGuide.CameraStyle
    let marksLiveButton: Bool
    let moment: LivePhotoGuide.CaptureLoop.Moment?
    @ViewBuilder let footer: Footer

    var body: some View {
        VStack(spacing: 0) {
            topBar.frame(height: 40)
            viewfinder.frame(height: 124)
            shutter.frame(height: 56)
            footer.background(ChalNaColor.onMedia.opacity(0.1))
        }
        .frame(maxWidth: 420)
        .background(ChalNaColor.canvas)
        .clipShape(RoundedRectangle(cornerRadius: ChalNaRadius.md))
        .frame(maxWidth: .infinity)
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
                if marksLiveButton {
                    Circle().stroke(ChalNaColor.onMedia, lineWidth: 1.5)
                }
            }
    }

    private var viewfinder: some View {
        GeometryReader { proxy in
            let drift = CGFloat(moment?.progress ?? 0) * 28
            ZStack(alignment: .top) {
                ThumbnailPreset.jejuSea.view()
                Circle()
                    .fill(ChalNaColor.onMedia)
                    .opacity(0.85)
                    .frame(width: 26, height: 26)
                    .position(x: proxy.size.width * 0.76, y: 35)
                LivePhotoWave(shift: drift)
                    .stroke(ChalNaColor.onMedia, lineWidth: 1.5)
                    .opacity(0.55)
                    .frame(height: 8)
                    .position(x: proxy.size.width / 2, y: 80)
                LivePhotoWave(shift: -drift * 0.6 + 30)
                    .stroke(ChalNaColor.onMedia, lineWidth: 1.5)
                    .opacity(0.55)
                    .frame(height: 8)
                    .position(x: proxy.size.width / 2, y: 102)
                if moment?.isRecordingTail == true {
                    Text(verbatim: "LIVE")
                        .font(ChalNaTypography.fixed(11))
                        .foregroundStyle(ChalNaColor.onMediaDark)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(ChalNaColor.liveIndicator, in: RoundedRectangle(cornerRadius: ChalNaRadius.xs))
                        .padding(.top, 10)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .clipped()
    }

    private var shutter: some View {
        let pressed = moment?.shutterPressed == true
        return ZStack {
            Circle().stroke(ChalNaColor.onMedia, lineWidth: 3).frame(width: 42, height: 42)
            Circle()
                .fill(ChalNaColor.onMedia)
                .opacity(pressed ? 0.75 : 1)
                .frame(width: pressed ? 26 : 32, height: pressed ? 26 : 32)
        }
        .frame(maxWidth: .infinity)
    }
}

/// `누르기 전 1.5초 · 셔터 · 누른 뒤 1.5초` 띠. 가운데 눈금이 셔터이고 뒤 절반이 `LIVE` 표시가 떠 있는 구간이다.
private struct LivePhotoCaptureTrack: View {
    let progress: Double

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { proxy in
                let half = max(0, (proxy.size.width - 6) / 2)
                ZStack {
                    HStack(spacing: 6) {
                        Capsule().fill(ChalNaColor.onMedia).opacity(0.4).frame(width: half, height: 6)
                        Capsule().fill(ChalNaColor.liveIndicator).frame(width: half, height: 6)
                    }
                    Rectangle().fill(ChalNaColor.onMedia).frame(width: 2, height: 16)
                    Circle()
                        .fill(ChalNaColor.onMedia)
                        .overlay { Circle().stroke(ChalNaColor.onMediaDark, lineWidth: 2) }
                        .frame(width: 14, height: 14)
                        .position(x: proxy.size.width * CGFloat(progress), y: proxy.size.height / 2)
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
            .frame(height: 16)
            HStack(spacing: 8) {
                Text("누르기 전 1.5초")
                    .foregroundStyle(ChalNaColor.onMedia)
                    .opacity(0.7)
                Spacer(minLength: 0)
                Text("누른 뒤 1.5초")
                    .foregroundStyle(ChalNaColor.liveIndicator)
            }
            .font(ChalNaTypography.fixed(11))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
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

/// 잔물결 한 줄. `shift`만큼 가로로 흘러간다.
private struct LivePhotoWave: Shape {
    var shift: CGFloat

    func path(in rect: CGRect) -> Path {
        let wavelength: CGFloat = 92
        let amplitude = rect.height / 2
        func point(_ x: CGFloat) -> CGPoint {
            CGPoint(x: x, y: rect.midY + sin((x - shift) / wavelength * 2 * .pi) * amplitude)
        }
        var path = Path()
        var x = rect.minX
        path.move(to: point(x))
        while x < rect.maxX {
            x = min(x + 3, rect.maxX)
            path.addLine(to: point(x))
        }
        return path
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

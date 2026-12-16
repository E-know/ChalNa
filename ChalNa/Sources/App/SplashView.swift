import DesignSystem
import Models
import SwiftUI

/// 부팅 화면 ‘셔터’.
///
/// 런치 스토리보드가 글자 없는 종이색 화면을 그려 두고, 이 뷰가 같은 그림으로 시작한다. ‘찰나’가
/// 나타나고, 조리개 날개가 가운데로 닫혔다 열리면 화면이 먹색으로 뒤집히며 이름이 쓰는 언어의
/// 앱 이름으로 바뀐다. 첫 프레임이 스토리보드와 같아야 넘어가는 순간이 보이지 않으므로
/// `progress` 는 반드시 0 에서 출발한다.
struct SplashView: View {
    @State private var progress: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ChalNaShutterView(
            progress: progress,
            // 닫히기 전은 어느 언어에서나 ‘찰나’, 다시 열린 뒤는 앱에서 고른 언어의 이름이다
            // (문자열 카탈로그의 `부팅 화면의 앱 이름` 항목: 한국어 찰나, 영어 ChalNa, 일본어 ひととき —
            // 그 나라 App Store 의 이름이다). 고른 적이 없으면 기기 언어를 따른다.
            // 이 뷰는 ContentView 안에서 RootView 의 형제라 `\.locale` 환경값을 받지 못한다. `Text` 에 키를 넘기면
            // 기기 언어를 따라가므로 고른 언어의 번들에서 직접 읽는다.
            title: Text(verbatim: "찰나"),
            invertedTitle: Text(verbatim: String(localized: "부팅 화면의 앱 이름", bundle: AppLocalization.bundle)),
            movesBlades: !reduceMotion
        )
        .ignoresSafeArea()
        .task {
            // 닫힘과 열림을 나눠 돌린다. 프레임이 밀려도 다 닫힌 그림이 한 번은 그려져,
            // 열린 구멍 안에서 바탕이 뒤집히는 것이 보이지 않는다.
            withAnimation(SplashTiming.closing) {
                progress = ChalNaShutterTimeline.flipProgress
            } completion: {
                withAnimation(SplashTiming.reopening) { progress = 1 }
            }
        }
    }
}

/// 부팅 화면의 시간 값.
enum SplashTiming {
    /// 이름이 나타나고 날개가 다 닫힐 때까지. 빠르기의 굴곡은 `ChalNaShutterTimeline` 이 만들므로
    /// 값은 일정한 빠르기로 올린다.
    static let closing: Animation = .linear(duration: ChalNaShutterTimeline.flipTime)
    /// 화면이 뒤집힌 뒤 날개가 다시 열릴 때까지.
    static let reopening: Animation = .linear(
        duration: ChalNaShutterTimeline.duration - ChalNaShutterTimeline.flipTime
    )
    /// 뒤집힌 화면을 볼 틈.
    static let rest: Duration = .milliseconds(450)
    /// 홈으로 넘어가는 겹침.
    static let fade: Animation = .easeInOut(duration: 0.35)

    /// 부팅 화면이 떠 있는 시간. 셔터의 움직임과 볼 틈을 더한 값이다.
    static var hold: Duration {
        #if DEBUG
        // 화면을 붙잡아 두고 확인할 때: CHALNA_SPLASH_HOLD=10
        // `Double` 은 "inf"·"nan"·음수도 읽는다. 그런 값은 `Duration` 으로 바꿀 수 없거나 화면을 바로 걷는다.
        if let raw = ProcessInfo.processInfo.environment["CHALNA_SPLASH_HOLD"], let seconds = Double(raw),
           seconds.isFinite, seconds > 0 {
            return .seconds(seconds)
        }
        #endif
        return .seconds(ChalNaShutterTimeline.duration) + rest
    }
}

#Preview {
    SplashView()
}

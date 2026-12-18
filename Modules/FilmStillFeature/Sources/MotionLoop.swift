import Foundation

/// 움직이는 인화의 반복 규칙. 모든 계산은 30fps 프레임 번호로 한다.
/// 근거와 예시는 docs/plans/2026-12-14-moving-print.md 의 "반복 만들기".
enum MotionLoop {
    static let fps = 30
    /// 한 주기의 최대 길이(3초).
    static let maxPeriod = 90
    /// 이보다 짧게만 움직일 수 있는 칸은 멈춘 칸이다(1초).
    static let minPeriod = 30
    /// 주기는 0.5초 단위다. 1~3초 주기(2~6단위)는 몇 칸을 섞어도 최소공배수가 `maxLength`(30초)를 넘지 않아
    /// 어느 칸도 자르지 않고 최소공배수를 그대로 영상 한 바퀴로 쓸 수 있다.
    static let step = 15
    /// 끝과 처음을 겹쳐 잇는 길이(0.4초).
    static let crossfade = 12
    /// 0.5초 단위 하나를 더 얻을 수 있으면 겹침을 이만큼까지 줄인다(0.2초).
    /// 겹침 0.4초를 고집하면 86프레임(2.87초) 쌍 영상의 주기가 2.5초가 아니라 2초로 떨어진다.
    static let minCrossfade = 6
    /// 저장 영상의 최소 길이(5초). 인스타그램 스토리는 영상 길이만큼 보이므로 짧은 반복은 이 길이를 넘을 때까지
    /// 한 바퀴를 이어 붙인다.
    static let minimumLength = 150
    /// 영상 한 바퀴의 최대 길이. 0.5초 단위 주기 1~3초의 최소공배수 lcm(30, 45, 60, 75, 90) = 900프레임(30초).
    static let maxLength = 900

    /// 필름 장면의 주기. 쓸 수 있는 프레임 수로 만들 수 있는 가장 긴 0.5초 단위 주기이고, 주기 뒤에 겹칠 프레임을
    /// 남긴다. 1.4초(주기 1초 + 겹침 0.4초)보다 짧으면 nil.
    static func period(available frames: Int) -> Int? {
        guard frames >= minPeriod + crossfade else { return nil }
        let limit = min(maxPeriod, frames - minCrossfade)
        return limit - limit % step
    }

    /// Live Photo 칸의 주기는 그 영상(또는 `길이 조절` 구간)의 길이다. 가장 가까운 0.5초로 맞추고 1~3초로 둔다.
    /// 3초 Live Photo는 3초로 돈다 — 이음매에 쓸 프레임을 따로 떼어 2.5초로 줄이지 않는다(2026-12-16 사용자 결정:
    /// ‘영상 길이는 영상들 길이의 5초 이상 최소공배수’, 예: 1.5초와 3초면 6초). 0.75초보다 짧으면 nil(멈춘 칸).
    static func livePeriod(frames: Int) -> Int? {
        guard frames > 0 else { return nil }
        let rounded = Int((Double(frames) / Double(step)).rounded()) * step
        guard rounded >= minPeriod else { return nil }
        return min(rounded, maxPeriod)
    }

    /// 칸마다 자기 주기로 반복하고, 영상 한 바퀴는 주기들의 최소공배수다. 어느 칸도 줄이지 않는다.
    /// `longest` 는 칸마다 `period(available:)` 가 돌려준 주기이고, 반복할 영상이 없는 칸은 nil이다(멈춰 있다).
    /// 저장 파일은 한 바퀴를 5초 이상이 될 때까지 이어 붙인다. 한 바퀴는 모든 주기의 배수이고 주기는 3초 이하라,
    /// 5초 이상이면 어느 칸이든 두 번 이상 돈다.
    static func timing(longest: [Int?]) -> MotionLoopTiming {
        assert(longest.allSatisfy { $0.map { $0 % step == 0 && (minPeriod...maxPeriod).contains($0) } ?? true })
        let moving = longest.compactMap { $0 }
        let length = moving.isEmpty ? maxPeriod : moving.reduce(1, lcm)
        let repeats = max(1, (minimumLength + length - 1) / length)
        return MotionLoopTiming(periods: longest, length: length, repeats: repeats)
    }

    static func gcd(_ a: Int, _ b: Int) -> Int {
        b == 0 ? abs(a) : gcd(b, a % b)
    }

    static func lcm(_ a: Int, _ b: Int) -> Int {
        a == 0 || b == 0 ? 0 : abs(a / gcd(a, b) * b)
    }

    /// 대표 프레임이 겹치지 않는 부분의 가운데에 오도록 읽을 창을 고른다.
    /// `range` 는 쓸 수 있는 원본 구간, `key` 는 대표 프레임(절대 번호)이다.
    /// 겹침은 0.4초가 기본이고, 구간이 모자라면 0.2초까지 줄인다(`period(available:)` 와 같은 규칙).
    static func plan(range: Range<Int>, key: Int, period: Int) -> MotionLoopPlan? {
        let crossfade = min(Self.crossfade, range.count - period)
        guard period >= minPeriod, period <= maxPeriod, crossfade >= minCrossfade else { return nil }
        let preferred = key - (crossfade + period) / 2
        let start = min(max(preferred, range.lowerBound), range.upperBound - period - crossfade)
        // 클립 양 끝 겹침 안의 대표 프레임은 겹치지 않는 부분 안쪽으로 옮긴다.
        let offset = min(max(key - start, crossfade), period - 1)
        return MotionLoopPlan(windowStart: start, period: period, crossfade: crossfade, key: offset)
    }

    /// Live Photo 칸의 반복. 주기 뒤에 겹칠 프레임이 0.2초 이상 남으면 필름과 같은 겹침(`plan`)으로 잇는다.
    /// 남지 않으면 주기를 줄이지 않고 끝 프레임에서 처음으로 넘어간다: 주기의 첫 0.4초 동안 끝 프레임이 흐려지며
    /// 처음 장면이 나타난다(`MotionLoopPlan.Seam.hold`). 영상이 주기보다 짧으면(반올림으로 늘어난 0.25초 미만)
    /// 끝 프레임에 머문다.
    static func livePlan(range: Range<Int>, key: Int, period: Int) -> MotionLoopPlan? {
        guard period >= minPeriod, period <= maxPeriod, !range.isEmpty else { return nil }
        if range.count - period >= minCrossfade { return plan(range: range, key: key, period: period) }
        let played = min(range.count, period)
        guard period - played <= step / 2 else { return nil }
        let fade = min(crossfade, played - 1)
        let start = min(max(key - played / 2, range.lowerBound), range.upperBound - played)
        let offset = min(max(key - start, fade), played - 1)
        return MotionLoopPlan(windowStart: start, period: period, crossfade: fade, key: offset, seam: .hold, played: played)
    }
}

/// 한 장의 반복 시간표.
struct MotionLoopTiming: Equatable, Sendable {
    /// 칸마다의 주기. 반복할 영상이 없는 칸(Live Photo가 아닌 사진, 너무 짧은 장면)은 nil이고 멈춰 있다.
    let periods: [Int?]
    /// 영상 한 바퀴. 모든 칸이 함께 처음으로 돌아오는 프레임 수(칸 주기들의 최소공배수)다.
    let length: Int
    /// 저장 파일에 한 바퀴를 이어 붙이는 횟수. 파일이 `MotionLoop.minimumLength`(5초) 이상이 되는 가장 작은 수다.
    let repeats: Int

    /// 저장 파일의 프레임 수.
    var fileLength: Int { length * repeats }
}

/// 한 칸의 반복. 창 `F[windowStart ..< windowStart + windowCount]` 에서
/// 주기 `C[0 ..< period]` 를 만들고, 출력은 `C[(key + j) mod period]` 순서다.
struct MotionLoopPlan: Equatable, Sendable {
    /// 주기의 끝에서 처음으로 넘어가는 방법.
    enum Seam: Equatable, Sendable {
        /// 주기 뒤의 프레임(`period ..< period + crossfade`)을 처음과 겹친다. 둘 다 움직이며 넘어간다.
        case overlap
        /// 주기 뒤에 남은 프레임이 없다. 끝 프레임(`played - 1`)이 처음 `crossfade` 프레임 동안 흐려지며 넘어간다.
        case hold
    }

    /// 창의 첫 프레임(절대 번호).
    let windowStart: Int
    let period: Int
    /// 끝과 처음을 겹쳐 잇는 프레임 수. 겹침은 6~12, 머무름은 12(짧은 영상은 그보다 작다).
    let crossfade: Int
    /// 대표 프레임의 창 안 번호. 출력 0번 프레임이다.
    let key: Int
    let seam: Seam
    /// 한 주기에 차례로 보이는 원본 프레임 수. 겹침은 `period`, 머무름은 `period` 이하다(모자라면 끝 프레임에 머문다).
    let played: Int

    init(windowStart: Int, period: Int, crossfade: Int, key: Int, seam: Seam = .overlap, played: Int? = nil) {
        self.windowStart = windowStart
        self.period = period
        self.crossfade = crossfade
        self.key = key
        self.seam = seam
        self.played = played ?? period
    }

    var windowCount: Int { seam == .overlap ? period + crossfade : played }
    var windowRange: Range<Int> { windowStart..<(windowStart + windowCount) }
    /// 겹침에서 섞는 원본(창 안 번호). 주기마다 같으므로 한 번만 읽어 둔다.
    var blendFrames: Range<Int> { seam == .overlap ? period..<(period + crossfade) : (played - 1)..<played }
    /// 출력 0번 프레임의 원본 번호(절대 번호).
    var keyFrame: Int { windowStart + key }

    /// 주기 안 `index` 번 프레임이 쓰는 원본(창 안 번호).
    /// 겹침 구간이면 `blend` 를 `1 - weight`, `primary` 를 `weight` 비중으로 섞는다.
    func cycleFrame(_ index: Int) -> MotionLoopFrame {
        let i = ((index % period) + period) % period
        let primary = min(i, played - 1)
        guard i < crossfade else { return MotionLoopFrame(primary: primary, blend: nil, weight: 1) }
        let blend = seam == .overlap ? period + i : played - 1
        return MotionLoopFrame(primary: primary, blend: blend, weight: Double(i + 1) / Double(crossfade + 1))
    }

    /// 출력 `j` 번 프레임이 쓰는 원본. 0번은 대표 프레임이다.
    func outputFrame(_ j: Int) -> MotionLoopFrame {
        cycleFrame(key + j)
    }
}

struct MotionLoopFrame: Equatable, Sendable {
    /// 창 안 번호.
    let primary: Int
    /// 섞을 다른 원본(창 안 번호). 겹침 구간이 아니면 nil.
    let blend: Int?
    /// `primary` 의 비중(0~1].
    let weight: Double
}

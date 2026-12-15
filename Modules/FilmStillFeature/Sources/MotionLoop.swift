import Foundation

/// 움직이는 인화의 반복 규칙. 모든 계산은 30fps 프레임 번호로 한다.
/// 근거와 예시는 docs/plans/2026-12-14-moving-print.md 의 "반복 만들기".
enum MotionLoop {
    static let fps = 30
    /// 한 주기의 최대 길이(3초).
    static let maxPeriod = 90
    /// 이보다 짧게만 움직일 수 있는 칸은 멈춘 칸이다(1초).
    static let minPeriod = 30
    /// 끝과 처음을 겹쳐 잇는 길이(0.4초).
    static let crossfade = 12
    /// 저장 파일에 가장 긴 주기가 적어도 이만큼 들어가게 한다.
    static let cycles = 2
    /// 영상 한 바퀴(모든 칸이 함께 처음으로 돌아오는 길이)의 최대 길이(10초).
    static let maxLength = 300

    /// 쓸 수 있는 프레임 수로 만들 수 있는 가장 긴 주기. 너무 짧으면 nil.
    static func period(available frames: Int) -> Int? {
        let period = min(maxPeriod, frames - crossfade)
        return period >= minPeriod ? period : nil
    }

    /// 칸마다 자기 주기로 반복하고, 영상 한 바퀴는 주기들의 최소공배수다.
    /// `longest` 는 칸마다 쓸 수 있는 가장 긴 주기이고, 반복할 영상이 없는 칸은 nil이다(확대·축소로 움직인다).
    /// 최소공배수가 `maxLength` 를 넘으면 짧은 칸부터 정한다. 가장 짧은 칸은 온전히 쓰고, 다음 칸은 지금까지의
    /// 최소공배수와 합쳐도 상한을 넘지 않는 가장 긴 주기를 쓴다. 앞 칸의 주기를 그대로 쓰면 최소공배수가 그대로라
    /// 늘 답이 있고, 어느 칸도 가장 짧은 칸보다 짧아지지 않는다.
    static func timing(longest: [Int?]) -> MotionLoopTiming {
        var periods = [Int?](repeating: nil, count: longest.count)
        var length = 1
        let order = longest.indices.filter { longest[$0] != nil }.sorted { (longest[$0]!, $0) < (longest[$1]!, $1) }
        for index in order {
            guard let limit = longest[index] else { continue }
            let period = stride(from: limit, through: 1, by: -1).first { lcm(length, $0) <= maxLength } ?? limit
            periods[index] = period
            length = lcm(length, period)
        }
        let moving = periods.compactMap { $0 }
        guard !moving.isEmpty else {
            return MotionLoopTiming(periods: periods, length: maxPeriod, driftPeriod: maxPeriod, repeats: cycles)
        }
        // 확대·축소 칸은 한 바퀴를 나누어떨어지게 하는 3초 이하의 가장 긴 주기로 움직인다.
        // 움직이는 칸의 주기도 그 후보라 늘 답이 있고, 모든 움직이는 칸의 주기 이상이다.
        let drift = stride(from: min(length, maxPeriod), through: 1, by: -1).first { length % $0 == 0 } ?? length
        let longestUsed = periods.contains(nil) ? max(drift, moving.max() ?? 0) : moving.max() ?? 0
        let repeats = max(1, (cycles * longestUsed + length - 1) / length)
        return MotionLoopTiming(periods: periods, length: length, driftPeriod: drift, repeats: repeats)
    }

    static func gcd(_ a: Int, _ b: Int) -> Int {
        b == 0 ? abs(a) : gcd(b, a % b)
    }

    static func lcm(_ a: Int, _ b: Int) -> Int {
        a == 0 || b == 0 ? 0 : abs(a / gcd(a, b) * b)
    }

    /// 대표 프레임이 겹치지 않는 부분의 가운데에 오도록 읽을 창을 고른다.
    /// `range` 는 쓸 수 있는 원본 구간, `key` 는 대표 프레임(절대 번호)이다.
    static func plan(range: Range<Int>, key: Int, period: Int) -> MotionLoopPlan? {
        guard period >= minPeriod, period <= maxPeriod, range.count >= period + crossfade else { return nil }
        let preferred = key - (crossfade + period) / 2
        let start = min(max(preferred, range.lowerBound), range.upperBound - period - crossfade)
        // 클립 양 끝 0.4초 안의 대표 프레임은 겹치지 않는 부분 안쪽으로 옮긴다.
        let offset = min(max(key - start, crossfade), period - 1)
        return MotionLoopPlan(windowStart: start, period: period, key: offset)
    }
}

/// 한 장의 반복 시간표.
struct MotionLoopTiming: Equatable, Sendable {
    /// 칸마다의 주기. 반복할 영상이 없는 칸은 nil이고 `driftPeriod` 로 확대·축소한다.
    let periods: [Int?]
    /// 영상 한 바퀴. 모든 칸이 함께 처음으로 돌아오는 프레임 수(칸 주기들의 최소공배수)다.
    let length: Int
    /// 확대·축소 칸의 주기. `length` 를 나누어떨어지게 한다.
    let driftPeriod: Int
    /// 저장 파일에 한 바퀴를 이어 붙이는 횟수. 가장 긴 주기가 `MotionLoop.cycles` 번 이상 들어간다.
    let repeats: Int

    /// 칸마다 실제로 쓰는 주기. 확대·축소 칸은 `driftPeriod` 다.
    var cellPeriods: [Int] { periods.map { $0 ?? driftPeriod } }
}

/// 한 칸의 반복. 창 `F[windowStart ..< windowStart + period + crossfade]` 에서
/// 주기 `C[0 ..< period]` 를 만들고, 출력은 `C[(key + j) mod period]` 순서다.
struct MotionLoopPlan: Equatable, Sendable {
    /// 창의 첫 프레임(절대 번호).
    let windowStart: Int
    let period: Int
    /// 대표 프레임의 창 안 번호. 출력 0번 프레임이다.
    let key: Int

    var crossfade: Int { MotionLoop.crossfade }
    var windowCount: Int { period + crossfade }
    var windowRange: Range<Int> { windowStart..<(windowStart + windowCount) }
    /// 출력 0번 프레임의 원본 번호(절대 번호).
    var keyFrame: Int { windowStart + key }

    /// 주기 안 `index` 번 프레임이 쓰는 원본(창 안 번호).
    /// 겹침 구간이면 `blend` 를 `1 - weight`, `primary` 를 `weight` 비중으로 섞는다.
    func cycleFrame(_ index: Int) -> MotionLoopFrame {
        let i = ((index % period) + period) % period
        guard i < crossfade else { return MotionLoopFrame(primary: i, blend: nil, weight: 1) }
        return MotionLoopFrame(primary: i, blend: period + i, weight: Double(i + 1) / Double(crossfade + 1))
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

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
    /// 저장 파일에 넣는 주기 수.
    static let cycles = 2

    /// 쓸 수 있는 프레임 수로 만들 수 있는 가장 긴 주기. 너무 짧으면 nil.
    static func period(available frames: Int) -> Int? {
        let period = min(maxPeriod, frames - crossfade)
        return period >= minPeriod ? period : nil
    }

    /// 합본은 움직이는 칸들이 같은 주기로 반복한다. 멈춘 칸은 계산에서 뺀다.
    static func sharedPeriod(available: [Int]) -> Int? {
        available.compactMap(period(available:)).min()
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

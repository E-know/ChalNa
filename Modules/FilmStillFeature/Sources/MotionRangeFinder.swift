import Foundation

/// 완성한 필름에는 클립 경계가 저장돼 있지 않다. 대표 프레임 주변의 장면 전환을 찾아
/// 움직임이 다른 클립으로 넘어가지 않게 한다. 찰나의 합성에는 전환 효과가 없어 경계는 즉시 바뀐다.
enum MotionRangeFinder {
    /// 대표 프레임 앞뒤로 살펴볼 프레임 수. 가장 긴 창(주기 + 겹침)과 같다.
    static let searchRadius = MotionLoop.maxPeriod + MotionLoop.crossfade
    /// 한 채널이라도 이보다 많이 바뀐 픽셀을 "바뀐 픽셀"로 센다.
    static let changeThreshold = 12
    /// 바뀐 픽셀 비율이 이 값 이상이고
    static let cutFraction = 0.3
    /// 구간 안 중앙값의 이 배수 이상이면 장면 전환이다.
    static let cutRatio = 6.0

    /// 대표 프레임 주변에서 읽을 프레임 구간.
    static func searchRange(key: Int, limit: Range<Int>) -> Range<Int> {
        let lower = max(limit.lowerBound, key - searchRadius)
        let upper = min(limit.upperBound, key + searchRadius + 1)
        return lower..<max(lower, upper)
    }

    /// `changes[i]` 는 `start + i` 와 `start + i + 1` 프레임 사이에서 바뀐 픽셀 비율이다.
    /// 대표 프레임이 속한 장면의 구간을 돌려준다. 살펴본 구간 밖으로는 넓히지 않는다.
    static func range(changes: [Double], start: Int, key: Int) -> Range<Int> {
        let end = start + changes.count + 1
        guard !changes.isEmpty, (start..<end).contains(key) else { return start..<end }
        let sorted = changes.sorted()
        let median = sorted[sorted.count / 2]
        var lower = start
        var upper = end
        for (index, change) in changes.enumerated() where change >= cutFraction && change >= median * cutRatio {
            // 경계는 `start + index` 와 다음 프레임 사이에 있다.
            let next = start + index + 1
            if next <= key { lower = max(lower, next) } else { upper = min(upper, next) }
        }
        return lower..<upper
    }

    /// 같은 크기의 RGBA8 버퍼 두 장 사이에서 바뀐 픽셀 비율.
    static func changedFraction(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, a.count >= 4 else { return 1 }
        var changed = 0
        var index = 0
        while index + 3 < a.count {
            let r = abs(Int(a[index]) - Int(b[index]))
            let g = abs(Int(a[index + 1]) - Int(b[index + 1]))
            let blue = abs(Int(a[index + 2]) - Int(b[index + 2]))
            if max(r, g, blue) > changeThreshold { changed += 1 }
            index += 4
        }
        return Double(changed) / Double(a.count / 4)
    }
}

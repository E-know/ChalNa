import Testing
@testable import FilmStillFeature

struct MotionLoopPlanTests {
    /// 문서의 예시: 10.00~15.20초 클립에서 12.40초를 고른다.
    @Test func centersTheChosenFrameInsideTheUntouchedPart() throws {
        let period = try #require(MotionLoop.period(available: 156))
        #expect(period == 90)
        let plan = try #require(MotionLoop.plan(range: 300..<456, key: 372, period: period))
        #expect(plan.windowStart == 321)
        #expect(plan.key == 51)
        #expect(plan.windowRange == 321..<423)
        #expect(plan.keyFrame == 372)
        #expect(plan.outputFrame(0) == MotionLoopFrame(primary: 51, blend: nil, weight: 1))
    }

    /// Live Photo 의 3초 쌍 영상과 1.5초 대표 사진.
    @Test func livePhotoUsesTheWholePairedVideo() throws {
        let period = try #require(MotionLoop.period(available: 90))
        #expect(period == 78)
        let plan = try #require(MotionLoop.plan(range: 0..<90, key: 45, period: period))
        #expect(plan.windowStart == 0 && plan.key == 45 && plan.windowCount == 90)
    }

    @Test func movesAKeyNearTheClipEdgeIntoTheUntouchedPart() throws {
        let start = try #require(MotionLoop.plan(range: 300..<456, key: 300, period: 90))
        #expect(start.windowStart == 300)
        #expect(start.keyFrame == 312)
        let end = try #require(MotionLoop.plan(range: 300..<456, key: 455, period: 90))
        #expect(end.windowRange.upperBound == 456)
        #expect(end.key == 89)
        #expect(end.keyFrame == end.windowStart + 89)
    }

    @Test func shortRangesStayStill() {
        #expect(MotionLoop.period(available: 41) == nil)
        #expect(MotionLoop.period(available: 42) == 30)
        #expect(MotionLoop.plan(range: 0..<41, key: 20, period: 30) == nil)
        #expect(MotionLoop.plan(range: 0..<42, key: 20, period: 30) != nil)
    }

    /// 칸마다 자기 주기로 돌고, 영상 한 바퀴는 주기들의 최소공배수다.
    @Test func eachCellKeepsItsOwnPeriodAndTheLoopIsTheirLeastCommonMultiple() {
        let film = MotionLoop.timing(longest: [90, 45, 60])
        #expect(film.periods == [90, 45, 60])
        #expect(film.length == 180)
        // 한 바퀴가 가장 긴 주기의 두 배라 한 번만 넣는다.
        #expect(film.repeats == 1)

        let live = MotionLoop.timing(longest: [80, nil, 60])
        #expect(live.periods == [80, nil, 60])
        #expect(live.length == 240)
        // 확대·축소 칸은 한 바퀴를 나누는 3초 이하의 가장 긴 주기를 쓴다.
        #expect(live.driftPeriod == 80)
        #expect(live.cellPeriods == [80, 80, 60])
        #expect(live.repeats == 1)
    }

    /// 같은 주기면 한 바퀴가 짧아서 저장 파일에 두 번 넣는다. 기존 규칙과 같다.
    @Test func equalPeriodsLoopTwiceInTheFile() {
        let timing = MotionLoop.timing(longest: [78, nil, 78])
        #expect(timing.periods == [78, nil, 78])
        #expect(timing.length == 78 && timing.driftPeriod == 78 && timing.repeats == 2)
    }

    /// 최소공배수가 10초를 넘으면 가장 짧은 칸은 그대로 두고 긴 칸만 필요한 만큼 줄인다.
    @Test func longerCellsShortenOnlyAsMuchAsTheTenSecondLimitNeeds() {
        // 78과 76의 최소공배수는 2964프레임(99초)이다.
        let close = MotionLoop.timing(longest: [78, 76])
        #expect(close.periods == [76, 76])
        #expect(close.length == 76)
        // 72와 60의 최소공배수는 360프레임(12초)이라 상한을 넘는다.
        let apart = MotionLoop.timing(longest: [72, 60])
        #expect(apart.periods == [60, 60])
        // 짧은 칸부터 정하므로 나중 칸이 앞 칸과 잘 맞으면 줄이지 않는다.
        let mixed = MotionLoop.timing(longest: [90, 72, 60])
        #expect(mixed.periods == [90, 60, 60])
        #expect(mixed.length == 180)
        for longest in [[78, 76], [72, 60], [90, 72, 60], [89, 83, 79], [31, 90, 61]] {
            let timing = MotionLoop.timing(longest: longest)
            #expect(timing.length <= MotionLoop.maxLength)
            for (period, limit) in zip(timing.periods, longest) {
                guard let period else {
                    Issue.record("움직이는 칸의 주기가 비었습니다: \(longest)")
                    continue
                }
                #expect(period <= limit && period >= longest.min()! && timing.length % period == 0)
            }
        }
    }

    @Test func cellsWithoutMotionZoomOverThreeSeconds() {
        let timing = MotionLoop.timing(longest: [nil, nil, nil])
        #expect(timing.periods == [nil, nil, nil])
        #expect(timing.length == 90 && timing.driftPeriod == 90 && timing.repeats == 2)
        // 한 칸만 움직이면 그 칸의 주기가 한 바퀴다.
        let single = MotionLoop.timing(longest: [MotionLoop.period(available: 500)])
        #expect(single.periods == [90] && single.length == 90 && single.repeats == 2)
    }

    @Test func crossfadeBlendsTheTailIntoTheHead() throws {
        let plan = try #require(MotionLoop.plan(range: 0..<102, key: 51, period: 90))
        let first = plan.cycleFrame(0)
        #expect(first.primary == 0 && first.blend == 90)
        #expect(abs(first.weight - 1.0 / 13.0) < 1e-12)
        let last = plan.cycleFrame(11)
        #expect(last.primary == 11 && last.blend == 101)
        #expect(abs(last.weight - 12.0 / 13.0) < 1e-12)
        #expect(plan.cycleFrame(12) == MotionLoopFrame(primary: 12, blend: nil, weight: 1))
        #expect(plan.cycleFrame(89) == MotionLoopFrame(primary: 89, blend: nil, weight: 1))
    }

    @Test func outputStartsAtTheKeyAndRepeatsEveryPeriod() throws {
        let plan = try #require(MotionLoop.plan(range: 0..<102, key: 51, period: 90))
        // 0번은 대표 프레임, 주기 끝을 넘으면 겹침 구간을 지나 대표 프레임으로 돌아온다.
        #expect(plan.outputFrame(38).primary == 89)
        #expect(plan.outputFrame(39) == plan.cycleFrame(0))
        #expect(plan.outputFrame(90) == plan.outputFrame(0))
        #expect((0..<90).map { plan.outputFrame($0).primary }.sorted() == Array(0..<90))
    }
}

struct MotionRangeFinderTests {
    @Test func keepsTheWholeSearchWindowWithoutCuts() {
        let changes = Array(repeating: 0.02, count: 204)
        #expect(MotionRangeFinder.range(changes: changes, start: 270, key: 372) == 270..<475)
    }

    @Test func stopsAtCutsOnBothSides() {
        var changes = Array(repeating: 0.02, count: 204)
        changes[29] = 0.9   // 299 → 300
        changes[185] = 0.8  // 455 → 456
        #expect(MotionRangeFinder.range(changes: changes, start: 270, key: 372) == 300..<456)
    }

    @Test func aCutRightBeforeTheKeyStartsTheRangeAtTheKey() {
        var changes = Array(repeating: 0.01, count: 100)
        changes[49] = 0.95  // 49 → 50
        #expect(MotionRangeFinder.range(changes: changes, start: 0, key: 50) == 50..<101)
        #expect(MotionRangeFinder.range(changes: changes, start: 0, key: 49) == 0..<50)
    }

    @Test func smallCaptionChangesAndBusyScenesAreNotCuts() {
        // 자막만 바뀌는 프레임은 비율이 낮다.
        var captions = Array(repeating: 0.0, count: 100)
        captions[40] = 0.08
        #expect(MotionRangeFinder.range(changes: captions, start: 0, key: 10) == 0..<101)
        // 계속 크게 움직이는 장면에서는 평소의 6배가 아니면 경계로 보지 않는다.
        var busy = Array(repeating: 0.35, count: 100)
        busy[60] = 0.9
        #expect(MotionRangeFinder.range(changes: busy, start: 0, key: 10) == 0..<101)
    }

    @Test func searchRangeStaysInsideTheVideo() {
        #expect(MotionRangeFinder.searchRange(key: 372, limit: 0..<1000) == 270..<475)
        #expect(MotionRangeFinder.searchRange(key: 10, limit: 0..<50) == 0..<50)
    }

    @Test func countsPixelsThatChangedPastTheThreshold() {
        let a: [UInt8] = [10, 10, 10, 255, 10, 10, 10, 255, 10, 10, 10, 255, 10, 10, 10, 255]
        var b = a
        b[0] = 30          // 바뀜
        b[5] = 20          // 10 차이: 문턱 이하
        b[10] = 200        // 바뀜
        #expect(MotionRangeFinder.changedFraction(a, b) == 0.5)
        #expect(MotionRangeFinder.changedFraction(a, [0, 0]) == 1)
    }
}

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

    /// Live Photo 의 3초 쌍 영상과 1.5초 대표 사진. 0.5초 단위로 2.5초 주기를 쓰고 대표 사진을 가운데에 둔다.
    @Test func livePhotoUsesTheLongestHalfSecondPeriodOfThePairedVideo() throws {
        let period = try #require(MotionLoop.period(available: 90))
        #expect(period == 75)
        let plan = try #require(MotionLoop.plan(range: 0..<90, key: 45, period: period))
        #expect(plan.windowStart == 2 && plan.key == 43 && plan.crossfade == 12 && plan.windowCount == 87)
        #expect(plan.keyFrame == 45)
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
        #expect(MotionLoop.plan(range: 0..<35, key: 20, period: 30) == nil)
        #expect(MotionLoop.plan(range: 0..<42, key: 20, period: 30) != nil)
    }

    /// 주기는 0.5초 단위다. 다음 단위에 닿을 수 있으면 겹침을 0.4초에서 0.2초까지 줄인다.
    @Test func periodsSnapToHalfSecondsAndTheCrossfadeShrinksToReachTheNextStep() throws {
        let cases: [(available: Int, period: Int, crossfade: Int)] = [
            (42, 30, 12), (50, 30, 12), (51, 45, 6), (57, 45, 12),
            (80, 60, 12), (81, 75, 6), (86, 75, 11), (87, 75, 12),
            (96, 90, 6), (102, 90, 12), (500, 90, 12),
        ]
        for item in cases {
            let period = try #require(MotionLoop.period(available: item.available))
            #expect(period == item.period, "\(item.available)프레임")
            #expect(period % MotionLoop.step == 0)
            let plan = try #require(MotionLoop.plan(range: 0..<item.available, key: item.available / 2, period: period))
            #expect(plan.crossfade == item.crossfade, "\(item.available)프레임")
            #expect(plan.windowRange.upperBound <= item.available)
        }
    }

    /// 칸마다 자기 주기로 돌고, 영상 한 바퀴는 주기들의 최소공배수다.
    @Test func eachCellKeepsItsOwnPeriodAndTheLoopIsTheirLeastCommonMultiple() {
        let film = MotionLoop.timing(longest: [90, 45, 60])
        #expect(film.periods == [90, 45, 60])
        #expect(film.length == 180)
        // 한 바퀴가 이미 5초를 넘어 한 번만 넣는다.
        #expect(film.repeats == 1 && film.fileLength == 180)

        let live = MotionLoop.timing(longest: [75, nil, 60])
        #expect(live.periods == [75, nil, 60])
        #expect(live.length == 300)
        // 확대·축소 칸은 한 바퀴를 나누는 3초 이하의 가장 긴 주기를 쓴다.
        #expect(live.driftPeriod == 75)
        #expect(live.cellPeriods == [75, 75, 60])
        #expect(live.repeats == 1)
    }

    /// 한 바퀴가 5초보다 짧으면 5초를 넘을 때까지 이어 붙인다. 인스타그램 스토리가 영상 길이만큼 보이기 때문이다.
    @Test func shortLoopsRepeatUntilTheFileIsFiveSecondsLong() {
        let equal = MotionLoop.timing(longest: [75, nil, 75])
        #expect(equal.length == 75 && equal.driftPeriod == 75 && equal.repeats == 2 && equal.fileLength == 150)
        let lengths = [30, 45, 60, 75, 90].map { MotionLoop.timing(longest: [$0]).fileLength }
        #expect(lengths == [150, 180, 180, 150, 180])
    }

    /// 어느 칸도 줄이지 않는다. 0.5초 단위 1~3초 주기는 몇 칸을 섞어도 최소공배수가 30초 이하다.
    @Test func noCellIsShortenedAndTheLoopStaysWithinThirtySeconds() {
        let choices: [Int?] = [nil, 30, 45, 60, 75, 90]
        var combinations: [[Int?]] = [[]]
        for _ in 0..<4 {
            combinations = combinations.flatMap { prefix in choices.map { prefix + [$0] } }
            for longest in combinations {
                let timing = MotionLoop.timing(longest: longest)
                #expect(timing.periods == longest)
                #expect(timing.length <= MotionLoop.maxLength, "\(longest)")
                #expect(timing.cellPeriods.allSatisfy { timing.length % $0 == 0 }, "\(longest)")
                #expect(timing.fileLength >= MotionLoop.minimumLength, "\(longest)")
                #expect(timing.fileLength - timing.length < MotionLoop.minimumLength, "가장 적게 이어 붙인다: \(longest)")
                #expect(timing.cellPeriods.allSatisfy { timing.fileLength >= 2 * $0 }, "모든 칸이 두 번 이상 돈다: \(longest)")
            }
        }
        #expect(MotionLoop.timing(longest: [90, 75, 60]).length == MotionLoop.maxLength)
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

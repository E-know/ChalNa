import AVFoundation
import CoreImage
import Foundation
import ImageIO
import Models
import Testing
@testable import FilmStillFeature

/// 칸의 회색값으로 원본 프레임 번호를 새긴 합성 영상으로 반복 순서·겹침·고정 영역을 확인한다.
/// `TEST_RUNNER_MOTION_INSPECT_DIR` 를 주면 결과 영상과 배치 파일을 그 폴더에 복사한다.
/// 복사본은 scripts/motion-print-inspect.swift 로 검사한다.
@Suite(.serialized)
struct MotionPrintRendererTests {
    /// 프레임 i 의 회색값. 한 프레임에 1씩 바뀌어 장면 전환으로 보이지 않는다.
    private static func gray(_ frame: Int) -> UInt32 { UInt32(20 + frame) }

    @Test func filmSingleStartsAtTheChosenFrameAndLoopsSeamlessly() async throws {
        let url = try await Self.movie(frames: 180)
        defer { try? FileManager.default.removeItem(at: url) }
        let renderer = FilmStillRenderer(url: url)
        let request = MotionRequest(layout: .single(key: 3.0), format: .story,
                                    grade: .init(), cover: .init())
        let output = try await renderer.motionPrint(request)
        try Self.keep(output, name: "film-single")
        let page = try #require(output.pages.first)
        #expect(output.pages.count == 1 && page.period == 90 && page.frames == 180)
        // 0..<180 전체가 한 장면이다. 대표 90번이 가운데에 오도록 39번부터 읽는다.
        let window = try #require(output.windows.first ?? nil)
        #expect(abs(window.lowerBound - 39.0 / 30) < 1e-9 && abs(window.upperBound - 141.0 / 30) < 1e-9)
        let plan = try #require(MotionLoop.plan(range: 0..<180, key: 90, period: 90))
        // 원본도 재생기와 같은 색 관리를 거친 값과 비교한다.
        let source = try await Self.read(url).map { Double($0.center.r) }

        let frames = try await Self.read(page.url)
        #expect(frames.count == 180)
        #expect(frames.first?.width == 1080 && frames.first?.height == 1920)
        for (j, frame) in frames.enumerated() {
            let expected = Self.expected(plan.outputFrame(j), plan: plan, source: source)
            let value = Double(frame.center.r)
            #expect(abs(value - expected) <= 3, "frame \(j): \(value) vs \(expected)")
        }
        // 0번 프레임과 포스터는 같은 장면을 고른 정지 인화와 같다.
        let still = try Self.decode(await renderer.jpeg(at: 3.0, format: .story))
        let poster = try Self.decode(page.poster)
        #expect(abs(Int(Self.pixel(still).r) - Int(frames[0].center.r)) <= 4)
        #expect(abs(Int(Self.pixel(poster).r) - Int(Self.pixel(still).r)) <= 2)

        let asset = AVURLAsset(url: page.url)
        #expect(try await asset.loadTracks(withMediaType: .audio).isEmpty)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        #expect(abs(try await track.load(.nominalFrameRate) - 30) < 0.01)
        #expect(try await track.load(.preferredTransform).isIdentity)
    }

    @Test func filmMotionNeverCrossesIntoTheNextClip() async throws {
        let url = try await Self.movie(frames: 180, cutAt: 100)
        defer { try? FileManager.default.removeItem(at: url) }
        let renderer = FilmStillRenderer(url: url)
        let request = MotionRequest(layout: .single(key: 110.0 / 30), format: .feed,
                                    grade: .init(), cover: .init())
        let output = try await renderer.motionPrint(request)
        try Self.keep(output, name: "film-cut")
        let page = try #require(output.pages.first)
        // 100..<180 의 80프레임에서 겹침을 빼고 0.5초 단위로 맞추면 2초(60프레임) 주기다.
        // 5초를 넘도록 세 번 이어 붙인다.
        #expect(page.period == 60 && page.frames == 180)
        let window = try #require(output.windows.first ?? nil)
        #expect(window.lowerBound >= 100.0 / 30 - 1e-9)
        let frames = try await Self.read(page.url)
        #expect(frames.count == 180)
        #expect(frames.first?.height == 1350)
        // 컷 뒤 장면은 빨간색이다. 앞 장면(회색)이 한 프레임도 섞이지 않는다.
        for (j, frame) in frames.enumerated() {
            #expect(Int(frame.center.r) - Int(frame.center.g) > 80, "frame \(j): \(frame.center)")
        }
    }

    @Test func stripCellsShareOnePeriodWhileThePaperStaysStill() async throws {
        let url = try await Self.movie(frames: 240)
        defer { try? FileManager.default.removeItem(at: url) }
        let renderer = FilmStillRenderer(url: url)
        let strip = FilmStripSelection(frames: [1.0, 4.0, 7.0].map { FilmStripFrame(seconds: $0) }, paper: .ink)
        let output = try await renderer.motionPrint(
            MotionRequest(layout: .strip(strip), format: .story, grade: .init(), cover: .init()))
        try Self.keep(output, name: "film-strip")
        let page = try #require(output.pages.first)
        #expect(output.pages.count == 1 && output.windows.count == 3)
        #expect(output.windows.allSatisfy { $0 != nil })
        // 첫 칸은 영상 시작(30번)에 가까워 창이 0부터지만 주기는 모두 같다.
        #expect(page.period == 90)
        let frames = try await Self.read(page.url)
        #expect(frames.count == 180)
        let geometry = FilmStripGeometry(format: .story, paper: .none, count: 3)
        let gap = Int(geometry.rect(for: 0).maxY) + 6
        let paper = frames.map { $0.pixel(x: 540, y: gap) }
        #expect(paper.allSatisfy { max(abs(Int($0.r) - Int(paper[0].r)), abs(Int($0.g) - Int(paper[0].g))) <= 3 })
        let cell = frames.map { $0.pixel(x: 540, y: Int(geometry.rect(for: 1).midY)) }
        #expect(Set(cell.map { Int($0.r) / 8 }).count > 4, "가운데 칸이 움직여야 한다")
    }

    @Test func seriesWritesOneLoopPerPage() async throws {
        let url = try await Self.movie(frames: 120)
        defer { try? FileManager.default.removeItem(at: url) }
        let renderer = FilmStillRenderer(url: url)
        let strip = FilmStripSelection(frames: [0.5, 2.0, 3.5].map { FilmStripFrame(seconds: $0) }, paper: .light)
        let output = try await renderer.motionPrint(
            MotionRequest(layout: .series(strip), format: .feed, grade: .init(),
                          cover: .init(paper: .white, title: "")))
        #expect(output.pages.map(\.url.lastPathComponent) == ["ChalNa-01.mp4", "ChalNa-02.mp4", "ChalNa-03.mp4"])
        #expect(output.pages.allSatisfy { $0.period == 90 })
        for page in output.pages {
            #expect(FileManager.default.fileExists(atPath: page.url.path))
            #expect(try await Self.read(page.url, stride: 30).first?.height == 1350)
        }
    }

    /// Live Photo 칸은 대표 사진 시각부터 돌고, `길이 조절` 구간을 주면 그 안에서만 반복한다.
    @Test func livePhotoCellStartsAtItsStillImageTimeAndTrimKeepsTheLoopInside() async throws {
        let live = try await Self.movie(frames: 90, stillImageTime: 1.0)
        defer { try? FileManager.default.removeItem(at: live) }
        let photos = try PrintPhotoSet(images: [Self.photo(gray: 90), Self.gradientPhoto(), Self.photo(gray: 90)],
                                       thumbnails: [Data([1]), Data([2]), Data([3])])
        let renderer = FilmStillRenderer(photos: photos)
        let clip = try await FilmStillRenderer.livePhotoClip(live)
        let time = try #require(await FilmStillRenderer.stillImageTime(clip.asset))
        #expect(abs(time.seconds - 1.0) < 0.001)
        var strip = FilmStripSelection(frames: (0..<3).map { FilmStripFrame(seconds: Double($0)) }, paper: .light)
        strip.layout = PrintLayout(shape: .threeRows)
        // 같은 비율 세 장의 세 줄 채우기는 필름의 세 컷과 같은 칸이다.
        let cell = FilmStripGeometry(format: .story, paper: PrintCover().paper, count: 3).rect(for: 0)
        let source = try await Self.read(live)

        // 길이를 조절하지 않으면 3초 쌍 영상은 그 길이 그대로 3초 주기로 돌고, 대표 사진(30번)부터 돈다.
        // 이음매에 쓸 프레임을 떼어 2.5초로 줄이지 않는다. 5초 이상이 되도록 두 바퀴(6초)를 넣는다.
        let whole = try await renderer.motionPrint(
            MotionRequest(layout: .strip(strip), format: .story, grade: .init(), cover: .init(), clips: [live, nil, nil]))
        try Self.keep(whole, name: "live-whole")
        #expect(whole.pages[0].period == 90 && whole.pages[0].frames == 180 && whole.windows == [nil, nil, nil])
        let first = try await Self.read(whole.pages[0].url, stride: 30)[0].pixel(x: Int(cell.midX), y: Int(cell.midY))
        #expect(abs(Int(first.r) - Int(source[30].center.r)) <= 4)

        // 1.5~2.9초(45~86번, 1.4초)로 자르면 가장 가까운 0.5초인 1.5초 주기로 그 42프레임 안에서만 돈다.
        // 모자란 3프레임은 끝 프레임에 머문다. 대표 사진이 구간 밖이라 구간 앞쪽에서 시작한다.
        let trimmed = try await renderer.motionPrint(
            MotionRequest(layout: .strip(strip), format: .story, grade: .init(), cover: .init(), clips: [live, nil, nil],
                          trims: [1.5...2.9, nil, nil]))
        try Self.keep(trimmed, name: "live-trim")
        // 1.5초 주기는 5초 이상이 되도록 네 번(6초) 넣는다.
        #expect(trimmed.pages[0].period == 45 && trimmed.pages[0].frames == 180)
        let values = try await Self.read(trimmed.pages[0].url).map { Int($0.pixel(x: Int(cell.midX), y: Int(cell.midY)).r) }
        let low = Int(source[45].center.r), high = Int(source[86].center.r)
        #expect(values.allSatisfy { $0 >= low - 4 && $0 <= high + 4 }, "\(low)...\(high) \(values)")
        #expect(Set(values.map { $0 / 4 }).count > 3, "구간 안에서는 움직여야 한다")
        #expect((0..<(values.count - 45)).allSatisfy { abs(values[$0] - values[$0 + 45]) <= 3 }, "1.5초마다 반복")
    }

    /// Live Photo가 아닌 사진 칸은 영상 내내 정지 인화 그대로다. 확대·축소로 움직이는 척하지 않는다.
    /// 가로로 밝아지는 사진이라 조금만 확대해도 칸 가장자리의 밝기가 바뀐다.
    @Test func plainPhotoCellsStayStillLikeThePrint() async throws {
        let photos = try PrintPhotoSet(images: [Self.gradientPhoto(), Self.gradientPhoto(), Self.gradientPhoto()],
                                       thumbnails: [Data([1]), Data([2]), Data([3])])
        let renderer = FilmStillRenderer(photos: photos)
        var strip = FilmStripSelection(frames: (0..<3).map { FilmStripFrame(seconds: Double($0)) }, paper: .light)
        strip.layout = PrintLayout(shape: .threeRows)
        let output = try await renderer.motionPrint(
            MotionRequest(layout: .strip(strip), format: .story, grade: .init(), cover: .init(), clips: [nil, nil, nil]))
        try Self.keep(output, name: "photo-strip-still")
        let page = try #require(output.pages.first)
        #expect(page.period == 90 && output.windows == [nil, nil, nil])
        let frames = try await Self.read(page.url)
        #expect(frames.count == 180)
        let still = try Self.decode(page.poster)
        let geometry = FilmStripGeometry(format: .story, paper: PrintCover().paper, count: 3)
        for index in 0..<3 {
            let rect = geometry.rect(for: index)
            for x in [rect.minX + rect.width * 0.05, rect.midX, rect.maxX - rect.width * 0.05] {
                let values = frames.map { Int($0.pixel(x: Int(x), y: Int(rect.midY)).r) }
                let print = Int(Self.pixel(still, x: Int(x), y: Int(rect.midY)).r)
                #expect(values.allSatisfy { abs($0 - print) <= 3 }, "칸 \(index) x=\(Int(x)): \(print) \(values)")
            }
        }
        #if DEBUG
        // 검사 도구에 넘기는 움직이는 칸이 없다.
        let layout = page.url.deletingLastPathComponent().appendingPathComponent("ChalNa.layout.json")
        let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: layout)) as? [String: Any])
        #expect((json["moving"] as? [[Double]])?.isEmpty == true)
        #endif
    }

    /// 라이브 포토카드의 배치·사진별 색감이 영상에도 그대로 들어간다. 0번 프레임은 정지 인화와 같다.
    @Test func photoLayoutAndPerPhotoColorReachTheMovingPrint() async throws {
        let photos = try PrintPhotoSet(images: [Self.tinted(), Self.tinted(), Self.gradientPhoto()],
                                       thumbnails: [Data([1]), Data([2]), Data([3])])
        let renderer = FilmStillRenderer(photos: photos)
        var strip = FilmStripSelection(frames: (0..<3).map { FilmStripFrame(seconds: Double($0)) }, paper: .ink)
        strip.layout = PrintLayout(shape: .oneOverTwo)
        strip.frames[1].grade = FilmGrade(style: .silver)
        strip.frames[2].cell = PrintCellFraming(zoom: 1.4, x: 0.2)
        let output = try await renderer.motionPrint(
            MotionRequest(layout: .strip(strip), format: .story, grade: .init(), cover: .init(), clips: [nil, nil, nil]))
        try Self.keep(output, name: "photo-layout")
        let page = try #require(output.pages.first)
        let frames = try await Self.read(page.url, stride: 15)
        let area = PrintLayoutGeometry.area(format: .story, paper: .none)
        let rects = PrintLayoutGeometry.rects(.oneOverTwo, aspects: photos.aspects, area: area, style: .fill)
        let first = frames[0]
        let warm = first.pixel(x: Int(rects[0].midX), y: Int(rects[0].midY))
        let gray = first.pixel(x: Int(rects[1].midX), y: Int(rects[1].midY))
        #expect(Int(warm.r) - Int(warm.g) > 80, "첫 칸은 모든 사진의 색감(원본)")
        #expect(abs(Int(gray.r) - Int(gray.g)) < 20, "둘째 칸만 흑백")
        // 위 칸과 아래 칸 사이 종이는 멈춰 있고 검정이다.
        let gap = (x: Int(rects[0].midX), y: Int(rects[0].maxY) + 7)
        let paper = frames.map { Int($0.pixel(x: gap.x, y: gap.y).r) }
        #expect(paper.allSatisfy { $0 < 40 }, "\(paper)")
        // 정지 인화와 0번 프레임이 같은 배치다.
        let still = try Self.decode(await renderer.stripJPEG(strip, format: .story, cover: .init()))
        for rect in rects {
            let x = Int(rect.minX + rect.width * 0.3), y = Int(rect.midY)
            let a = first.pixel(x: x, y: y), b = Self.pixel(still, x: x, y: y)
            #expect(abs(Int(a.r) - Int(b.r)) <= 6 && abs(Int(a.g) - Int(b.g)) <= 6, "\(rect) \(a) \(b)")
        }
    }

    /// 칸마다 자기 주기로 돈다. 2.5초(75프레임)와 2초(60프레임) 칸이면 영상은 최소공배수인 300프레임(10초)이다.
    /// 어느 칸도 줄이지 않는다. 10초 상한으로 긴 칸을 줄이던 예전 규칙이면 두 칸 모두 60프레임마다 같은 장면이었다.
    /// 사용자 예시: 3초와 1.5초 Live Photo는 최소공배수 3초를 5초 이상이 되도록 두 바퀴 넣어 6초 영상이다.
    @Test func stripCellsLoopOnTheirOwnPeriodsOverTheirLeastCommonMultiple() async throws {
        // 3.07초는 가장 가까운 0.5초인 3초로 돈다.
        let long = try await Self.movie(frames: 92, stillImageTime: 1.5)
        // 짧은 쌍 영상은 빨간 장면이라 어느 칸인지 색으로 구별한다.
        let short = try await Self.movie(frames: 45, cutAt: 0, stillImageTime: 0.5)
        defer { for url in [long, short] { try? FileManager.default.removeItem(at: url) } }
        let photos = try PrintPhotoSet(images: [Self.photo(gray: 90), Self.gradientPhoto(), Self.photo(gray: 90)],
                                       thumbnails: [Data([1]), Data([2]), Data([3])])
        let renderer = FilmStillRenderer(photos: photos)
        var strip = FilmStripSelection(frames: (0..<3).map { FilmStripFrame(seconds: Double($0)) }, paper: .light)
        strip.layout = PrintLayout(shape: .threeRows)
        let output = try await renderer.motionPrint(
            MotionRequest(layout: .strip(strip), format: .story, grade: .init(), cover: .init(),
                          clips: [long, nil, short]))
        try Self.keep(output, name: "photo-strip-lcm")
        let page = try #require(output.pages.first)
        #expect(page.period == 90 && page.frames == 180)
        let frames = try await Self.read(page.url)
        #expect(frames.count == 180)

        let geometry = FilmStripGeometry(format: .story, paper: PrintCover().paper, count: 3)
        func samples(_ index: Int, x: CGFloat? = nil) -> [(r: Int, g: Int)] {
            let rect = geometry.rect(for: index)
            return frames.map { frame in
                let pixel = frame.pixel(x: Int(x ?? rect.midX), y: Int(rect.midY))
                return (Int(pixel.r), Int(pixel.g))
            }
        }
        let ends = [samples(0), samples(2)]
        let redEnd = try #require(ends.firstIndex { $0[0].r - $0[0].g > 80 })
        let shortCell = ends[redEnd].map(\.r), longCell = ends[1 - redEnd].map(\.r)
        #expect((0..<90).allSatisfy { abs(longCell[$0] - longCell[$0 + 90]) <= 3 }, "긴 칸은 90프레임마다 반복")
        #expect((0..<135).allSatisfy { abs(shortCell[$0] - shortCell[$0 + 45]) <= 3 }, "짧은 칸은 45프레임마다 반복")
        #expect((0..<135).contains { abs(longCell[$0] - longCell[$0 + 45]) > 10 }, "긴 칸이 짧은 칸 주기로 잘리지 않음")
        #expect((0..<150).contains { abs(shortCell[$0] - shortCell[$0 + 30]) > 10 }, "짧은 칸은 1초보다 길게 돈다")
        // 두 칸 모두 0번 프레임은 대표 사진이다(긴 칸 45번, 짧은 칸 15번). 원본도 같은 색 관리를 거쳐 읽는다.
        let longSource = try await Self.read(long), shortSource = try await Self.read(short)
        #expect(abs(longCell[0] - Int(longSource[45].center.r)) <= 4)
        #expect(abs(shortCell[0] - Int(shortSource[15].center.r)) <= 4)

        // 가운데 일반 사진 칸은 처음부터 끝까지 멈춰 있다.
        let middle = geometry.rect(for: 1)
        for x in [middle.minX + middle.width * 0.05, middle.maxX - middle.width * 0.05] {
            let edge = samples(1, x: x).map(\.r)
            #expect(edge.allSatisfy { abs($0 - edge[0]) <= 3 }, "가운데 칸은 멈춰 있어야 한다: \(edge)")
        }
        #if DEBUG
        // 검사 도구에는 움직이는 두 칸만 넘긴다.
        let layout = page.url.deletingLastPathComponent().appendingPathComponent("ChalNa.layout.json")
        let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: layout)) as? [String: Any])
        #expect((json["cellPeriods"] as? [Double])?.map { Int(($0 * 30).rounded()) } == [90, 45])
        #expect(json["period"] as? Double == 3)
        #endif
    }

    @Test func filmCellTooShortToLoopStaysStill() async throws {
        // 0..<20 은 0.7초라 반복할 수 없다. 이 칸은 멈춘 채로 3초 한 바퀴를 두 번 넣는다.
        let url = try await Self.movie(frames: 180, cutAt: 20)
        defer { try? FileManager.default.removeItem(at: url) }
        let renderer = FilmStillRenderer(url: url)
        let output = try await renderer.motionPrint(
            MotionRequest(layout: .single(key: 10.0 / 30), format: .story,
                          grade: .init(), cover: .init()))
        let page = try #require(output.pages.first)
        #expect(page.period == 90 && output.windows == [nil])
        let frames = try await Self.read(page.url, stride: 15)
        #expect(frames.count == 12)
        #expect(frames.allSatisfy { abs(Int($0.center.r) - Int(frames[0].center.r)) <= 3 })
        #if DEBUG
        // 검사 도구에 넘기는 움직이는 칸이 없다.
        let layout = page.url.deletingLastPathComponent().appendingPathComponent("ChalNa.layout.json")
        let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: layout)) as? [String: Any])
        #expect((json["moving"] as? [[Double]])?.isEmpty == true)
        #endif
    }

    @Test func newRequestsReplaceTheFilesOfTheOldOne() async throws {
        let url = try await Self.movie(frames: 90)
        defer { try? FileManager.default.removeItem(at: url) }
        let renderer = FilmStillRenderer(url: url)
        let request = MotionRequest(layout: .single(key: 1.0), format: .feed,
                                    grade: .init(), cover: .init())
        let first = try await renderer.motionPrint(request)
        let second = try await renderer.motionPrint(request)
        #expect(!FileManager.default.fileExists(atPath: first.pages[0].url.path))
        #expect(FileManager.default.fileExists(atPath: second.pages[0].url.path))
    }

    // MARK: - 기대값

    /// 겹침은 sRGB 부호화 값에서 섞는다.
    private static func expected(_ frame: MotionLoopFrame, plan: MotionLoopPlan, source: [Double]) -> Double {
        let primary = source[plan.windowStart + frame.primary]
        guard let blend = frame.blend else { return primary }
        return frame.weight * primary + (1 - frame.weight) * source[plan.windowStart + blend]
    }

    // MARK: - 도우미

    private static func keep(_ output: MotionPrintOutput, name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["MOTION_INSPECT_DIR"] else { return }
        let destination = URL(fileURLWithPath: folder).appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let source = try #require(output.pages.first).url.deletingLastPathComponent()
        for file in try FileManager.default.contentsOfDirectory(atPath: source.path) {
            try FileManager.default.copyItem(at: source.appendingPathComponent(file),
                                             to: destination.appendingPathComponent(file))
        }
    }

    struct Frame {
        let width: Int
        let height: Int
        let pixels: [UInt8]

        func pixel(x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8) {
            let index = (y * width + x) * 4
            return (pixels[index], pixels[index + 1], pixels[index + 2])
        }

        var center: (r: UInt8, g: UInt8, b: UInt8) { pixel(x: width / 2, y: height / 2) }
    }

    /// 출력 영상을 sRGB RGBA8로 풀어 읽는다. `stride` 번째 프레임만 남긴다.
    private static func read(_ url: URL, stride: Int = 1) async throws -> [Frame] {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
        ])
        reader.add(output)
        try #require(reader.startReading())
        let context = CIContext()
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        var frames: [Frame] = []
        var index = 0
        while let sample = output.copyNextSampleBuffer() {
            defer { index += 1 }
            guard index % stride == 0, let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            let image = CIImage(cvPixelBuffer: buffer)
            let width = Int(image.extent.width), height = Int(image.extent.height)
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            // 검사하는 지점은 위아래가 대칭이라 행 순서와 무관하다.
            context.render(image, toBitmap: &pixels, rowBytes: width * 4, bounds: image.extent,
                           format: .RGBA8, colorSpace: space)
            frames.append(Frame(width: width, height: height, pixels: pixels))
        }
        try #require(reader.status == .completed)
        return frames
    }

    private static func decode(_ data: Data) throws -> CGImage {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    private static func pixel(_ image: CGImage, x: Int? = nil, y: Int? = nil) -> (r: UInt8, g: UInt8, b: UInt8) {
        var rgba = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &rgba, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let crop = image.cropping(to: CGRect(x: x ?? image.width / 2, y: y ?? image.height / 2, width: 1, height: 1))!
        context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (rgba[0], rgba[1], rgba[2])
    }

    private static func photo(gray: UInt8) throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: 360, height: 640, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let value = CGFloat(gray) / 255
        context.setFillColor(CGColor(srgbRed: value, green: value, blue: value, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 360, height: 640))
        return try #require(context.makeImage())
    }

    /// 왼쪽에서 오른쪽으로 밝아지는 붉은 세로 사진. 흑백 색감을 주면 채도가 사라지고, 확대하면 가장자리가 바뀐다.
    private static func tinted() throws -> CGImage {
        let width = 360, height = 640
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        for column in 0..<width {
            let value = 0.45 + 0.55 * CGFloat(column) / CGFloat(width - 1)
            context.setFillColor(CGColor(srgbRed: value, green: value * 0.3, blue: value * 0.25, alpha: 1))
            context.fill(CGRect(x: column, y: 0, width: 1, height: height))
        }
        return try #require(context.makeImage())
    }

    /// 왼쪽 검정에서 오른쪽 흰색으로 밝아지는 사진. 확대하면 칸 가장자리의 밝기가 바뀐다.
    private static func gradientPhoto() throws -> CGImage {
        let width = 360, height = 640
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        for column in 0..<width {
            let value = CGFloat(column) / CGFloat(width - 1)
            context.setFillColor(CGColor(srgbRed: value, green: value, blue: value, alpha: 1))
            context.fill(CGRect(x: column, y: 0, width: 1, height: height))
        }
        return try #require(context.makeImage())
    }

    /// 180×320 세로 30fps 영상. 프레임 번호를 회색값으로 새긴다. `cutAt` 부터는 빨간 장면이다.
    /// `stillImageTime` 을 주면 Live Photo처럼 대표 사진 시각 메타데이터 트랙을 넣는다.
    private static func movie(frames count: Int, cutAt: Int? = nil, stillImageTime: Double? = nil) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        defer { if writer.status != .completed { try? FileManager.default.removeItem(at: url) } }
        let width = 180, height = 320
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [AVVideoAllowFrameReorderingKey: false,
                                              AVVideoAverageBitRateKey: 4_000_000],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        var metadata: AVAssetWriterInputMetadataAdaptor?
        if stillImageTime != nil {
            let spec: [String: Any] = [
                kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as String:
                    "mdta/com.apple.quicktime.still-image-time",
                kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as String:
                    "com.apple.metadata.datatype.int8",
            ]
            var description: CMFormatDescription?
            CMMetadataFormatDescriptionCreateWithMetadataSpecifications(
                allocator: kCFAllocatorDefault, metadataType: kCMMetadataFormatType_Boxed,
                metadataSpecifications: [spec] as CFArray, formatDescriptionOut: &description)
            let metadataInput = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil,
                                                   sourceFormatHint: description)
            writer.add(metadataInput)
            metadata = AVAssetWriterInputMetadataAdaptor(assetWriterInput: metadataInput)
        }
        try #require(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        if let metadata, let stillImageTime {
            let item = AVMutableMetadataItem()
            item.key = "com.apple.quicktime.still-image-time" as NSString
            item.keySpace = AVMetadataKeySpace(rawValue: "mdta")
            item.value = 0 as NSNumber
            item.dataType = "com.apple.metadata.datatype.int8"
            let time = CMTimeRange(start: CMTime(seconds: stillImageTime, preferredTimescale: 600),
                                   duration: CMTime(value: 1, timescale: 30))
            try #require(metadata.append(AVTimedMetadataGroup(items: [item], timeRange: time)))
            metadata.assetWriterInput.markAsFinished()
        }
        let pool = try #require(adaptor.pixelBufferPool)
        for index in 0..<count {
            while !input.isReadyForMoreMediaData {
                try #require(writer.status == .writing)
                try await Task.sleep(for: .milliseconds(1))
            }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            let frame = try #require(buffer)
            CVPixelBufferLockBaseAddress(frame, [])
            let base = try #require(CVPixelBufferGetBaseAddress(frame))
            let value = gray(index)
            // BGRA little-endian: 0xAARRGGBB
            // 컷 뒤는 빨간 장면이다. 이 장면도 한 프레임에 1씩 밝아진다.
            let color: UInt32 = if let cutAt, index >= cutAt {
                0xFF00_2020 | UInt32(160 + index - cutAt) << 16
            } else {
                0xFF00_0000 | value * 0x010101
            }
            for y in 0..<height {
                base.advanced(by: y * CVPixelBufferGetBytesPerRow(frame)).assumingMemoryBound(to: UInt32.self)
                    .update(repeating: color, count: width)
            }
            CVPixelBufferUnlockBaseAddress(frame, [])
            try #require(adaptor.append(frame, withPresentationTime: CMTime(value: Int64(index), timescale: 30)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        try #require(writer.status == .completed)
        return url
    }
}

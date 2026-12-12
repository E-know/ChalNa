import Models
import AVFoundation
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import FilmStillFeature

struct FilmStillRendererTests {
    @Test func coverTitleKeepsWholeGraphemesAndTypingSpaces() {
        let family = "👩🏽‍🚀"
        let title = String(repeating: "한", count: 23) + family
        #expect(PrintCover.normalizedTitle(title + "東京") == title)
        #expect(PrintCover.normalizedTitle("  여름\r\nの\t海  ") == "  여름 の 海  ")
    }

    @Test(arguments: FilmStillFormat.allCases)
    func coverProtectsFullPhotoEdgesAndKeepsTextInTheFooter(_ format: FilmStillFormat) async throws {
        let url = try await movie()
        defer { try? FileManager.default.removeItem(at: url) }
        let renderer = FilmStillRenderer(url: url)
        let original = try await renderer.jpeg(at: 0, format: format)
        let hidden = try await renderer.jpeg(at: 0, format: format, grade: .init(),
                                             cover: .init(paper: .none, title: "숨긴 제목"))
        #expect(original == hidden)
        let paper: PrintPaper = format == .story ? .white : .ink
        let cover = PrintCover(paper: paper, title: "제주, 夏の海 🌅")
        let image = try decode(await renderer.jpeg(at: 0, format: format, grade: .init(), cover: cover))
        #expect(image.width == 1080 && image.height == format.height)
        let foot = image.height - 182
        let margin = try pixel(image, x: 20, y: 120)
        let above = try pixel(image, x: 540, y: 40)
        let separator = try pixel(image, x: 540, y: foot + 36)
        #expect(paper == .ink ? margin.r < 60 && above.r < 60 : margin.r > 230 && above.r > 230)
        #expect(separator.r > 90 && separator.r < 200)

        let top = try pixel(image, x: 540, y: 75)
        let bottom = try pixel(image, x: 540, y: foot - 20)
        let dateX = 540 + Int(Double(foot - 54) * 9 / 16 * 0.45)
        let date = try pixel(image, x: dateX, y: foot - 20)
        #expect(top.r > 180 && top.g < 60 && top.b < 60)
        #expect(bottom.r > 180 && bottom.g > 180 && bottom.b < 60)
        #expect(min(date.r, date.g, date.b) > 200)

        let text = try footerInk(image, on: paper, columns: 0..<1080)
        try #require(!text.bounds.isNull)
        #expect(text.bounds.minX >= 54 && text.bounds.minX < 70 && text.bounds.maxX < 804)
        #expect(abs(text.bounds.midY - CGFloat(foot + 95)) < 14)
    }

    @Test(arguments: FilmStillFormat.allCases)
    func coverUsesSharedStripGeometryAndOverridesStripPaper(_ format: FilmStillFormat) async throws {
        let url = try await movie()
        defer { try? FileManager.default.removeItem(at: url) }
        let renderer = FilmStillRenderer(url: url)
        var strip = FilmStripSelection(duration: 1)
        strip.frames[0].position = 0
        strip.frames[2].position = 1
        let base = try await renderer.stripJPEG(strip, format: format)
        let hidden = try await renderer.stripJPEG(strip, format: format, cover: .init(title: "숨긴 제목"))
        #expect(base == hidden)
        let image = try decode(await renderer.stripJPEG(strip, format: format, cover: .init(paper: .ink)))
        let rows = (0..<3).map(FilmStripGeometry(format: format, paper: .ink).rect(for:))
        #expect(rows[0].minY == 54 && rows[2].maxY == CGFloat(format.height - 182))
        #expect(rows.allSatisfy { $0.minX == 54 && $0.width == 972 && $0.integral == $0 })
        for index in 0..<2 {
            #expect(rows[index + 1].minY - rows[index].maxY == 14)
            let gap = try pixel(image, x: 540, y: Int(rows[index].maxY) + 7)
            #expect(abs(Int(gap.r) - 33) < 9)
        }
        let top = try pixel(image, x: 540, y: 74)
        let bottom = try pixel(image, x: 540, y: image.height - 202)
        #expect(top.r > 180 && top.g < 60 && top.b < 60)
        #expect(bottom.r > 180 && bottom.g > 180 && bottom.b < 60)
        let empty = try footerInk(image, on: .ink, columns: 0..<1080)
        #expect(empty.bounds.isNull)
    }

    @Test func repeatedSeriesPrintsThreeDistinctNumbersOutsideTheFittedTitle() async throws {
        let url = try await movie()
        defer { try? FileManager.default.removeItem(at: url) }
        let renderer = FilmStillRenderer(url: url)
        let selection = FilmStripSelection(frames: Array(repeating: FilmStripFrame(seconds: 0.5), count: 3),
                                           paper: .ink)
        let title = String(repeating: "제주東京여🌊", count: 4)
        let cover = PrintCover(paper: .white, title: title)
        let photos = try await renderer.seriesJPEGs(selection, format: .feed, cover: cover)
        try #require(photos.count == 3)
        var numbers = Set<Data>()
        var titles = Set<Data>()
        for data in photos {
            let image = try decode(data)
            #expect(image.width == 1080 && image.height == 1350)
            try checkFrame(image, index: 2)
            let label = try footerInk(image, on: .white, columns: 0..<804)
            let gap = try footerInk(image, on: .white, columns: 804..<860)
            let number = try footerInk(image, on: .white, columns: 860..<1080)
            try #require(!label.bounds.isNull && !number.bounds.isNull)
            #expect(label.bounds.width > 600 && label.bounds.minX >= 54)
            #expect(gap.bounds.isNull)
            #expect(number.bounds.maxX <= 1026 && number.bounds.maxX > 1010)
            #expect(abs(label.bounds.midY - number.bounds.midY) < 12)
            titles.insert(label.mask)
            numbers.insert(number.mask)
        }
        #expect(titles.count == 1 && numbers.count == 3)
        let plain = try await renderer.seriesJPEGs(selection, format: .feed)
        let reset = try await renderer.seriesJPEGs(selection, format: .feed, cover: .init(title: title))
        #expect(reset == plain && Set(reset).count == 1)
    }

    /// 구분선 아래의 실제 글자 위치와 픽셀을 읽는다. 종이와 반대되는 밝기만 집계한다.
    private func footerInk(_ image: CGImage, on paper: PrintPaper, columns: Range<Int>) throws
        -> (bounds: CGRect, mask: Data) {
        let rect = CGRect(x: columns.lowerBound, y: image.height - 137, width: columns.count, height: 100)
        let footer = try #require(image.cropping(to: rect))
        let context = try #require(CGContext(data: nil, width: footer.width, height: footer.height,
                                             bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                             bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.draw(footer, in: CGRect(x: 0, y: 0, width: footer.width, height: footer.height))
        let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        var bounds = CGRect.null
        var mask = Data(capacity: footer.width * footer.height)
        for y in 0..<footer.height {
            for x in 0..<footer.width {
                let value = bytes[y * context.bytesPerRow + x]
                let ink = paper == .ink ? value > 130 : value < 140
                mask.append(ink ? 1 : 0)
                if ink { bounds = bounds.union(CGRect(x: x, y: y, width: 1, height: 1)) }
            }
        }
        return (bounds.isNull ? .null : bounds.offsetBy(dx: rect.minX, dy: rect.minY), mask)
    }

    @Test(arguments: FilmStillFormat.allCases)
    func seriesKeepsReverseOrderAndEveryFullFrameEdge(_ format: FilmStillFormat) async throws {
        let url = try await movie()
        defer { try? FileManager.default.removeItem(at: url) }
        let renderer = FilmStillRenderer(url: url)
        let selection = FilmStripSelection(frames: [
            FilmStripFrame(seconds: 1, position: 0),
            FilmStripFrame(seconds: 0.5, position: 1),
            FilmStripFrame(seconds: 0, position: 0.25),
        ], paper: .ink)
        let photos = try await renderer.seriesJPEGs(selection, format: format)
        try #require(photos.count == 3)
        for (data, moment) in zip(photos, [3, 2, 0]) {
            let image = try decode(data)
            #expect(image.width == 1080 && image.height == format.height)
            try checkFrame(image, index: moment)
            // 단일 인화의 상하 크롭이나 검정 인화지 없이 영상 전체와 날짜 자리가 남아야 한다.
            let top = try pixel(image, x: 540, y: 20)
            let bottom = try pixel(image, x: 540, y: image.height - 20)
            let date = try pixel(image, x: format == .story ? 1050 : 900, y: image.height - 20)
            #expect(top.r > 180 && top.g < 60 && top.b < 60)
            #expect(bottom.r > 180 && bottom.g > 180 && bottom.b < 60)
            #expect(min(date.r, date.g, date.b) > 200)
        }
    }

    @Test func seriesRepeatsIdenticalTimesAndMatchesSinglePhotoGrade() async throws {
        let url = try await movie(nativePatches: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let renderer = FilmStillRenderer(url: url)
        let selection = FilmStripSelection(frames: [
            FilmStripFrame(seconds: 0.5, position: 1),
            FilmStripFrame(seconds: 0, position: 0.5),
            FilmStripFrame(seconds: 0.5, position: 0),
        ], paper: .light)
        let grade = FilmGrade(style: .sunset, intensity: 75)
        let photos = try await renderer.seriesJPEGs(selection, format: .feed, grade: grade)
        try #require(photos.count == 3)
        #expect(photos[0] == photos[2] && photos[0] != photos[1])
        for index in 0..<2 {
            let expected = try await renderer.jpeg(at: selection.frames[index].seconds, format: .feed, grade: grade)
            #expect(photos[index] == expected)
            #expect(try warmth(decode(photos[index])) > 10)
        }
    }

    @Test func seriesNeverReturnsPartialResultsForMissingInvalidOrCancelledInput() async throws {
        let url = try await movie()
        defer { try? FileManager.default.removeItem(at: url) }
        let renderer = FilmStillRenderer(url: url)
        let valid = FilmStripSelection(duration: 1)
        var missing = valid
        missing.frames.remove(at: 1)
        var invalid = valid
        invalid.frames[1].seconds = .nan
        for selection in [missing, invalid] {
            await #expect(throws: (any Error).self) {
                try await renderer.seriesJPEGs(selection, format: .story)
            }
        }
        let previous = Task { try await renderer.seriesJPEGs(valid, format: .story) }
        previous.cancel()
        await #expect(throws: CancellationError.self) { try await previous.value }
        let recovered = try await renderer.seriesJPEGs(valid, format: .story)
        #expect(recovered.count == 3)
    }

    @Test func nativeStoryPreservesOriginalAndBlendsWarmAndCoolMidtones() async throws {
        let url = try await movie(nativePatches: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let renderer = FilmStillRenderer(url: url)
        let original = try await renderer.jpeg(at: 0, format: .story)
        let reference = try decode(original)
        #expect(reference.width == 1080 && reference.height == 1920)
        let initial = try warmth(reference)
        #expect(abs(initial) < 10)
        for style in [FilmPrint.sunset, .tide] {
            let zero = try await renderer.jpeg(at: 0, format: .story, grade: .init(style: style, intensity: 0))
            #expect(zero == original)
            let half = try await renderer.jpeg(at: 0, format: .story, grade: .init(style: style, intensity: 50))
            let full = try await renderer.jpeg(at: 0, format: .story, grade: .init(style: style))
            let sign = style == .sunset ? 1 : -1
            let middle = try (warmth(decode(half)) - initial) * sign
            let maximum = try (warmth(decode(full)) - initial) * sign
            #expect(middle > 6 && maximum > middle + 6, "\(style) at 50%: \(middle), 100%: \(maximum)")
            let above = try await renderer.jpeg(at: 0, format: .story, grade: .init(style: style, intensity: 140))
            #expect(above == full)
        }
        // 중복 적용이나 원본 캐시 변조 없이 기존 출력으로 돌아간다.
        let reset = try await renderer.jpeg(at: 0, format: .story, grade: .init(style: .original, intensity: 90))
        let below = try await renderer.jpeg(at: 0, format: .story, grade: .init(style: .silver, intensity: -10))
        #expect(reset == original && below == original)
    }

    @Test func silverGradesFeedBackgroundAndAllThreePhotosButLeavesPaperUntouched() async throws {
        let url = try await movie(nativePatches: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let renderer = FilmStillRenderer(url: url)
        let silver = FilmGrade(style: .silver)
        let feed = try decode(await renderer.jpeg(at: 0, format: .feed))
        let mono = try decode(await renderer.jpeg(at: 0, format: .feed, grade: silver))
        #expect(mono.width == 1080 && mono.height == 1350)
        for x in [820, 1020] {
            let before = try chroma(feed, x: x, y: 675)
            let after = try chroma(mono, x: x, y: 675)
            #expect(before > 100 && after < 8, "feed x=\(x): \(before) → \(after)")
        }
        var strip = FilmStripSelection(duration: 1)
        strip.paper = .ink
        let original = try await renderer.stripJPEG(strip, format: .story)
        let zero = try await renderer.stripJPEG(strip, format: .story, grade: .init(style: .tide, intensity: 0))
        #expect(original == zero)
        let base = try decode(original)
        let result = try decode(await renderer.stripJPEG(strip, format: .story, grade: silver))
        #expect(result.width == 1080 && result.height == 1920)
        for y in [342, 960, 1578] {
            let before = try chroma(base, x: 880, y: y)
            let after = try chroma(result, x: 880, y: y)
            #expect(before > 100 && after < 8, "strip y=\(y): \(before) → \(after)")
        }
        let paperBefore = try pixel(base, x: 20, y: 20)
        let paperAfter = try pixel(result, x: 20, y: 20)
        #expect(paperBefore == paperAfter)
    }

    @Test func swatchesUseCurrentTimeInStyleOrderAndKeepTheSelectedPhotoUnchanged() async throws {
        let url = try await movie(nativePatches: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let renderer = FilmStillRenderer(url: url)
        let photo = try await renderer.jpeg(at: 0, format: .feed)
        let samples = try await renderer.swatches(at: 0).map(decode)
        try #require(samples.count == 4)
        #expect(samples.allSatisfy { $0.width == 160 && $0.height == 110 })
        #expect(try abs(warmth(samples[0])) < 10)
        #expect(try warmth(samples[1]) > 12)
        #expect(try warmth(samples[2]) < -12)
        #expect(try chroma(samples[3], x: 130, y: 55) < 8)
        let last = try await renderer.swatches(at: 1).map(decode)
        try #require(last.count == 4)
        let firstPatch = try pixel(samples[0], x: 130, y: 55)
        let lastPatch = try pixel(last[0], x: 130, y: 55)
        #expect(firstPatch.b > 180 && firstPatch.g < 60 && lastPatch.b > 180 && lastPatch.g > 180)
        let restored = try await renderer.jpeg(at: 0, format: .feed)
        #expect(restored == photo)
        await #expect(throws: (any Error).self) { try await renderer.swatches(at: .nan) }
        let cancelled = Task { try await renderer.swatches(at: 0) }
        cancelled.cancel()
        await #expect(throws: CancellationError.self) { try await cancelled.value }
    }

    private func warmth(_ image: CGImage) throws -> Int {
        let rgb = try pixel(image, x: image.width / 4, y: image.height / 2)
        return Int(rgb.r) - Int(rgb.b)
    }

    private func chroma(_ image: CGImage, x: Int, y: Int) throws -> Int {
        let rgb = try pixel(image, x: x, y: y)
        return Int(max(rgb.r, rgb.g, rgb.b) - min(rgb.r, rgb.g, rgb.b))
    }

    @Test func storyRespectsRotationAndExactFrameBoundaries() async throws {
        let url = try await movie()
        defer { try? FileManager.default.removeItem(at: url) }
        let renderer = FilmStillRenderer(url: url)
        let duration = try await renderer.duration()
        #expect(abs(duration - 1) < 0.001)

        // 서로 다른 단색으로 코딩한 네 프레임을 경계 전후와 양 끝에서 확인한다.
        for (time, expected) in [(-1.0, 0), (0.0, 0), (0.24, 0), (0.25, 1),
                                 (0.5, 2), (0.75, 3), (duration, 3), (duration + 1, 3)] {
            let frame = try decode(await renderer.jpeg(at: time, format: .story))
            #expect(frame.width == 1080 && frame.height == 1920)
            try checkFrame(frame, index: expected)
            let top = try pixel(frame, x: 540, y: 20)
            let corner = try pixel(frame, x: 1050, y: 1890)
            #expect(top.r > 180 && top.g < 60 && top.b < 60)
            #expect(corner.r > 180 && corner.g > 180 && corner.b > 180)
        }
    }

    @Test func feedKeepsSharpFilmEdgesAndBlursOnlyTheMargins() async throws {
        let url = try await movie()
        defer { try? FileManager.default.removeItem(at: url) }
        let renderer = FilmStillRenderer(url: url)
        let frame = try decode(await renderer.jpeg(at: 0, format: .feed))
        #expect(frame.width == 1080 && frame.height == 1350)

        // 중앙의 760px에는 상하 띠와 오른쪽 아래 날짜 자리에 있는 흰 표식이 모두 남는다.
        let top = try pixel(frame, x: 540, y: 12)
        let bottom = try pixel(frame, x: 540, y: 1335)
        let corner = try pixel(frame, x: 900, y: 1335)
        #expect(top.r > 180 && top.g < 60 && top.b < 60)
        #expect(bottom.r > 180 && bottom.g > 180 && bottom.b < 60)
        #expect(corner.r > 180 && corner.g > 180 && corner.b > 180)
        let upper = try pixel(frame, x: 540, y: 663)
        let lower = try pixel(frame, x: 540, y: 687)
        #expect(upper.b > 180 && upper.g < 60)
        #expect(lower.g > 180 && lower.b < 60)

        // 양쪽 끝에서는 파랑과 초록의 경계만 자연스럽게 섞이고 검은 테두리가 생기지 않는다.
        for x in [0, 1079] {
            let side = try pixel(frame, x: x, y: 675)
            #expect(side.b > 70 && side.g > 70 && side.r < 60)
        }
    }

    @Test(arguments: FilmStillFormat.allCases)
    func stripPlacesThreeMomentsInOrderWithEvenPaperMargins(_ format: FilmStillFormat) async throws {
        let url = try await movie()
        defer { try? FileManager.default.removeItem(at: url) }
        let renderer = FilmStillRenderer(url: url)
        var strip = FilmStripSelection(frames: [
            FilmStripFrame(seconds: 0), FilmStripFrame(seconds: 0.5), FilmStripFrame(seconds: 1),
        ], paper: .light)
        let image = try decode(await renderer.stripJPEG(strip, format: format))
        #expect(image.width == 1080 && image.height == format.height)
        let height = format == .story ? 604 : 414
        for (index, moment) in [0, 2, 3].enumerated() {
            let y = 40 + index * (height + 14)
            let row = try #require(image.cropping(to: CGRect(x: 40, y: y, width: 1000, height: height)))
            try checkFrame(row, index: moment)
            for x in [20, 1060] {
                let edge = try pixel(image, x: x, y: y + height / 4)
                #expect(min(edge.r, edge.g, edge.b) > 240)
            }
            for x in [44, 1035] {
                let inside = try pixel(image, x: x, y: y + height / 4)
                #expect(min(inside.r, inside.g, inside.b) < 100)
            }
        }
        let paperRows = [20, 40 + height + 7, 40 + height * 2 + 21, image.height - 20]
        for y in paperRows {
            let paper = try pixel(image, x: 540, y: y)
            #expect(min(paper.r, paper.g, paper.b) > 240)
        }

        // 세 시각을 그대로 두고 인화지와 상하 구도만 바꾼다.
        strip.paper = .ink
        strip.frames[0].position = 0
        strip.frames[2].position = 1
        let cropped = try decode(await renderer.stripJPEG(strip, format: format))
        for y in paperRows {
            let paper = try pixel(cropped, x: 540, y: y)
            #expect(abs(Int(paper.r) - 33) < 9 && abs(Int(paper.g) - 31) < 9 && abs(Int(paper.b) - 28) < 9)
        }
        let top = try pixel(cropped, x: 540, y: 80)
        let centerAbove = try pixel(cropped, x: 540, y: cropped.height / 2 - 70)
        let centerBelow = try pixel(cropped, x: 540, y: cropped.height / 2 + 70)
        let bottom = try pixel(cropped, x: 540, y: cropped.height - 80)
        let corner = try pixel(cropped, x: 1010, y: cropped.height - 80)
        #expect(top.r > 180 && top.g < 60 && top.b < 60)
        #expect(centerAbove.r > 180 && centerAbove.g < 60 && centerAbove.b > 180)
        #expect(centerBelow.g > 180 && centerBelow.b < 60)
        #expect(bottom.r > 180 && bottom.g > 180 && bottom.b < 60)
        #expect(min(corner.r, corner.g, corner.b) > 200)

        // 같은 시각을 두 번 고를 수 있다. 다른 칸의 구도는 따라오지 않는다.
        strip.frames[1].seconds = 0
        let replaced = try decode(await renderer.stripJPEG(strip, format: format))
        let middle = try pixel(replaced, x: 540, y: replaced.height / 2 - 70)
        #expect(middle.r < 60 && middle.g < 60 && middle.b > 180)
    }

    @Test func stripRejectsInvalidOrCancelledSelections() async throws {
        let url = try await movie()
        defer { try? FileManager.default.removeItem(at: url) }
        let renderer = FilmStillRenderer(url: url)
        let valid = FilmStripSelection(duration: 1)
        var missing = valid
        missing.frames.removeLast()
        var invalidTime = valid
        invalidTime.frames[1].seconds = .nan
        var invalidPosition = valid
        invalidPosition.frames[0].position = .infinity
        for strip in [missing, invalidTime, invalidPosition] {
            await #expect(throws: (any Error).self) { try await renderer.stripJPEG(strip, format: .story) }
        }
        let previous = Task { try await renderer.stripJPEG(valid, format: .story) }
        previous.cancel()
        await #expect(throws: CancellationError.self) { try await previous.value }
        let image = try decode(await renderer.stripJPEG(valid, format: .feed))
        #expect(image.width == 1080 && image.height == 1350)
    }

    @Test func thumbnailsAreSmallOrderedAndCancellableIndependentlyOfTheStill() async throws {
        let url = try await movie()
        defer { try? FileManager.default.removeItem(at: url) }
        let renderer = FilmStillRenderer(url: url)
        let empty = try await renderer.thumbnails(count: 0)
        #expect(empty.isEmpty)
        // 2칸의 중심은 각각 전체 구간의 25%, 75%이다.
        let pair = try await renderer.thumbnails(count: 2)
        try #require(pair.count == 2)
        try checkFrame(decode(pair[0]), index: 1)
        try checkFrame(decode(pair[1]), index: 3)
        let strip = try await renderer.thumbnails(count: 4)
        #expect(strip.count == 4)
        for (index, data) in strip.enumerated() {
            let frame = try decode(data)
            #expect(frame.width <= 144 && frame.height <= 256)
            try checkFrame(frame, index: index)
        }

        let previous = Task { try await renderer.thumbnails(count: 128) }
        previous.cancel()
        await #expect(throws: CancellationError.self) { try await previous.value }
        let selected = try decode(await renderer.jpeg(at: 0.51, format: .story))
        try checkFrame(selected, index: 2)
    }

    @Test(.serialized, arguments: [720, 1080, 2160])
    func appFeedRestoresTheWholeStoryAndGeneratesOnlyOneSetOfMargins(width: Int) async throws {
        let url = try await movie(feed: PaddedFeed(width: width))
        defer { try? FileManager.default.removeItem(at: url) }
        let renderer = FilmStillRenderer(url: url)
        let story = try decode(await renderer.jpeg(at: 0, format: .story))
        #expect(story.width == 1080 && story.height == 1920)
        // 좌우 원래 영상의 회색 여백과 상하의 추가 여백이 모두 없어야 한다.
        for x in [20, 540, 1060] {
            let top = try pixel(story, x: x, y: 30)
            let middle = try pixel(story, x: x, y: 960)
            #expect(top.r > 180 && top.g < 60 && top.b < 60)
            #expect(middle.r < 60 && middle.g < 60 && middle.b > 180)
        }
        let bottom = try pixel(story, x: 540, y: 1890)
        let date = try pixel(story, x: 1050, y: 1890)
        #expect(bottom.r > 180 && bottom.g > 180 && bottom.b < 60)
        #expect(min(date.r, date.g, date.b) > 200)

        let feed = try decode(await renderer.jpeg(at: 0, format: .feed))
        #expect(feed.width == 1080 && feed.height == 1350)
        for x in [5, 145, 175, 905, 935, 1074] {
            let side = try pixel(feed, x: x, y: 675)
            #expect(side.b > 180 && max(side.r, side.g) < 60)
        }
        let label = try pixel(feed, x: 900, y: 1320)
        #expect(min(label.r, label.g, label.b) > 200)
    }

    @Test func feedUnwrapsBeforeTimelineSwatchesSeriesAndStripComposition() async throws {
        let url = try await movie(feed: PaddedFeed(width: 1080))
        defer { try? FileManager.default.removeItem(at: url) }
        let renderer = FilmStillRenderer(url: url)
        let cancelled = Task { try await renderer.thumbnails(count: 128) }
        cancelled.cancel()
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        let thumbnails = try await renderer.thumbnails(count: 4)
        try #require(thumbnails.count == 4)
        for (index, data) in thumbnails.enumerated() {
            let image = try decode(data)
            #expect(image.width <= 144 && image.height <= 256)
            #expect(abs(Double(image.width) - Double(image.height) * 9 / 16) <= 2)
            try checkFrame(image, index: index)
            #expect(try chroma(image, x: 6, y: image.height / 2) > 150)
        }
        let swatches = try await renderer.swatches(at: 0)
        let original = try decode(#require(swatches.first))
        #expect(try chroma(original, x: 6, y: 55) > 150)

        let strip = FilmStripSelection(frames: [
            .init(seconds: 0, position: 0), .init(seconds: 0.05), .init(seconds: 1, position: 1),
        ], paper: .light)
        let stripImage = try decode(await renderer.stripJPEG(strip, format: .story))
        let top = try pixel(stripImage, x: 65, y: 65)
        let center = try pixel(stripImage, x: 1015, y: 960)
        let date = try pixel(stripImage, x: 1015, y: 1855)
        #expect(top.r > 180 && max(top.g, top.b) < 60)
        #expect(center.g > 180 && max(center.r, center.b) < 60)
        #expect(min(date.r, date.g, date.b) > 200)
        let photos = try await renderer.seriesJPEGs(strip, format: .story)
        try #require(photos.count == 3)
        for (data, expected) in zip(photos, [0, 1, 3]) {
            let frame = try decode(data)
            try checkFrame(frame, index: expected)
            #expect(try chroma(frame, x: 20, y: 960) > 150)
        }
        let cached = try await renderer.swatches(at: 0)
        let cachedOriginal = try decode(#require(cached.first))
        #expect(try chroma(cachedOriginal, x: 6, y: 55) > 150)
    }

    @Test func otherPortraitVideosKeepTheirActualEdges() async throws {
        for source in [PaddedFeed(width: 800), PaddedFeed(width: 720, fps: 24),
                       PaddedFeed(width: 720, rotated: true)] {
            let url = try await movie(feed: source)
            defer { try? FileManager.default.removeItem(at: url) }
            let renderer = FilmStillRenderer(url: url)
            let image = try decode(await renderer.jpeg(at: 0, format: .feed))
            #expect(try chroma(image, x: 45, y: 675) < 22)
            #expect(try chroma(image, x: 540, y: 675) > 150)
        }
    }

    @Test func damagedOrMissingMovieNeverProducesAPhoto() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        for damaged in [false, true] {
            if damaged { try Data("corrupt".utf8).write(to: url) }
            let renderer = FilmStillRenderer(url: url)
            await #expect(throws: (any Error).self) { try await renderer.duration() }
            await #expect(throws: (any Error).self) { try await renderer.jpeg(at: 0, format: .feed) }
            await #expect(throws: (any Error).self) { try await renderer.thumbnails(count: 3) }
            await #expect(throws: (any Error).self) {
                try await renderer.stripJPEG(FilmStripSelection(duration: 1), format: .story)
            }
            await #expect(throws: (any Error).self) {
                try await renderer.seriesJPEGs(FilmStripSelection(duration: 1), format: .story)
            }
        }
    }

    private func decode(_ data: Data) throws -> CGImage {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.jpeg.identifier)
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    private func checkFrame(_ image: CGImage, index: Int) throws {
        let color = try pixel(image, x: image.width / 2, y: image.height / 4)
        // H.264와 JPEG의 색 공간 변환 뒤에도 같은 프레임인지 채널 간 차이로 판정한다.
        let greenOverRed = Int(color.g) - Int(color.r)
        switch index {
        case 0: #expect(color.r < 60 && color.g < 60 && color.b > 180, "blue: \(color)")
        case 1: #expect(greenOverRed > 140 && color.g > 180 && color.b < 60, "green: \(color)")
        case 2: #expect(color.r > 180 && color.g < 60 && color.b > 180, "magenta: \(color)")
        case 3: #expect(greenOverRed > 140 && color.g > 180 && color.b > 180, "cyan: \(color)")
        default: Issue.record("Unexpected frame index")
        }
    }

    private func pixel(_ image: CGImage, x: Int, y: Int) throws -> (r: UInt8, g: UInt8, b: UInt8) {
        let sample = try #require(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        let context = try #require(CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let rgb = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        return (rgb[0], rgb[1], rgb[2])
    }

    private struct PaddedFeed {
        let width: Int
        var fps: Int32 = 30
        var rotated = false
    }

    /// 기본 영상은 회전 메타데이터 적용 후 180×320이 된다. 색감 검증용은 1080×1920 원본이다.
    private func movie(nativePatches: Bool = false, feed: PaddedFeed? = nil) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        defer { if writer.status != .completed { try? FileManager.default.removeItem(at: url) } }
        let width = feed?.width ?? (nativePatches ? 1080 : 320)
        let height = feed.map { $0.width * 5 / 4 } ?? (nativePatches ? 1920 : 180)
        let fps = feed?.fps ?? 4
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAllowFrameReorderingKey: false],
        ])
        if feed?.rotated == true {
            input.transform = CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: CGFloat(width), ty: CGFloat(height))
        } else if feed == nil && !nativePatches {
            input.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 180, ty: 0)
        }
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        try #require(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let pool = try #require(adaptor.pixelBufferPool)
        let colors: [UInt32] = [0xFF0000FF, 0xFF00FF00, 0xFFFF00FF, 0xFF00FFFF]
        for (index, color) in colors.enumerated() {
            while !input.isReadyForMoreMediaData {
                try #require(writer.status == .writing)
                try await Task.sleep(for: .milliseconds(1))
            }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            let frame = try #require(buffer)
            if feed != nil { try paintFeed(frame, color: color) }
            else { try paint(frame, color: color) }
            let time = CMTime(value: Int64(index), timescale: fps)
            try #require(adaptor.append(frame, withPresentationTime: time))
        }
        writer.endSession(atSourceTime: CMTime(value: Int64(colors.count), timescale: fps))
        input.markAsFinished()
        await writer.finishWriting()
        try #require(writer.status == .completed)
        return url
    }

    /// 피드 영상의 회색 여백 안쪽에 9:16 장면을 놓고, 상하와 날짜 위치에 표식을 넣는다.
    private func paintFeed(_ frame: CVPixelBuffer, color: UInt32) throws {
        CVPixelBufferLockBaseAddress(frame, [])
        defer { CVPixelBufferUnlockBaseAddress(frame, []) }
        let base = try #require(CVPixelBufferGetBaseAddress(frame))
        let width = CVPixelBufferGetWidth(frame)
        let height = CVPixelBufferGetHeight(frame)
        let left = (width - height * 9 / 16) / 2
        let dateWidth = width / 12
        for y in 0..<height {
            let row = base.advanced(by: y * CVPixelBufferGetBytesPerRow(frame)).assumingMemoryBound(to: UInt32.self)
            let gray = UInt32(72 + 112 * y / height)
            row.update(repeating: 0xff000000 | (gray * 0x010101), count: width)
            let ink: UInt32 = y < height / 10 ? 0xffff0000 : (y >= height * 9 / 10 ? 0xffffff00 : color)
            row.advanced(by: left).update(repeating: ink, count: width - 2 * left)
            if y >= height * 9 / 10 {
                row.advanced(by: width - left - dateWidth).update(repeating: 0xffffffff, count: dateWidth)
            }
        }
    }

    private func paint(_ frame: CVPixelBuffer, color: UInt32) throws {
        CVPixelBufferLockBaseAddress(frame, [])
        defer { CVPixelBufferUnlockBaseAddress(frame, []) }
        let base = try #require(CVPixelBufferGetBaseAddress(frame))
        if CVPixelBufferGetWidth(frame) == 1080 {
            // 2/3는 중간 회색, 나머지 1/3은 프레임마다 바뀌는 고채도 표본.
            for y in 0..<1920 {
                let row = base.advanced(by: y * CVPixelBufferGetBytesPerRow(frame)).assumingMemoryBound(to: UInt32.self)
                row.update(repeating: 0xFF808080, count: 720)
                row.advanced(by: 720).update(repeating: color, count: 360)
            }
            return
        }
        for y in 0..<180 {
            let row = base.advanced(by: y * CVPixelBufferGetBytesPerRow(frame)).assumingMemoryBound(to: UInt32.self)
            for x in 0..<320 {
                row[x] = switch x {
                case ..<32: 0xFFFF0000
                case ..<160: color
                case ..<288: 0xFF00FF00
                case 300... where y < 20: 0xFFFFFFFF
                default: 0xFFFFFF00
                }
            }
        }
    }
}

import ComposableArchitecture
import CoreGraphics
import CoreImage
import Foundation
import Models
import SwiftUI
import Testing
import UIKit
@testable import FilmStillFeature

/// 표지 종이색(2026-12-17 사용자 결정): 라이브 포토카드는 `없음` 없이 먹지로 시작하고,
/// `색 고르기`로 iOS 색 선택기에서 고른 색을 종이에 칠한다. 글자는 종이와 대비가 큰 색이다.
@MainActor
@Suite(.serialized)
struct CustomCoverTests {
    private static let navy = PrintPaperColor(red: 0.1, green: 0.15, blue: 0.35)
    private static let butter = PrintPaperColor(red: 0.98, green: 0.92, blue: 0.62)

    @Test func photocardStartsWithInkAndHasNoBlankCover() async throws {
        let store = editor(try photos(3))
        #expect(store.cover.paper == .ink && store.paperChoices == [.ink, .white, .palette, .custom])
        await store.send(.task).finish()
        #expect(store.jpeg == Data("strip/ink/".utf8))
        await store.send(.coverEditorChanged(true)).finish()
        let request = store.requestID
        store.send(.coverPaperSelected(.none))
        #expect(store.cover.paper == .ink && store.requestID == request)
        // 표지가 늘 있으므로 칸 사이 인화지 색은 바꿀 수 없다.
        store.send(.paperChanged(.ink))
        #expect(store.strip?.paper == .light && store.requestID == request)
    }

    @Test func filmKeepsTheEdgeToEdgeChoice() {
        let state = FilmStillFeature.State(url: URL(fileURLWithPath: "/tmp/sea.mov"))
        #expect(state.cover.paper == .none && state.paperChoices == [.none, .ink, .white, .palette, .custom])
    }

    @Test func pickedColorPaintsTheCoverAndTheLastColorWins() async throws {
        let store = editor(try photos(3))
        await store.send(.task).finish()
        await store.send(.coverEditorChanged(true)).finish()
        // `색 고르기`를 누르면 고른 적 있는 색(처음에는 강조색)을 바로 입힌다.
        await store.send(.coverPaperSelected(.custom)).finish()
        #expect(store.cover.paper == .custom && store.cover.color == .initial)
        #expect(store.jpeg == Data("strip/custom/\(PrintPaperColor.initial.hex)/".utf8))
        // 선택기에서 끄는 동안 연달아 온 색은 마지막 하나만 그린다.
        let renders = store.requestID
        store.send(.coverColorChanged(Self.butter))
        await store.send(.coverColorChanged(Self.navy)).finish()
        #expect(store.cover.color == Self.navy && store.requestID == renders + 2)
        #expect(store.jpeg == Data("strip/custom/\(Self.navy.hex)/".utf8))
        let request = store.requestID
        store.send(.coverColorChanged(Self.navy))
        #expect(store.requestID == request)
        // 다른 종이로 바꿔도 고른 색은 남아 다시 `색 고르기`를 누르면 이어서 쓴다.
        await store.send(.coverPaperSelected(.white)).finish()
        await store.send(.coverPaperSelected(.custom)).finish()
        #expect(store.cover.color == Self.navy && store.jpeg == Data("strip/custom/\(Self.navy.hex)/".utf8))
    }

    @Test func customColorRoundTripsThroughTheSavedStyle() throws {
        let suite = "CustomCoverTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let style = SavedPrintStyle(format: .feed, grade: .init(style: .tide, intensity: 40), coverPaper: .custom,
                                    coverColor: Self.navy, stripPaper: .light)
        #expect(style.coverColor?.hex == Self.navy.hex)
        #expect(SavedPrintStyleStore.write(style, to: defaults))
        #expect(SavedPrintStyleStore.read(from: defaults) == style)
        let record = try #require(defaults.data(forKey: SavedPrintStyleStore.storageKey))
        let fields = try #require(try JSONSerialization.jsonObject(with: record) as? [String: Any])
        #expect(fields["coverColor"] as? String == Self.navy.hex)
        // 다른 종이는 색을 저장하지 않는다.
        #expect(SavedPrintStyle(format: .story, grade: .init(), coverPaper: .ink, coverColor: Self.navy,
                                stripPaper: .light).coverColor == nil)
        // 색 없는 `custom` 기록은 읽지 않는다.
        let broken = #"{"version":1,"format":"feed","style":"tide","intensity":40,"coverPaper":"custom","stripPaper":"white"}"#
        defaults.set(Data(broken.utf8), forKey: SavedPrintStyleStore.storageKey)
        #expect(SavedPrintStyleStore.read(from: defaults) == nil)
    }

    @Test(arguments: [(FilmStripPaper.light, PrintPaper.white), (.ink, .ink)])
    func coverlessStyleBecomesThatPaperOnAPhotocard(strip: FilmStripPaper, expected: PrintPaper) async throws {
        let style = SavedPrintStyle(format: .story, grade: .init(), coverPaper: .none, stripPaper: strip)
        let store = editor(try photos(3), saved: style)
        await store.send(.task).finish()
        await store.send(.coverEditorChanged(true)).finish()
        if expected == .ink { await store.send(.coverPaperSelected(.white)).finish() }
        await store.send(.applyStyle).finish()
        #expect(store.cover.paper == expected)
        #expect(store.jpeg == Data("strip/\(expected.rawValue)/".utf8))
    }

    @Test func savedCustomStyleAppliesItsColor() async throws {
        let style = SavedPrintStyle(format: .story, grade: .init(), coverPaper: .custom, coverColor: Self.butter,
                                    stripPaper: .light)
        let store = editor(try photos(4), saved: style)
        await store.send(.task).finish()
        await store.send(.applyStyle).finish()
        #expect(store.cover.paper == .custom && store.cover.color.hex == Self.butter.hex)
        #expect(store.currentStyle == style && store.jpeg == Data("strip/custom/\(Self.butter.hex)/".utf8))
    }

    @Test func titleUsesTheInkThatStandsOutOnThePickedPaper() throws {
        #expect(PrintCover.ink(on: Self.navy.cgColor) == .light)
        #expect(PrintCover.ink(on: Self.butter.cgColor) == .ink)
        #expect(PrintCover.ink(on: UIColor(FilmStripPaper.ink.color).cgColor) == .light)
        #expect(PrintCover.ink(on: UIColor(FilmStripPaper.light.color).cgColor) == .ink)

        let context = CIContext()
        for color in [Self.navy, Self.butter] {
            let cover = PrintCover(paper: .custom, title: "WWWWWWWW", color: color)
            let image = try #require(try cover.background(format: .story))
            let band = try #require(context.createCGImage(image, from: CGRect(x: 0, y: 0, width: 1080, height: 182),
                                                          format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)))
            let pixels = try rgba(band)
            // 아래 띠의 오른쪽 끝은 종이색 그대로다.
            let paper = pixels[(90 * 1080 + 1070) * 4..<(90 * 1080 + 1071) * 4].map(Int.init)
            #expect(abs(paper[0] - Int(color.red * 255)) <= 2 && abs(paper[2] - Int(color.blue * 255)) <= 2,
                    "\(paper)")
            // 제목 줄에는 종이와 반대 밝기의 글자가 있다.
            let lightInk = PrintCover.ink(on: color.cgColor) == .light
            var hits = 0
            for y in 70..<110 {
                for x in 54..<540 {
                    let index = (y * 1080 + x) * 4
                    let value = Int(pixels[index])
                    if lightInk ? value > 200 : value < 60 { hits += 1 }
                }
            }
            #expect(hits > 500, "\(color.hex): \(hits)")
        }
    }

    @Test func colorsFromWideGamutAreClampedToSRGB() throws {
        let space = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let p3 = try #require(CGColor(colorSpace: space, components: [1, 0, 0, 1]))
        let color = PrintPaperColor(p3)
        #expect(color.red == 1 && color.green == 0 && color.blue == 0)
        #expect(PrintPaperColor(hexString: "1A2659") == PrintPaperColor(hexString: "1a2659"))
        #expect(PrintPaperColor(hexString: "12345") == nil && PrintPaperColor(hexString: "GG0000") == nil)
    }

    // MARK: - 도우미

    private func editor(_ photos: PrintPhotoSet, saved: SavedPrintStyle? = nil) -> StoreOf<FilmStillFeature> {
        Store(initialState: FilmStillFeature.State(photos: photos)) { FilmStillFeature() } withDependencies: {
            $0.photoPrintSource = { _ in Self.source() }
            $0.continuousClock = ContinuousClock()
            $0.savedPrintStyle = SavedPrintStyleClient(read: { saved }, write: { _ in true })
        }
    }

    private func photos(_ count: Int) throws -> PrintPhotoSet {
        let context = try #require(CGContext(data: nil, width: 12, height: 8, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try #require(context.makeImage())
        return try PrintPhotoSet(images: Array(repeating: image, count: count),
                                 thumbnails: (0..<count).map { Data([UInt8($0)]) })
    }

    private func rgba(_ image: CGImage) throws -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: &pixels, width: image.width, height: image.height,
                                             bitsPerComponent: 8, bytesPerRow: image.width * 4, space: space,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return pixels
    }

    /// 결과에 렌더러가 받은 표지를 남긴다. 직접 고른 색이면 그 색도 남긴다.
    private nonisolated static func source() -> FilmStillSource {
        FilmStillSource(
            url: nil, photoID: UUID(), duration: { 6 },
            jpeg: { _, _, _, _ in Data() },
            stripJPEG: { _, _, _, cover in
                let color = cover.paper == .custom ? "\(cover.color.hex)/" : ""
                return Data("strip/\(cover.paper.rawValue)/\(color)".utf8)
            },
            seriesJPEGs: { _, _, _, _ in [] },
            swatches: { _ in FilmPrint.allCases.map { _ in Data([1]) } },
            thumbnails: { count in Array(repeating: Data([2]), count: count) }
        )
    }
}

import ComposableArchitecture
import CoreGraphics
import Foundation
import Models
import SwiftUI
import Testing
@testable import FilmStillFeature

@MainActor
@Suite(.serialized)
struct MotionPrintFeatureTests {
    private let url = URL(fileURLWithPath: "/tmp/motion-film.mp4")

    nonisolated private static func output(pages: Int, period: Int = 90, windows: [ClosedRange<Double>?]? = nil) -> MotionPrintOutput {
        let names = pages == 1 ? ["ChalNa"] : (1...pages).map { "ChalNa-0\($0)" }
        return MotionPrintOutput(
            pages: names.map { .init(url: URL(fileURLWithPath: "/tmp/\($0).mp4"), poster: Data([9]), period: period, frames: period * 2) },
            windows: windows ?? Array(repeating: 1.0...4.0, count: pages))
    }

    private func filmState(
        motion: @escaping @Sendable (MotionRequest, @escaping @Sendable (Double) -> Void) async throws -> MotionPrintOutput
    ) -> FilmStillFeature.State {
        var state = FilmStillFeature.State(url: url)
        state.duration = 9
        state.seconds = 2
        state.renderedJPEGs = [Data([1])]
        var source = FilmStillSource(url: url, duration: { 9 }, jpeg: { _, _, _, _ in Data([2]) },
                                     stripJPEG: { _, _, _, _ in Data([3]) },
                                     seriesJPEGs: { _, _, _, _ in [Data([4]), Data([5]), Data([6])] },
                                     swatches: { _ in [] }, thumbnails: { _ in [] })
        source.motion = motion
        state.source = source
        return state
    }

    private func photos(live: [Bool]) throws -> PrintPhotoSet {
        let images = try live.indices.map { index in
            let bitmap = try #require(CGContext(data: nil, width: 16 + index, height: 17, bitsPerComponent: 8, bytesPerRow: 0,
                                                space: CGColorSpaceCreateDeviceRGB(),
                                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            return try #require(bitmap.makeImage())
        }
        return try PrintPhotoSet(images: images, thumbnails: live.indices.map { Data([UInt8($0 + 1)]) },
                                 livePhotos: live.enumerated().map { index, isLive in
                                     guard isLive else { return nil }
                                     let provider = NSItemProvider()
                                     provider.suggestedName = "live-\(index)"
                                     return PickedPrintPhoto(provider)
                                 })
    }

    private func photoSource(
        _ photos: PrintPhotoSet,
        motion: @escaping @Sendable (MotionRequest, @escaping @Sendable (Double) -> Void) async throws -> MotionPrintOutput
    ) -> FilmStillSource {
        let pages = photos.thumbnails
        var source = FilmStillSource(url: nil, photoID: photos.id, duration: { throw CocoaError(.featureUnsupported) },
                                     jpeg: { key, _, _, _ in pages[Int(key)] },
                                     stripJPEG: { _, _, _, _ in Data([42]) },
                                     seriesJPEGs: { _, _, _, _ in pages }, swatches: { _ in [] }, thumbnails: { _ in [] })
        source.motion = motion
        source.motionFolder = URL(fileURLWithPath: "/tmp/motion-live")
        return source
    }

    @Test func filmTurnsOnAfterTheStillAndSavesTheVideo() async {
        let requests = LockIsolated<[MotionRequest]>([])
        let saved = LockIsolated<[URL]>([])
        let state = filmState { request, progress in
            requests.withValue { $0.append(request) }
            progress(0.5)
            return Self.output(pages: 1)
        }
        let store = TestStore(initialState: state) { FilmStillFeature() } withDependencies: {
            $0.videoWriter = { url in
                saved.withValue { $0.append(url) }
                return .ok(localIdentifier: "video")
            }
            $0.stillWriter = { _ in
                Issue.record("A moving print must not save a JPEG")
                return .denied
            }
        }
        store.exhaustivity = .off
        #expect(store.state.canMove && !store.state.motion.isOn && !store.state.isMotionOutput)

        await store.send(.motionToggled)
        #expect(store.state.isMotionOutput && store.state.motion.isRendering)
        await store.receive(\.motionRendered)
        #expect(store.state.motion.output == Self.output(pages: 1))
        #expect(store.state.motionWindow == 1.0...4.0)
        #expect(requests.value == [MotionRequest(layout: .single(key: 2), format: .story,
                                                 grade: .init(), cover: store.state.cover)])

        await store.send(.saveTapped)
        await store.receive(\.saveFinished)
        #expect(store.state.saveStatus == .saved)
        // 필름은 저장해도 편집기에 남는다. 완성 알림은 라이브 포토카드에만 뜬다.
        #expect(!store.state.isPhotocardDone)
        #expect(saved.value == [URL(fileURLWithPath: "/tmp/ChalNa.mp4")])
        await store.finish()
    }

    @Test func editsDropTheOldVideoAndRenderAgainAfterTheStill() async {
        let (gate, open) = AsyncStream<Void>.makeStream()
        defer { open.finish() }
        let formats = LockIsolated<[FilmStillFormat]>([])
        let state = filmState { request, _ in
            formats.withValue { $0.append(request.format) }
            if request.format == .story {
                // 첫 요청은 새 편집이 들어올 때까지 끝나지 않는다.
                var iterator = gate.makeAsyncIterator()
                _ = await iterator.next()
                try Task.checkCancellation()
            }
            return Self.output(pages: 1, period: 60)
        }
        let store = TestStore(initialState: state) { FilmStillFeature() }
        store.exhaustivity = .off
        await store.send(.motionToggled)
        #expect(store.state.motion.isRendering)

        await store.send(.formatSelected(.feed))
        #expect(!store.state.motion.isRendering && store.state.motion.output == nil)
        // 정지 미리보기가 없는 동안 공유·저장은 잠기고 문구는 영상 기준이다.
        #expect(store.state.isMotionOutput && store.state.jpeg == nil)
        await store.receive(\.frameRendered)
        await store.receive(\.motionRendered)
        open.finish()
        #expect(store.state.motion.output?.pages.first?.period == 60)
        #expect(formats.value.last == .feed)
        await store.finish()
    }

    @Test func turningOffReturnsToTheJPEGPrint() async {
        let jpegs = LockIsolated(0)
        let state = filmState { _, _ in Self.output(pages: 1) }
        let store = TestStore(initialState: state) { FilmStillFeature() } withDependencies: {
            $0.stillWriter = { _ in
                jpegs.withValue { $0 += 1 }
                return .ok(localIdentifier: "photo")
            }
            $0.videoWriter = { _ in
                Issue.record("Turning motion off must save the still print")
                return .denied
            }
        }
        store.exhaustivity = .off
        await store.send(.motionToggled)
        await store.receive(\.motionRendered)
        await store.send(.motionToggled)
        #expect(!store.state.isMotionOutput && store.state.motion.output == nil)
        #expect(store.state.jpeg == Data([1]))
        await store.send(.saveTapped)
        await store.receive(\.saveFinished)
        #expect(jpegs.value == 1)
        await store.finish()
    }

    @Test func failedVideoKeepsTheChipOnAndRetries() async {
        let attempts = LockIsolated(0)
        let state = filmState { _, _ in
            let attempt = attempts.withValue { count in
                count += 1
                return count
            }
            if attempt == 1 { throw CocoaError(.fileWriteUnknown) }
            return Self.output(pages: 1)
        }
        let store = TestStore(initialState: state) { FilmStillFeature() }
        store.exhaustivity = .off
        await store.send(.motionToggled)
        await store.receive(\.motionRendered)
        #expect(store.state.motion.failed && store.state.motion.isOn && store.state.jpeg != nil)
        await store.send(.saveTapped)
        #expect(store.state.saveStatus == .idle)
        await store.send(.retryTapped)
        await store.receive(\.motionRendered)
        #expect(!store.state.motion.failed && store.state.motion.output != nil)
        await store.finish()
    }

    @Test func seriesSavesEveryPageAsVideosInOrder() async {
        let saved = LockIsolated<[URL]>([])
        var state = filmState { request, _ in
            guard case .series = request.layout else { throw CocoaError(.featureUnsupported) }
            return Self.output(pages: 3)
        }
        state.mode = .series
        state.strip = FilmStripSelection(duration: 9)
        state.renderedJPEGs = [Data([4]), Data([5]), Data([6])]
        let store = TestStore(initialState: state) { FilmStillFeature() } withDependencies: {
            $0.videosWriter = { urls in
                saved.withValue { $0 = urls }
                return .saved
            }
        }
        store.exhaustivity = .off
        await store.send(.motionToggled)
        await store.receive(\.motionRendered)
        await store.send(.selectFrame(1))
        #expect(store.state.motionPage?.url.lastPathComponent == "ChalNa-02.mp4")
        await store.send(.saveTapped)
        await store.receive(\.seriesSaveFinished)
        #expect(store.state.saveStatus == .saved)
        #expect(saved.value.map(\.lastPathComponent) == ["ChalNa-01.mp4", "ChalNa-02.mp4", "ChalNa-03.mp4"])
        await store.finish()
    }

    /// 라이브 포토카드는 칩 없이 늘 움직인다. 편집기를 열면 Live Photo 영상만 한 번 받고, 미리보기는 그 영상을
    /// 칸마다 반복 재생한다. 완성 영상은 미리 만들지 않고 저장을 누른 순간 만든다(2026-12-17 사용자 결정).
    @Test func livePhotosLoopInTheCellsAndTheVideoIsMadeOnlyWhenSaving() async throws {
        let input = try photos(live: [true, false, true])
        let loads = LockIsolated<[String]>([])
        let requests = LockIsolated<[MotionRequest]>([])
        var source = photoSource(input) { request, _ in
            requests.withValue { $0.append(request) }
            return Self.output(pages: 1)
        }
        // 1.5초와 3초 Live Photo — 저장될 영상은 최소공배수 3초를 5초 이상(6초)으로 이은 길이다.
        source.clipFrames = { $0.lastPathComponent == "live-0.mov" ? 45 : 90 }
        let saved = LockIsolated<[URL]>([])
        let store = TestStore(initialState: FilmStillFeature.State(photos: input)) { FilmStillFeature() } withDependencies: {
            $0.continuousClock = ImmediateClock()
            $0.photoPrintSource = { _ in source }
            $0.videoWriter = { url in
                saved.withValue { $0.append(url) }
                return .ok(localIdentifier: "card")
            }
            $0.printMotionLoader = { item, folder in
                #expect(folder.lastPathComponent == "motion-live")
                let id = item.provider.suggestedName ?? ""
                loads.withValue { $0.append(id) }
                return URL(fileURLWithPath: "/tmp/\(id).mov")
            }
        }
        store.exhaustivity = .off
        #expect(store.state.motion.isOn)
        await store.send(.task)
        await store.finish()
        await store.skipReceivedActions()
        #expect(store.state.isStrip && store.state.isMotionOutput && store.state.jpeg != nil)
        #expect(requests.value.isEmpty && store.state.motion.output == nil && store.state.motionPage == nil)
        #expect(!store.state.motion.isRendering)
        #expect(loads.value == ["live-0", "live-2"])
        #expect(store.state.stillPhotoNumbers == [2])
        #expect(store.state.plannedMotionSeconds == 6)

        // 끌 방법이 없다 — 필름의 칩 동작은 받지 않는다.
        await store.send(.motionToggled)
        #expect(store.state.motion.isOn && store.state.isMotionOutput)

        // 순서를 바꿔도 받은 영상을 다시 받지 않고, 멈춘 사진 안내가 사진을 따라간다. 영상은 여전히 만들지 않는다.
        await store.send(.photoMoved(from: 1, to: 0))
        await store.receive(\.frameRendered)
        #expect(store.state.canMove && store.state.isMotionOutput && store.state.stillPhotoNumbers == [1])
        #expect(requests.value.isEmpty && loads.value.count == 2 && store.state.plannedMotionSeconds == 6)

        // 저장을 누르면 그때 영상을 만들고, 다 만들면 이어서 저장한다. 저장하면 완성 알림을 띄운다.
        #expect(!store.state.isPhotocardDone)
        await store.send(.saveTapped)
        #expect(store.state.isExporting && store.state.motion.pending == .save && !store.state.canEdit)
        await store.receive(\.motionRendered)
        #expect(requests.value.count == 1)
        #expect(requests.value.last?.clips == [nil, URL(fileURLWithPath: "/tmp/live-0.mov"),
                                               URL(fileURLWithPath: "/tmp/live-2.mov")])
        await store.receive(\.saveFinished)
        #expect(!store.state.isExporting && store.state.saveStatus == .saved && store.state.isPhotocardDone)
        #expect(saved.value == [URL(fileURLWithPath: "/tmp/ChalNa.mp4")])
        await store.finish()
    }

    /// 사진 확인 화면에서 영상을 모두 받아 왔으면 다시 받지 않는다. 공유를 누르면 영상을 만든 뒤 공유 화면을 띄우고,
    /// 보내면 저장과 같이 완성 알림을 띄운다. 공유 화면을 닫기만 하면 편집기에 남고, 만든 영상을 다시 쓴다.
    @Test func sharingMakesTheVideoOnceAndSendingShowsTheDoneAlert() async throws {
        let input = try photos(live: [true, false, true])
        let requests = LockIsolated<[MotionRequest]>([])
        let source = photoSource(input) { request, _ in
            requests.withValue { $0.append(request) }
            return Self.output(pages: 1)
        }
        let ids = input.photoIDs
        let clips: [UUID: URL?] = [ids[0]: URL(fileURLWithPath: "/tmp/a.mov"), ids[1]: URL?.none,
                                   ids[2]: URL(fileURLWithPath: "/tmp/c.mov")]
        let store = TestStore(initialState: FilmStillFeature.State(photos: input, clips: clips)) {
            FilmStillFeature()
        } withDependencies: {
            $0.continuousClock = ImmediateClock()
            $0.photoPrintSource = { _ in source }
            $0.printMotionLoader = { _, _ in
                Issue.record("사진 확인 화면에서 받은 영상은 다시 받지 않는다")
                return nil
            }
        }
        store.exhaustivity = .off
        await store.send(.task)
        await store.receive(\.frameRendered)
        #expect(!store.state.motion.isRendering && requests.value.isEmpty)
        #expect(store.state.isMotionOutput && store.state.stillPhotoNumbers == [2])

        await store.send(.shareTapped)
        #expect(store.state.motion.pending == .share)
        await store.receive(\.motionRendered)
        #expect(requests.value.last?.clips == [URL(fileURLWithPath: "/tmp/a.mov"), nil, URL(fileURLWithPath: "/tmp/c.mov")])
        #expect(store.state.sharing?.videos == [URL(fileURLWithPath: "/tmp/ChalNa.mp4")])
        #expect(store.state.sharing?.photo == nil && !store.state.isExporting && !store.state.canEdit)

        // 보내지 않고 닫으면 편집기에 남는다.
        await store.send(.shareFinished(completed: false))
        #expect(store.state.sharing == nil && !store.state.isPhotocardDone && store.state.canEdit)

        // 편집하지 않았으면 만든 영상을 그대로 다시 공유한다.
        await store.send(.shareTapped)
        #expect(store.state.sharing?.videos == [URL(fileURLWithPath: "/tmp/ChalNa.mp4")] && requests.value.count == 1)
        await store.send(.shareFinished(completed: true))
        #expect(store.state.sharing == nil && store.state.shared && store.state.isPhotocardDone)
        #expect(store.state.saveStatus == .idle)
        await store.finish()
    }

    /// 영상을 만들지 못하면 저장하지 않고 알린다. 저장을 다시 누르면 다시 만든다.
    @Test func failedCardVideoIsMadeAgainWhenSavingAgain() async throws {
        let input = try photos(live: [true, true, true])
        let attempts = LockIsolated(0)
        let source = photoSource(input) { _, _ in
            attempts.withValue { $0 += 1 }
            if attempts.value == 1 { throw CocoaError(.fileWriteUnknown) }
            return Self.output(pages: 1)
        }
        let clips = Dictionary(uniqueKeysWithValues: input.photoIDs.map { ($0, URL?.some(URL(fileURLWithPath: "/tmp/\($0).mov"))) })
        let store = TestStore(initialState: FilmStillFeature.State(photos: input, clips: clips)) {
            FilmStillFeature()
        } withDependencies: {
            $0.continuousClock = ImmediateClock()
            $0.photoPrintSource = { _ in source }
            $0.videoWriter = { _ in .ok(localIdentifier: "card") }
        }
        store.exhaustivity = .off
        await store.send(.task)
        await store.receive(\.frameRendered)
        await store.send(.saveTapped)
        await store.receive(\.motionRendered)
        #expect(store.state.motion.failed && !store.state.isExporting && store.state.saveStatus == .idle)
        #expect(!store.state.isPhotocardDone && store.state.canEdit)

        // `다시 시도` 대신 저장을 다시 누른다.
        await store.send(.retryTapped)
        #expect(attempts.value == 1)
        await store.send(.saveTapped)
        #expect(!store.state.motion.failed && store.state.motion.pending == .save)
        await store.receive(\.motionRendered)
        await store.receive(\.saveFinished)
        #expect(attempts.value == 2 && store.state.isPhotocardDone)
        await store.finish()
    }

    @Test func whenNoLivePhotoLoadsThePrintStaysStillAndCanRetry() async throws {
        let input = try photos(live: [true, false, false])
        let attempts = LockIsolated(0)
        let source = photoSource(input) { _, _ in
            Issue.record("편집하는 동안에는 영상을 만들지 않는다")
            return Self.output(pages: 1)
        }
        let store = TestStore(initialState: FilmStillFeature.State(photos: input)) { FilmStillFeature() } withDependencies: {
            $0.continuousClock = ImmediateClock()
            $0.photoPrintSource = { _ in source }
            $0.printMotionLoader = { _, _ in
                attempts.withValue { $0 += 1 }
                return attempts.value == 1 ? nil : URL(fileURLWithPath: "/tmp/live-0.mov")
            }
        }
        store.exhaustivity = .off
        await store.send(.task)
        await store.finish()
        await store.skipReceivedActions()
        // 정지 인화로 저장할 수 있고, 실패를 알린다.
        #expect(store.state.motion.isOn && store.state.motion.loadFailed && !store.state.isMotionOutput)
        #expect(store.state.canMove && store.state.jpeg != nil && store.state.stillPhotoNumbers.isEmpty)

        await store.send(.retryTapped)
        #expect(!store.state.motion.loadFailed && store.state.motion.isLoading)
        await store.receive(\.motionLoaded)
        #expect(store.state.isMotionOutput && store.state.stillPhotoNumbers == [2, 3])
        #expect(attempts.value == 2)
        await store.finish()
    }

    /// Live Photo가 없으면 움직일 칸이 없어 영상을 받거나 만들지 않고 사진 인화로만 만든다.
    /// 공유는 미리 본 JPEG를 보내고, 보내면 완성 알림을 띄운다.
    @Test func plainPhotosAloneCannotMove() async throws {
        let input = try photos(live: [false, false, false])
        let source = photoSource(input) { _, _ in
            Issue.record("움직일 칸이 없으면 영상을 만들지 않는다")
            return Self.output(pages: 1)
        }
        let store = TestStore(initialState: FilmStillFeature.State(photos: input)) { FilmStillFeature() } withDependencies: {
            $0.continuousClock = ImmediateClock()
            $0.photoPrintSource = { _ in source }
            $0.printMotionLoader = { _, _ in
                Issue.record("일반 사진은 불러올 움직임이 없다")
                return nil
            }
        }
        store.exhaustivity = .off
        await store.send(.task)
        await store.receive(\.frameRendered)
        #expect(store.state.isStrip && !store.state.canMove && !store.state.isMotionOutput)
        #expect(!store.state.motion.isLoading && !store.state.motion.loadFailed && store.state.stillPhotoNumbers.isEmpty)
        #expect(store.state.plannedMotionSeconds == nil)

        await store.send(.motionToggled)
        #expect(!store.state.isMotionOutput && store.state.stillPhotoNumbers.isEmpty)

        await store.send(.shareTapped)
        #expect(store.state.sharing?.photo == Data([42]) && store.state.sharing?.videos == [])
        await store.send(.shareFinished(completed: true))
        #expect(store.state.isPhotocardDone)
        await store.finish()
    }

    /// 사진 확인 화면에서 Live Photo 영상을 받지 못하고 일반 사진의 빈 항목만 넘어온 뒤, 편집기에서 다시 읽어도
    /// 못 받으면 움직일 칸이 없다. 정지 인화로 두고 실패를 알려 다시 시도할 수 있게 한다.
    @Test func pickedClipsWithoutAnyLiveVideoStayStillAndCanRetry() async throws {
        let input = try photos(live: [true, false, false])
        let attempts = LockIsolated(0)
        let requests = LockIsolated<[MotionRequest]>([])
        let source = photoSource(input) { request, _ in
            requests.withValue { $0.append(request) }
            return Self.output(pages: 1)
        }
        let clips: [UUID: URL?] = [input.photoIDs[1]: URL?.none, input.photoIDs[2]: URL?.none]
        let store = TestStore(initialState: FilmStillFeature.State(photos: input, clips: clips)) {
            FilmStillFeature()
        } withDependencies: {
            $0.continuousClock = ImmediateClock()
            $0.photoPrintSource = { _ in source }
            $0.printMotionLoader = { _, _ in
                attempts.withValue { $0 += 1 }
                return attempts.value == 1 ? nil : URL(fileURLWithPath: "/tmp/live-0.mov")
            }
        }
        store.exhaustivity = .off
        await store.send(.task)
        await store.finish()
        await store.skipReceivedActions()
        #expect(store.state.motion.loadFailed && !store.state.isMotionOutput)
        #expect(store.state.canMove && requests.value.isEmpty && attempts.value == 1)

        await store.send(.retryTapped)
        await store.receive(\.motionLoaded)
        #expect(store.state.isMotionOutput && store.state.stillPhotoNumbers == [2, 3] && requests.value.isEmpty)

        await store.send(.saveTapped)
        await store.receive(\.motionRendered)
        #expect(requests.value.last?.clips == [URL(fileURLWithPath: "/tmp/live-0.mov"), nil, nil])
        await store.finish()
    }

    @Test func loopSecondsUseWholeOrOneDecimal() {
        #expect(FilmStillView.loopSeconds(3) == "3")
        #expect(FilmStillView.loopSeconds(78.0 / 30) == "2.6")
        #expect(FilmStillView.loopSeconds(1) == "1")
    }
}

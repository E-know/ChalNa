import ComposableArchitecture
import CoreGraphics
import Foundation
import Models
import Testing
@testable import FilmStillFeature

/// 라이브 포토카드 편집: 순서 바꾸기·교체·빼기·추가, 칸 구도, 배치, 사진별 색감.
/// 사진별 상태가 순서가 아니라 사진 ID를 따라가는지가 핵심이다.
@MainActor
@Suite(.serialized)
struct LivePhotocardFeatureTests {
    private static func image(_ width: Int, _ height: Int) throws -> CGImage {
        let bitmap = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try #require(bitmap.makeImage())
    }

    /// 가로 40×30, 세로 30×40. 썸네일 바이트가 사진 이름이다.
    private static func photo(_ name: UInt8, portrait: Bool = false, live: Bool = false) throws -> PrintPhotoSet.Photo {
        let provider = NSItemProvider()
        provider.suggestedName = "photo-\(name)"
        let item = PickedPrintPhoto(provider)
        return PrintPhotoSet.Photo(image: try image(portrait ? 30 : 40, portrait ? 40 : 30), thumbnail: Data([name]),
                                   livePhoto: live ? item : nil, item: item)
    }

    /// 렌더러 대역. 마지막으로 받은 묶음과 합본을 기록하고, 사진 순서대로 썸네일을 돌려준다.
    private final class Recorder: Sendable {
        let photos: LockIsolated<PrintPhotoSet>
        let strips = LockIsolated<[FilmStripSelection]>([])
        let grades = LockIsolated<[FilmGrade]>([])

        init(_ photos: PrintPhotoSet) { self.photos = LockIsolated(photos) }

        var source: FilmStillSource {
            FilmStillSource(
                url: nil, photoID: photos.value.id,
                duration: { throw CocoaError(.featureUnsupported) },
                jpeg: { [photos, grades] key, _, grade, _, _ in
                    grades.withValue { $0.append(grade) }
                    let set = photos.value
                    return set.thumbnails[Int(key)] + Data(grade.style.rawValue.utf8)
                },
                stripJPEG: { [photos, strips] strip, _, _, _ in
                    strips.withValue { $0.append(strip) }
                    return Data(photos.value.thumbnails.flatMap { $0 })
                },
                seriesJPEGs: { [photos] strip, _, grade, _, _ in
                    zip(photos.value.thumbnails, strip.frames).map { thumbnail, frame in
                        thumbnail + Data((frame.grade ?? grade).style.rawValue.utf8)
                    }
                },
                swatches: { [photos] key in
                    let set = photos.value
                    return FilmPrint.allCases.map { _ in set.thumbnails[Int(key)] }
                },
                thumbnails: { _ in [] },
                update: { [photos] next in
                    photos.withValue { current in
                        if next.id == current.id, next.revision > current.revision { current = next }
                    }
                }
            )
        }
    }

    private func editor(
        _ photos: PrintPhotoSet, recorder: Recorder,
        loader: @escaping @Sendable (PickedPrintPhoto, Bool) async throws -> PrintPhotoSet.Photo = { _, _ in
            throw CocoaError(.featureUnsupported)
        },
        style: SavedPrintStyle? = nil
    ) -> StoreOf<FilmStillFeature> {
        let source = recorder.source
        return Store(initialState: FilmStillFeature.State(photos: photos)) { FilmStillFeature() } withDependencies: {
            $0.continuousClock = ContinuousClock()
            $0.savedPrintStyle.read = { style }
            $0.photoPrintSource = { _ in source }
            $0.printPhotoLoader = loader
        }
    }

    @Test func reorderingCarriesCropAndColorWithThePhoto() async throws {
        let input = try PrintPhotoSet(photos: [Self.photo(1), Self.photo(2), Self.photo(3)])
        let recorder = Recorder(input)
        let store = editor(input, recorder: recorder)
        await store.send(.task).finish()
        #expect(store.isStrip && store.layout.shape == .threeRows && !store.layout.isManual)
        let ids = input.photoIDs
        let (first, second, third) = (ids[0], ids[1], ids[2])

        // 두 번째 사진에 칸 구도와 색감을 준다.
        store.send(.selectFrame(1))
        let crop = PrintCellFraming(zoom: 2, x: 0.1, y: 0.9)
        await store.send(.cellFramingChanged(crop)).finish()
        await store.send(.gradingChanged(true)).finish()
        await store.send(.gradeScopeSelected(1)).finish()
        await store.send(.printSelected(.tide)).finish()
        #expect(store.grade.style == .original && store.activeGrade.style == .tide)
        #expect(store.overriddenPhotoNumbers == [2])

        // 맨 앞으로 옮기면 구도·색감·선택이 함께 간다.
        await store.send(.gradingChanged(false)).finish()
        await store.send(.photoMoved(from: 1, to: 0)).finish()
        #expect(store.photoIDs == [second, first, third] && store.selectedIndex == 0)
        #expect(store.thumbnails == [Data([2]), Data([1]), Data([3])])
        #expect(store.overriddenPhotoNumbers == [1] && store.selectedCellFraming == crop)
        let strip = try #require(store.renderStrip)
        #expect(strip.frames.map(\.cell) == [crop, PrintCellFraming(), PrintCellFraming()])
        #expect(strip.frames.map { $0.grade?.style } == [.tide, nil, nil])
        #expect(recorder.photos.value.photoIDs == [second, first, third])
        #expect(recorder.strips.value.last == strip && store.jpeg == Data([2, 1, 3]))

        // 같은 자리나 범위 밖으로 옮기기는 무시한다.
        let revision = store.photos?.revision
        store.send(.photoMoved(from: 2, to: 2))
        store.send(.photoMoved(from: 0, to: 3))
        #expect(store.photos?.revision == revision)

        // 접근성 동작(한 칸씩)도 같은 액션이다.
        await store.send(.photoMoved(from: 2, to: 1)).finish()
        #expect(store.photoIDs == [second, third, first] && store.selectedIndex == 0)
    }

    @Test func replacingResetsTheCropButKeepsTheColor() async throws {
        let input = try PrintPhotoSet(photos: [Self.photo(1), Self.photo(2)])
        let recorder = Recorder(input)
        let replacement = try Self.photo(9, portrait: true)
        let requested = LockIsolated<[Bool]>([])
        let store = editor(input, recorder: recorder, loader: { item, single in
            requested.withValue { $0.append(single) }
            if item.provider.suggestedName == "fails" { throw CocoaError(.fileReadCorruptFile) }
            return replacement
        })
        await store.send(.task).finish()
        let (first, second) = (input.photoIDs[0], input.photoIDs[1])
        store.send(.selectFrame(1))
        await store.send(.cellFramingChanged(PrintCellFraming(zoom: 1.5))).finish()
        await store.send(.gradingChanged(true)).finish()
        await store.send(.gradeScopeSelected(1)).finish()
        await store.send(.printSelected(.silver)).finish()
        await store.send(.gradingChanged(false)).finish()

        // 취소하면 아무것도 바뀌지 않는다.
        store.send(.replaceTapped)
        #expect(store.picker == .replace(second) && store.picker?.limit == 1)
        store.send(.pickerDismissed)
        #expect(store.picker == nil && store.photoIDs == [first, second])

        // 읽지 못하면 그대로 두고 알린다.
        store.send(.replaceTapped)
        let failing = NSItemProvider()
        failing.suggestedName = "fails"
        await store.send(.photosPicked([PickedPrintPhoto(failing)])).finish()
        #expect(store.photoEditFailed && store.photoEdit == nil && store.photoIDs == [first, second])

        store.send(.replaceTapped)
        #expect(!store.photoEditFailed)
        let loading = store.send(.photosPicked([PickedPrintPhoto(NSItemProvider())]))
        #expect(store.photoEdit?.kind == .replace(second) && store.picker == nil)
        store.send(.saveTapped)
        store.send(.removeTapped)
        store.send(.addTapped)
        #expect(store.saveStatus == .idle && store.photoCount == 2 && store.picker == nil)
        await loading.finish()

        #expect(store.photoIDs == [first, replacement.id] && store.selectedIndex == 1)
        #expect(store.selectedCellFraming == PrintCellFraming() && store.gradeOverrides[replacement.id]?.style == .silver)
        #expect(store.gradeOverrides[second] == nil && store.cellFramings.isEmpty)
        #expect(store.thumbnails == [Data([1]), Data([9])] && requested.value == [false, false])
        #expect(store.jpeg == Data([1, 9]) && !store.photoEditFailed)
    }

    @Test func removingAndAddingFollowTheRecommendedLayoutAndModes() async throws {
        let input = try PrintPhotoSet(photos: [Self.photo(1, portrait: true), Self.photo(2, portrait: true),
                                               Self.photo(3, portrait: true)])
        let recorder = Recorder(input)
        let added = try Self.photo(7)
        let calls = LockIsolated<[Bool]>([])
        let store = editor(input, recorder: recorder, loader: { _, single in
            calls.withValue { $0.append(single) }
            var photo = added
            photo.id = UUID()
            return photo
        })
        await store.send(.task).finish()
        // 세로 세 장은 스토리에서 위 하나 아래 둘이 추천이다.
        #expect(store.layout.shape == .oneOverTwo && store.layoutCandidates.first?.shape == .oneOverTwo)
        await store.send(.layoutEditorChanged(true)).finish()
        await store.send(.layoutSelected(.threeRows)).finish()
        await store.send(.layoutStyleSelected(.whole)).finish()
        #expect(store.layout == PrintLayout(shape: .threeRows, style: .whole, isManual: true))
        #expect(recorder.strips.value.last?.layout == store.layout)
        await store.send(.formatSelected(.feed)).finish()
        #expect(store.layout.shape == .threeRows)
        await store.send(.gradingChanged(true)).finish()
        await store.send(.gradeScopeSelected(2)).finish()
        await store.send(.printSelected(.tide)).finish()
        await store.send(.gradingChanged(false)).finish()

        // 3→2장: 장수가 바뀌면 추천 배치로 돌아가고 방식은 유지한다.
        let ids = input.photoIDs
        let (second, third) = (ids[1], ids[2])
        store.send(.selectFrame(0))
        await store.send(.removeTapped).finish()
        #expect(store.photoIDs == [second, third] && store.isStrip && store.selectedIndex == 0)
        #expect(store.layout.shape.count == 2 && !store.layout.isManual && store.layout.style == .whole)
        #expect(store.overriddenPhotoNumbers == [2] && store.thumbnails == [Data([2]), Data([3])])

        // 2→1장: 한 컷이 되고 배치 탭을 떠나며, 남은 사진의 색감이 모든 사진의 색감이 된다.
        // 남은 사진은 세로라 한 장 기준으로 다시 읽지 않는다.
        await store.send(.layoutEditorChanged(true)).finish()
        store.send(.selectFrame(0))
        await store.send(.removeTapped).finish()
        #expect(store.photoIDs == [third] && store.mode == .single && store.editor == .scene)
        #expect(store.grade.style == .tide && store.gradeOverrides.isEmpty)
        #expect(calls.value.isEmpty)
        store.send(.removeTapped)
        #expect(store.photoCount == 1)

        // 1→2장: 합본으로 바뀌고 추가 한도는 남은 장수다.
        store.send(.addTapped)
        #expect(store.picker == .add(limit: 2))
        let provider = NSItemProvider()
        await store.send(.photosPicked([PickedPrintPhoto(provider), PickedPrintPhoto(provider),
                                        PickedPrintPhoto(provider)])).finish()
        #expect(calls.value == [false, false])
        #expect(store.photoCount == 3 && store.isStrip && store.photoIDs.first == third)
        #expect(store.thumbnails == [Data([3]), Data([7]), Data([7])])
        #expect(store.layout.shape.count == 3 && !store.layout.isManual && store.editor == .scene)
        #expect(recorder.photos.value.photoIDs == store.photoIDs)
        store.send(.addTapped)
        #expect(store.picker == nil)
    }

    @Test func oneLandscapePhotoIsReloadedAtFullSizeWhenItBecomesSingleAgain() async throws {
        let input = try PrintPhotoSet(photos: [Self.photo(1), Self.photo(2)])
        let recorder = Recorder(input)
        let full = try Self.image(80, 60)
        let store = editor(input, recorder: recorder, loader: { _, single in
            #expect(single)
            return PrintPhotoSet.Photo(image: full, thumbnail: Data([0]))
        })
        await store.send(.task).finish()
        let survivor = input.photoIDs[1]
        await store.send(.removeTapped).finish()
        #expect(store.photoIDs == [survivor] && store.photos?.images.first?.width == 80)
        #expect(store.thumbnails == [Data([2])] && recorder.photos.value.images.first?.width == 80)
        // 다른 사진의 늦은 응답은 받지 않는다.
        await store.send(.photoReloaded(UUID(), try Self.image(20, 10))).finish()
        #expect(store.photos?.images.first?.width == 80)
    }

    @Test func colorScopeEditsOnePhotoAndMatchAllAndStylesClearIt() async throws {
        let style = SavedPrintStyle(format: .feed, grade: .init(style: .silver, intensity: 41),
                                    coverPaper: .white, stripPaper: .ink)
        let input = try PrintPhotoSet(photos: [Self.photo(1), Self.photo(2), Self.photo(3)])
        let recorder = Recorder(input)
        let store = editor(input, recorder: recorder, style: style)
        await store.send(.task).finish()
        await store.send(.gradingChanged(true)).finish()
        #expect(store.gradeScope == nil && store.activeGrade == store.grade)

        await store.send(.gradeScopeSelected(2)).finish()
        #expect(store.gradeScopeIndex == 2 && store.selectedIndex == 2 && store.swatches.first == Data([3]))
        await store.send(.printSelected(.tide)).finish()
        await store.send(.intensityChanged(30)).finish()
        #expect(store.grade.style == .original && store.withState { $0.grade(at: 2) } == FilmGrade(style: .tide, intensity: 30))
        #expect(recorder.strips.value.last?.frames.map { $0.grade?.style } == [nil, nil, .tide])

        // 모든 사진의 색감은 따로 정한 사진을 덮지 않는다.
        await store.send(.gradeScopeSelected(nil)).finish()
        await store.send(.printSelected(.silver)).finish()
        #expect(store.withState { $0.grade(at: 0) }.style == .silver && store.withState { $0.grade(at: 2) }.style == .tide)

        // 따로 저장은 장마다 자기 색감으로 그린다.
        await store.send(.seriesModeChanged(true)).finish()
        let pages: [Data] = [Data([1]) + Data("silver".utf8), Data([2]) + Data("silver".utf8), Data([3]) + Data("tide".utf8)]
        #expect(store.seriesJPEGs == pages)
        await store.send(.stripModeChanged(true)).finish()

        await store.send(.gradeScopeSelected(2)).finish()
        await store.send(.gradeMatchAllTapped).finish()
        #expect(store.gradeOverrides.isEmpty && store.activeGrade == store.grade)

        // 스타일을 적용하면 사진별 색감을 지운다.
        await store.send(.printSelected(.tide)).finish()
        #expect(store.overriddenPhotoNumbers == [3])
        await store.send(.applyStyle).finish()
        #expect(store.gradeOverrides.isEmpty && store.gradeScope == nil && store.grade == style.grade)
        #expect(store.currentStyle == style)
    }

    @Test func singlePhotoShowsItsOwnColorAndUsesItForTheSingleFrame() async throws {
        let input = try PrintPhotoSet(photos: [Self.photo(1), Self.photo(2)])
        let recorder = Recorder(input)
        let store = editor(input, recorder: recorder)
        await store.send(.task).finish()
        await store.send(.stripModeChanged(false)).finish()
        await store.send(.gradingChanged(true)).finish()
        await store.send(.gradeScopeSelected(1)).finish()
        await store.send(.printSelected(.tide)).finish()
        #expect(store.selectedIndex == 1 && store.jpeg == Data([2]) + Data("tide".utf8))
        await store.send(.gradeScopeSelected(nil)).finish()
        await store.send(.photoSelected(0)).finish()
        #expect(store.jpeg == Data([1]) + Data("original".utf8))
        #expect(store.motionRequest?.grade.style == .original)
        await store.send(.photoSelected(1)).finish()
        #expect(store.motionRequest?.grade.style == .tide)
    }

    @Test func motionLoadsOnlyPhotosItHasNotSeen() async throws {
        let input = try PrintPhotoSet(photos: [Self.photo(1, live: true), Self.photo(2)])
        let recorder = Recorder(input)
        let replacement = try Self.photo(5, live: true)
        let loads = LockIsolated<[String]>([])
        let requests = LockIsolated<[MotionRequest]>([])
        var source = recorder.source
        source.motionFolder = URL(fileURLWithPath: "/tmp/motion-live")
        source.motion = { request, _ in
            requests.withValue { $0.append(request) }
            return MotionPrintOutput(pages: [.init(url: URL(fileURLWithPath: "/tmp/m.mp4"), poster: Data([1]), period: 90)],
                                     windows: [nil])
        }
        let store = Store(initialState: FilmStillFeature.State(photos: input)) { FilmStillFeature() } withDependencies: {
            $0.continuousClock = ContinuousClock()
            $0.photoPrintSource = { [source] _ in source }
            $0.printPhotoLoader = { _, _ in replacement }
            $0.printMotionLoader = { item, _ in
                let name = item.provider.suggestedName ?? ""
                loads.withValue { $0.append(name) }
                return URL(fileURLWithPath: "/tmp/\(name).mov")
            }
        }
        await store.send(.task).finish()
        await store.send(.motionToggled).finish()
        try await waitUntil { !requests.value.isEmpty }
        #expect(loads.value == ["photo-1"])
        #expect(requests.value.last?.clips == [URL(fileURLWithPath: "/tmp/photo-1.mov"), nil])

        store.send(.selectFrame(1))
        store.send(.replaceTapped)
        await store.send(.photosPicked([PickedPrintPhoto(NSItemProvider())])).finish()
        try await waitUntil { requests.value.last?.clips.count == 2 && requests.value.last?.clips[1] != nil }
        #expect(loads.value == ["photo-1", "photo-5"])
        #expect(requests.value.last?.clips == [URL(fileURLWithPath: "/tmp/photo-1.mov"),
                                               URL(fileURLWithPath: "/tmp/photo-5.mov")])
        await store.send(.photoMoved(from: 1, to: 0)).finish()
        try await waitUntil { requests.value.last?.clips.first == URL(fileURLWithPath: "/tmp/photo-5.mov") }
        #expect(loads.value.count == 2)
    }

    private func waitUntil(_ condition: @escaping @Sendable () -> Bool) async throws {
        for _ in 0..<200 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition())
    }
}

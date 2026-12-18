import ComposableArchitecture
import CoreGraphics
import Foundation
import Models
import Testing
@testable import FilmStillFeature

/// 라이브 포토카드 편집: 순서 바꾸기·교체·빼기·추가(3~4장), 칸 구도, 배치, 사진별 색감, Live Photo 길이 조절.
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
                                   livePhoto: live ? item : nil)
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
                jpeg: { [photos, grades] key, _, grade, _ in
                    grades.withValue { $0.append(grade) }
                    let set = photos.value
                    return set.thumbnails[Int(key)] + Data(grade.style.rawValue.utf8)
                },
                stripJPEG: { [photos, strips] strip, _, _, _ in
                    strips.withValue { $0.append(strip) }
                    return Data(photos.value.thumbnails.flatMap { $0 })
                },
                seriesJPEGs: { [photos] strip, _, grade, _ in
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
        loader: @escaping @Sendable (PickedPrintPhoto) async throws -> PrintPhotoSet.Photo = { _ in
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
        let input = try PrintPhotoSet(photos: [Self.photo(1), Self.photo(2), Self.photo(3)])
        let recorder = Recorder(input)
        let replacement = try Self.photo(9, portrait: true)
        let store = editor(input, recorder: recorder, loader: { item in
            if item.provider.suggestedName == "fails" { throw CocoaError(.fileReadCorruptFile) }
            return replacement
        })
        await store.send(.task).finish()
        let (first, second, third) = (input.photoIDs[0], input.photoIDs[1], input.photoIDs[2])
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
        #expect(store.picker == nil && store.photoIDs == [first, second, third])

        // 읽지 못하면 그대로 두고 알린다.
        store.send(.replaceTapped)
        let failing = NSItemProvider()
        failing.suggestedName = "fails"
        await store.send(.photosPicked([PickedPrintPhoto(failing)])).finish()
        #expect(store.photoEditFailed && store.photoEdit == nil && store.photoIDs == [first, second, third])

        store.send(.replaceTapped)
        #expect(!store.photoEditFailed)
        let loading = store.send(.photosPicked([PickedPrintPhoto(NSItemProvider())]))
        #expect(store.photoEdit?.kind == .replace(second) && store.picker == nil)
        store.send(.saveTapped)
        store.send(.removeTapped)
        store.send(.addTapped)
        #expect(store.saveStatus == .idle && store.photoCount == 3 && store.picker == nil)
        await loading.finish()

        #expect(store.photoIDs == [first, replacement.id, third] && store.selectedIndex == 1)
        #expect(store.selectedCellFraming == PrintCellFraming() && store.gradeOverrides[replacement.id]?.style == .silver)
        #expect(store.gradeOverrides[second] == nil && store.cellFramings.isEmpty)
        #expect(store.thumbnails == [Data([1]), Data([9]), Data([3])])
        #expect(store.jpeg == Data([1, 9, 3]) && !store.photoEditFailed)
    }

    @Test func addingAndRemovingStayBetweenThreeAndFourPhotos() async throws {
        let input = try PrintPhotoSet(photos: [Self.photo(1, portrait: true), Self.photo(2, portrait: true),
                                               Self.photo(3, portrait: true)])
        let recorder = Recorder(input)
        let added = try Self.photo(7, portrait: true)
        let calls = LockIsolated(0)
        let store = editor(input, recorder: recorder, loader: { _ in
            calls.withValue { $0 += 1 }
            var photo = added
            photo.id = UUID()
            return photo
        })
        await store.send(.task).finish()
        // 세로 세 장은 스토리에서 위 하나 아래 둘이 추천이다.
        #expect(store.layout.shape == .oneOverTwo && store.layoutCandidates.first?.shape == .oneOverTwo)
        #expect(store.layoutCandidates.allSatisfy { $0.shape.count == 3 })
        await store.send(.layoutEditorChanged(true)).finish()
        await store.send(.layoutSelected(.threeRows)).finish()
        await store.send(.layoutStyleSelected(.whole)).finish()
        #expect(store.layout == PrintLayout(shape: .threeRows, style: .whole, isManual: true))
        #expect(recorder.strips.value.last?.layout == store.layout)
        await store.send(.gradingChanged(true)).finish()
        await store.send(.gradeScopeSelected(2)).finish()
        await store.send(.printSelected(.tide)).finish()
        await store.send(.gradingChanged(false)).finish()

        // 3장에서는 뺄 수 없다.
        let ids = input.photoIDs
        store.send(.selectFrame(0))
        #expect(!store.canRemovePhoto && store.canAddPhoto)
        store.send(.removeTapped)
        #expect(store.photoIDs == ids)

        // 3→4장: 한 장만 더하고, 장수가 바뀌면 추천 배치로 돌아가며 방식은 유지한다.
        store.send(.addTapped)
        #expect(store.picker == .add(limit: 1))
        let provider = NSItemProvider()
        await store.send(.photosPicked([PickedPrintPhoto(provider), PickedPrintPhoto(provider)])).finish()
        #expect(calls.value == 1)
        #expect(store.photoCount == 4 && store.isStrip && Array(store.photoIDs.prefix(3)) == ids)
        #expect(store.thumbnails == [Data([1]), Data([2]), Data([3]), Data([7])])
        #expect(store.layout.shape.count == 4 && !store.layout.isManual && store.layout.style == .whole)
        #expect(!store.layoutCandidates.isEmpty && store.layoutCandidates.allSatisfy { $0.shape.count == 4 })
        #expect(store.overriddenPhotoNumbers == [3] && store.editor == .scene)
        #expect(recorder.photos.value.photoIDs == store.photoIDs)
        #expect(recorder.strips.value.last?.frames.count == 4 && store.jpeg == Data([1, 2, 3, 7]))
        #expect(!store.canAddPhoto && store.canRemovePhoto)
        store.send(.addTapped)
        #expect(store.picker == nil)

        // 4→3장: 뺀 사진의 상태만 사라진다. 다시 3장이라 더 뺄 수 없다.
        store.send(.selectFrame(2))
        await store.send(.removeTapped).finish()
        #expect(store.photoIDs == [ids[0], ids[1], store.photoIDs[2]] && store.photoCount == 3)
        #expect(store.gradeOverrides.isEmpty && store.selectedIndex == 2 && store.isStrip)
        #expect(store.layout.shape.count == 3 && store.thumbnails == [Data([1]), Data([2]), Data([7])])
        store.send(.removeTapped)
        #expect(store.photoCount == 3)
    }

    @Test func photocardsAlwaysStayACombinedCard() async throws {
        let input = try PrintPhotoSet(photos: [Self.photo(1), Self.photo(2), Self.photo(3), Self.photo(4)])
        let recorder = Recorder(input)
        let store = editor(input, recorder: recorder)
        await store.send(.task).finish()
        #expect(store.isStrip && store.photoCount == 4 && store.layout.shape.count == 4)
        // 필름의 한 컷·따로 저장 전환은 사진에서 받지 않는다.
        store.send(.stripModeChanged(false))
        store.send(.seriesModeChanged(true))
        #expect(store.isStrip && store.outputCount == 1)
        #expect(store.motionRequest?.layout == .strip(try #require(store.renderStrip)))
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

    @Test func motionLoadsOnlyPhotosItHasNotSeen() async throws {
        let input = try PrintPhotoSet(photos: [Self.photo(1, live: true), Self.photo(2), Self.photo(3)])
        let recorder = Recorder(input)
        let replacement = try Self.photo(5, live: true)
        let loads = LockIsolated<[String]>([])
        let requests = LockIsolated<[MotionRequest]>([])
        var source = recorder.source
        source.motionFolder = URL(fileURLWithPath: "/tmp/motion-live")
        source.motion = { request, _ in
            requests.withValue { $0.append(request) }
            return MotionPrintOutput(pages: [.init(url: URL(fileURLWithPath: "/tmp/m.mp4"), poster: Data([1]), period: 90, frames: 90 * 2)],
                                     windows: [nil])
        }
        let store = Store(initialState: FilmStillFeature.State(photos: input)) { FilmStillFeature() } withDependencies: {
            $0.continuousClock = ContinuousClock()
            $0.photoPrintSource = { [source] _ in source }
            $0.printPhotoLoader = { _ in replacement }
            $0.printMotionLoader = { item, _ in
                let name = item.provider.suggestedName ?? ""
                loads.withValue { $0.append(name) }
                return URL(fileURLWithPath: "/tmp/\(name).mov")
            }
        }
        // 칩 없이 편집기를 열면 바로 받는다. 칸마다 그 영상을 재생하고 완성 영상은 미리 만들지 않는다.
        await store.send(.task).finish()
        try await waitFor { store.motion.clips?.count == 3 && !store.motion.isLoading && !store.isRendering }
        #expect(loads.value == ["photo-1"])
        #expect(store.motionRequest?.clips == [URL(fileURLWithPath: "/tmp/photo-1.mov"), nil, nil])

        store.send(.selectFrame(1))
        store.send(.replaceTapped)
        await store.send(.photosPicked([PickedPrintPhoto(NSItemProvider())])).finish()
        try await waitFor { store.motionRequest?.clips[1] != nil && !store.motion.isLoading }
        #expect(loads.value == ["photo-1", "photo-5"])
        #expect(store.motionRequest?.clips == [URL(fileURLWithPath: "/tmp/photo-1.mov"),
                                               URL(fileURLWithPath: "/tmp/photo-5.mov"), nil])
        await store.send(.photoMoved(from: 1, to: 0)).finish()
        try await waitFor { store.motionRequest?.clips.first == URL(fileURLWithPath: "/tmp/photo-5.mov") && !store.isRendering }
        #expect(loads.value.count == 2 && requests.value.isEmpty)

        // 저장을 누른 순간 받은 영상으로 만든다.
        store.send(.saveTapped)
        try await waitUntil { requests.value.count == 1 }
        #expect(requests.value.last?.clips == [URL(fileURLWithPath: "/tmp/photo-5.mov"),
                                               URL(fileURLWithPath: "/tmp/photo-1.mov"), nil])
    }

    /// 편집기를 열 때 받은 쌍 영상으로 `길이 조절`이 바로 열리고, `완료`하면 그 구간으로 영상을 다시 만든다.
    @Test func trimLoadsThePairedVideoAndAppliesTheRangeToTheMovingPrint() async throws {
        let input = try PrintPhotoSet(photos: [Self.photo(1, live: true), Self.photo(2), Self.photo(3, live: true)])
        let recorder = Recorder(input)
        let replacement = try Self.photo(5)
        let loads = LockIsolated<[String]>([])
        let requests = LockIsolated<[MotionRequest]>([])
        var source = recorder.source
        source.motionFolder = URL(fileURLWithPath: "/tmp/motion-trim")
        source.motion = { request, _ in
            requests.withValue { $0.append(request) }
            return MotionPrintOutput(pages: [.init(url: URL(fileURLWithPath: "/tmp/m.mp4"), poster: Data([1]), period: 60, frames: 60 * 2)],
                                     windows: [nil])
        }
        let store = Store(initialState: FilmStillFeature.State(photos: input)) { FilmStillFeature() } withDependencies: {
            $0.continuousClock = ContinuousClock()
            $0.photoPrintSource = { [source] _ in source }
            $0.printPhotoLoader = { _ in replacement }
            $0.printMotionLoader = { item, _ in
                let name = item.provider.suggestedName ?? ""
                loads.withValue { $0.append(name) }
                return URL(fileURLWithPath: "/tmp/\(name).mov")
            }
        }
        await store.send(.task).finish()
        let ids = input.photoIDs
        try await waitFor { store.motion.clips?.count == 3 && !store.motion.isLoading && !store.isRendering }
        #expect(loads.value == ["photo-1", "photo-3"] && store.motionRequest?.trims == [nil, nil, nil])

        // 일반 사진은 열지 않는다.
        store.send(.selectFrame(1))
        #expect(!store.canTrimSelected)
        store.send(.trimTapped)
        #expect(store.trimPending == nil && store.trimEditor == nil)

        // 이미 받은 쌍 영상으로 바로 연다.
        store.send(.selectFrame(2))
        #expect(store.canTrimSelected)
        await store.send(.trimTapped).finish()
        #expect(loads.value.count == 2 && store.trimPending == nil)
        #expect(store.trimEditor == .init(id: ids[2], url: URL(fileURLWithPath: "/tmp/photo-3.mov"), range: nil))

        // 다른 사진의 `완료`는 받지 않는다.
        store.send(.trimApplied(id: ids[0], 0.5...2))
        #expect(store.motion.trims.isEmpty && store.trimEditor != nil)

        // 같은 구간(전체)으로 `완료`하면 바뀌는 것이 없다.
        await store.send(.trimApplied(id: ids[2], nil)).finish()
        #expect(store.trimEditor == nil && store.motion.trims.isEmpty)

        // `완료`하면 그 구간을 칸 영상과 저장할 영상에 쓴다. 영상은 미리 만들지 않는다.
        store.send(.trimTapped)
        await store.send(.trimApplied(id: ids[2], 0.5...2)).finish()
        #expect(store.trimEditor == nil && store.motion.isOn && store.selectedTrim == 0.5...2)
        #expect(store.motionRequest?.trims == [nil, nil, 0.5...2])
        #expect(store.motionRequest?.clips == [URL(fileURLWithPath: "/tmp/photo-1.mov"), nil,
                                               URL(fileURLWithPath: "/tmp/photo-3.mov")])
        #expect(requests.value.isEmpty)

        // 다시 열면 바로 그 구간으로 열리고, 영상은 다시 받지 않는다.
        store.send(.trimTapped)
        #expect(store.trimEditor?.range == 0.5...2 && loads.value.count == 2)
        store.send(.trimDismissed)
        #expect(store.trimEditor == nil && store.selectedTrim == 0.5...2)

        // 순서를 바꿔도 구간은 사진을 따라간다.
        await store.send(.photoMoved(from: 2, to: 0)).finish()
        #expect(store.motionRequest?.trims == [0.5...2, nil, nil])

        // 저장을 누르면 그 구간으로 만든다.
        try await waitFor { !store.isRendering }
        store.send(.saveTapped)
        try await waitUntil { requests.value.count == 1 }
        #expect(requests.value.last?.trims == [0.5...2, nil, nil])
        try await waitFor { store.saveStatus == .denied }

        // 전체로 돌리면 구간을 지운다.
        store.send(.trimTapped)
        await store.send(.trimApplied(id: ids[2], nil)).finish()
        #expect(store.motion.trims.isEmpty && store.motionRequest?.trims == [nil, nil, nil])

        // 교체하면 그 사진의 구간도 사라진다.
        store.send(.trimTapped)
        await store.send(.trimApplied(id: ids[2], 1...2.5)).finish()
        #expect(store.motion.trims[ids[2]] == 1...2.5)
        store.send(.replaceTapped)
        await store.send(.photosPicked([PickedPrintPhoto(NSItemProvider())])).finish()
        #expect(store.motion.trims.isEmpty && store.photoIDs.first == replacement.id && !store.canTrimSelected)
    }

    @Test func trimReportsAMissingPairedVideo() async throws {
        let input = try PrintPhotoSet(photos: [Self.photo(1, live: true), Self.photo(2), Self.photo(3)])
        let recorder = Recorder(input)
        var source = recorder.source
        source.motionFolder = URL(fileURLWithPath: "/tmp/motion-trim-missing")
        let store = Store(initialState: FilmStillFeature.State(photos: input)) { FilmStillFeature() } withDependencies: {
            $0.continuousClock = ContinuousClock()
            $0.photoPrintSource = { [source] _ in source }
            $0.printMotionLoader = { _, _ in nil }
        }
        // 편집기를 열 때 받지 못했으니 정지 인화로 두고 실패를 알린다.
        await store.send(.task).finish()
        #expect(store.motion.isOn && store.motion.loadFailed && !store.isMotionOutput)
        await store.send(.trimTapped).finish()
        #expect(store.trimFailed && store.trimEditor == nil && store.trimPending == nil)
        // 다시 누르면 다시 받아 본다.
        await store.send(.trimTapped).finish()
        #expect(store.trimFailed && store.trimEditor == nil && store.motion.loadFailed)
    }

    @Test func trimRangeKeepsTheLoopableMinimumAndStoresWholeAsNil() {
        let minimum = LivePhotoTrimRange.minimum
        #expect(abs(minimum - 1.4) < 1e-9)
        #expect(!LivePhotoTrimRange.canTrim(duration: 1.3) && LivePhotoTrimRange.canTrim(duration: 1.4))
        // 저장한 구간이 없거나 영상과 맞지 않으면 전체로 연다.
        #expect(LivePhotoTrimRange.initial(nil, duration: 3) == 0...3)
        #expect(LivePhotoTrimRange.initial(0.5...4, duration: 3) == 0...3)
        #expect(LivePhotoTrimRange.initial(1...1.5, duration: 3) == 0...3)
        #expect(LivePhotoTrimRange.initial(0.5...2, duration: 3) == 0.5...2)
        // 한쪽 끝을 옮겨도 다른 끝은 그대로고 1.4초보다 짧아지지 않는다.
        let start = LivePhotoTrimRange.moving(.start, to: 2.5, in: 0...3, duration: 3)
        #expect(abs(start.lowerBound - 1.6) < 1e-9 && start.upperBound == 3)
        let end = LivePhotoTrimRange.moving(.end, to: 0.2, in: 0.5...3, duration: 3)
        #expect(end.lowerBound == 0.5 && abs(end.upperBound - 1.9) < 1e-9)
        #expect(LivePhotoTrimRange.moving(.start, to: -1, in: 1...3, duration: 3) == 0...3)
        #expect(LivePhotoTrimRange.moving(.end, to: 9, in: 0...2, duration: 3) == 0...3)
        // 영상 전체(한 프레임 안쪽)는 nil로 남긴다.
        #expect(LivePhotoTrimRange.stored(0...3, duration: 3) == nil)
        #expect(LivePhotoTrimRange.stored(0.01...2.99, duration: 3) == nil)
        #expect(LivePhotoTrimRange.stored(0.5...3, duration: 3) == 0.5...3)
    }

    @Test func trimSecondsBecomeTheFramesTheMovingPrintReads() {
        // 30fps: 0.5초 = 15번 프레임부터, 2초 = 60번 프레임 직전까지.
        #expect(MotionClip.frames(trim: 0.5...2, frameCount: 90) == 15..<60)
        #expect(MotionClip.frames(trim: nil, frameCount: 90) == 0..<90)
        // 영상보다 길게 남은 구간은 영상 끝에서 자른다.
        #expect(MotionClip.frames(trim: 1...5, frameCount: 90) == 30..<90)
        // 영상 밖이면 전체다.
        #expect(MotionClip.frames(trim: 4...5, frameCount: 90) == 0..<90)
        #expect(MotionClip.frames(trim: 0...(.infinity), frameCount: 90) == 0..<90)
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition())
    }

    private func waitUntil(_ condition: @escaping @Sendable () -> Bool) async throws {
        for _ in 0..<200 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition())
    }
}

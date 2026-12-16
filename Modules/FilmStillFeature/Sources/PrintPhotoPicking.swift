import AVFoundation
import ComposableArchitecture
import Foundation

/// 라이브 포토카드의 `사진 고르기 → 사진 확인`.
///
/// iOS 사진 선택기(`PrintPhotoPicker`)에서 고른 순서대로 3~4장을 받고, 확인 화면에서 Live Photo의 쌍 영상을
/// 소리 없이 반복 재생해 맞는 사진인지 보여 준다. 확인 화면에서 바꾸기·더 고르기·다시 고르기로 고친 뒤
/// `이 사진으로 만들기`에서 편집기로 넘어간다. 사진과 쌍 영상은 받는 즉시 뒤에서 읽어 두고 그대로 편집기에 넘긴다
/// (편집기가 다시 읽지 않는다). 2026-12-16 사용자 결정으로 앱 안에 넣었던 선택기를 iOS 선택기로 되돌렸다.
///
/// 사진마다 사진 앱의 식별자(`PickedPrintPhoto.assetID`)를 키로 두어, `다시 고르기`가 목록 전체를 다시 보내도
/// 이미 읽은 사진은 다시 읽지 않는다.
@Reducer
struct PrintPhotoPicking {
    @ObservableState
    struct State: Equatable {
        var entries: IdentifiedArrayOf<Entry> = []
        /// 띄워 둔 iOS 사진 선택기. 흐름은 처음 고르기(`.all`)로 시작한다.
        var picker: Picker? = .all
        /// 처음 고르기를 마쳤다. 그 전에는 선택기가 흐름의 첫 화면이고, 그 뒤로는 확인 화면이다.
        var hasPicked = false
        var made: Made?
        /// 쌍 영상을 꺼내 두는 폴더. 편집기가 이 파일을 그대로 쓰므로 흐름을 닫을 때 지운다.
        let folder: URL

        init(folder: URL = MotionPrintFiles.root
                .appendingPathComponent("pick-\(UUID().uuidString)", isDirectory: true)) {
            self.folder = folder
        }

        var ids: [String] { entries.map(\.id) }
        var canContinue: Bool { PrintPhotoSet.counts.contains(entries.count) }
        /// 3장에 모자란 장수.
        var missing: Int { max(0, PrintPhotoSet.counts.lowerBound - entries.count) }
        var canAdd: Bool { entries.count < PrintPhotoSet.counts.upperBound }
        /// `더 고르기`로 고를 수 있는 장수.
        var addLimit: Int { PrintPhotoSet.counts.upperBound - entries.count }
        /// 사진은 모두 읽어야 만든다. 쌍 영상은 편집기가 필요할 때 다시 읽으므로 기다리지 않는다.
        var canMake: Bool { canContinue && entries.allSatisfy { $0.photo != nil } }
        var isLoading: Bool { entries.contains { $0.photo == nil && !$0.failed } }
        var liveCount: Int { entries.filter(\.isLive).count }
        var stillCount: Int { entries.filter { $0.photo != nil && !$0.isLive }.count }
    }

    struct Entry: Identifiable, Equatable {
        enum Clip: Equatable {
            /// 일반 사진이거나 아직 Live Photo인지 모른다.
            case none
            case loading
            /// 쌍 영상 파일과 길이(초).
            case ready(URL, seconds: Double?)
            /// 쌍 영상을 받지 못했다(대개 오프라인). 편집기를 열 때 다시 읽고, 그래도 못 받으면 그 칸은 멈춰 있다.
            case failed
        }

        let id: String
        let item: PickedPrintPhoto
        var photo: PrintPhotoSet.Photo?
        var failed = false
        var clip = Clip.none

        var isLive: Bool { photo?.livePhoto != nil }

        var clipURL: URL? {
            if case let .ready(url, _) = clip { url } else { nil }
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.id == rhs.id && lhs.item == rhs.item && lhs.photo?.id == rhs.photo?.id
                && lhs.isLive == rhs.isLive && lhs.failed == rhs.failed && lhs.clip == rhs.clip
        }
    }

    /// iOS 사진 선택기를 띄운 까닭.
    enum Picker: Equatable {
        /// 처음 고르기와 `다시 고르기`. 지금 고른 사진을 미리 고른 채 3~4장을 다시 고른다.
        case all
        /// 그 자리의 사진 한 장을 바꾼다.
        case replace(String)
        /// 모자란 장수나 네 번째 사진을 더한다.
        case add(limit: Int)

        var limit: Int {
            switch self {
            case .all: PrintPhotoSet.counts.upperBound
            case .replace: 1
            case let .add(limit): limit
            }
        }
    }

    /// 편집기에 넘길 사진 묶음과 미리 읽은 쌍 영상. 일반 사진은 `nil` 항목, 못 받은 Live Photo는 항목이 없다.
    struct Made: Equatable {
        let photos: PrintPhotoSet
        let clips: [UUID: URL?]
    }

    enum Action: BindableAction {
        case binding(BindingAction<State>)
        /// 선택기가 끝나며 알려 준 선택(고른 순서). 취소하면 빈 목록이다.
        case pickerFinished([PickedPrintPhoto])
        case pickerDismissed
        case againTapped
        case replaceTapped(String)
        case addTapped
        case retryTapped(String)
        case photoLoaded(String, Result<PrintPhotoSet.Photo, any Error>)
        case clipLoaded(String, URL?, seconds: Double?)
        case makeTapped
        case disappeared
    }

    enum CancelID: Hashable {
        case photo(String)
        case clip(String)
    }

    @Dependency(\.printPhotoLoader) private var photoLoader
    @Dependency(\.printMotionLoader) private var motionLoader

    var body: some ReducerOf<Self> {
        BindingReducer()
        Reduce { state, action in
            switch action {
            case .binding:
                return .none

            case let .pickerFinished(items):
                guard let picker = state.picker else { return .none }
                state.picker = nil
                guard !items.isEmpty else { return .none }
                switch picker {
                case .all:
                    state.hasPicked = true
                    return select(items, &state)
                case let .replace(old):
                    let item = items[0]
                    let id = Self.id(item)
                    // 이미 고른 사진을 다시 고르면 그대로 둔다.
                    guard state.entries[id: id] == nil, let index = state.entries.index(id: old) else { return .none }
                    let removed = state.entries.remove(at: index)
                    state.entries.insert(Entry(id: id, item: item), at: index)
                    return .merge(discard(removed), load(id, item))
                case .add:
                    return select(state.entries.map(\.item) + items, &state)
                }

            case .pickerDismissed:
                state.picker = nil
                return .none

            case .againTapped:
                state.picker = .all
                return .none

            case let .replaceTapped(id):
                guard state.entries[id: id] != nil else { return .none }
                state.picker = .replace(id)
                return .none

            case .addTapped:
                guard state.canAdd else { return .none }
                state.picker = .add(limit: state.addLimit)
                return .none

            case let .retryTapped(id):
                guard let entry = state.entries[id: id] else { return .none }
                if entry.failed {
                    state.entries[id: id]?.failed = false
                    return load(id, entry.item)
                }
                guard entry.clip == .failed, entry.isLive else { return .none }
                state.entries[id: id]?.clip = .loading
                return loadClip(id, entry.item, folder: state.folder)

            case let .photoLoaded(id, result):
                guard let entry = state.entries[id: id] else { return .none }
                switch result {
                case let .success(photo):
                    state.entries[id: id]?.photo = photo
                    state.entries[id: id]?.failed = false
                    guard photo.livePhoto != nil else { return .none }
                    state.entries[id: id]?.clip = .loading
                    return loadClip(id, entry.item, folder: state.folder)
                case .failure:
                    state.entries[id: id]?.failed = true
                    return .none
                }

            case let .clipLoaded(id, url, seconds):
                guard state.entries[id: id] != nil, state.made == nil else {
                    // 그사이 뺀 사진의 영상이다.
                    return url.map(Self.remove) ?? .none
                }
                state.entries[id: id]?.clip = url.map { .ready($0, seconds: seconds) } ?? .failed
                return .none

            case .makeTapped:
                guard state.made == nil, state.canMake,
                      let photos = try? PrintPhotoSet(photos: state.entries.compactMap(\.photo))
                else { return .none }
                var clips: [UUID: URL?] = [:]
                for entry in state.entries {
                    guard let photo = entry.photo else { continue }
                    if photo.livePhoto == nil {
                        clips[photo.id] = .some(nil)
                    } else if let url = entry.clipURL {
                        clips[photo.id] = url
                    }
                }
                state.made = Made(photos: photos, clips: clips)
                // 아직 읽는 쌍 영상은 편집기를 열 때 다시 읽는다.
                return .merge(state.entries.map { .cancel(id: CancelID.clip($0.id)) })

            case .disappeared:
                let cancels = state.entries.flatMap { entry -> [Effect<Action>] in
                    [.cancel(id: CancelID.photo(entry.id)), .cancel(id: CancelID.clip(entry.id))]
                }
                return .merge(cancels + [Self.remove(state.folder)])
            }
        }
    }

    /// 선택기가 사진 앱 식별자를 주지 않는 경우에도 같은 공급자는 같은 키다.
    static func id(_ item: PickedPrintPhoto) -> String {
        item.assetID ?? "provider-\(UInt(bitPattern: ObjectIdentifier(item.provider)))"
    }

    /// 고른 순서대로 최대 4장을 남긴다. 이미 고른 사진은 읽어 둔 것을 쓰고, 빠진 사진은 받아 둔 쌍 영상을 지운다.
    private func select(_ items: [PickedPrintPhoto], _ state: inout State) -> Effect<Action> {
        var next: IdentifiedArrayOf<Entry> = []
        var effects: [Effect<Action>] = []
        for item in items {
            guard next.count < PrintPhotoSet.counts.upperBound else { break }
            let id = Self.id(item)
            guard next[id: id] == nil else { continue }
            if let existing = state.entries[id: id] {
                next.append(existing)
            } else {
                next.append(Entry(id: id, item: item))
                effects.append(load(id, item))
            }
        }
        for entry in state.entries where next[id: entry.id] == nil {
            effects.append(discard(entry))
        }
        state.entries = next
        return .merge(effects)
    }

    private func load(_ id: String, _ item: PickedPrintPhoto) -> Effect<Action> {
        .run { [photoLoader] send in
            let result: Result<PrintPhotoSet.Photo, any Error>
            do {
                result = .success(try await photoLoader(item))
            } catch {
                result = .failure(error)
            }
            guard !Task.isCancelled else { return }
            await send(.photoLoaded(id, result))
        }
        .cancellable(id: CancelID.photo(id), cancelInFlight: true)
    }

    private func loadClip(_ id: String, _ item: PickedPrintPhoto, folder: URL) -> Effect<Action> {
        .run { [motionLoader] send in
            let url = await motionLoader(item, folder)
            var seconds: Double?
            if let url, let duration = try? await AVURLAsset(url: url).load(.duration), duration.isNumeric {
                seconds = duration.seconds
            }
            guard !Task.isCancelled else {
                if let url { try? FileManager.default.removeItem(at: url) }
                return
            }
            await send(.clipLoaded(id, url, seconds: seconds))
        }
        .cancellable(id: CancelID.clip(id), cancelInFlight: true)
    }

    /// 뺀 사진의 읽기를 멈추고 받아 둔 쌍 영상을 지운다.
    private func discard(_ entry: Entry) -> Effect<Action> {
        .merge(
            .cancel(id: CancelID.photo(entry.id)),
            .cancel(id: CancelID.clip(entry.id)),
            entry.clipURL.map(Self.remove) ?? .none
        )
    }

    private static func remove(_ url: URL) -> Effect<Action> {
        .run { _ in try? FileManager.default.removeItem(at: url) }
    }
}

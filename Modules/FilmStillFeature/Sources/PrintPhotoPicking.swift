import AVFoundation
import ComposableArchitecture
import Foundation

/// 라이브 포토카드의 `사진 고르기 → 사진 확인`.
///
/// 앱 화면 안에 넣은 선택기에서 고른 순서대로 3~4장을 모으고, 확인 화면에서 Live Photo의 쌍 영상을
/// 소리 없이 반복 재생해 맞는 사진인지 보여 준다. 사진과 쌍 영상은 고르는 즉시 뒤에서 읽어 두고,
/// `이 사진으로 만들기`에서 그대로 편집기에 넘긴다(편집기가 다시 읽지 않는다).
///
/// 선택 상태의 기준은 선택기가 알려 주는 순서다. 사진마다 사진 앱의 식별자(`PickedPrintPhoto.assetID`)를
/// 키로 두어, 선택기가 목록 전체를 다시 보내도 이미 읽은 사진은 다시 읽지 않는다.
@Reducer
struct PrintPhotoPicking {
    @ObservableState
    struct State: Equatable {
        var entries: IdentifiedArrayOf<Entry> = []
        var isConfirming = false
        /// 확인 화면에서 띄우는 한 장짜리 선택기. 바꿀 사진이거나 네 번째 사진 추가다.
        var single: Single?
        /// 확인 화면에서 사진을 바꾸거나 더하면 커진다. 고르기 화면의 선택기를 새 선택으로 다시 만든다.
        var pickerRevision = 0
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
            /// 쌍 영상을 받지 못했다(대개 오프라인). 편집기가 움직임을 켤 때 다시 읽고, 그래도 못 받으면 그 칸은 멈춰 있다.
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

    enum Single: Equatable {
        case replace(String)
        case add
    }

    /// 편집기에 넘길 사진 묶음과 미리 읽은 쌍 영상. 일반 사진은 `nil` 항목, 못 받은 Live Photo는 항목이 없다.
    struct Made: Equatable {
        let photos: PrintPhotoSet
        let clips: [UUID: URL?]
    }

    enum Action: BindableAction {
        case binding(BindingAction<State>)
        /// 앱 안의 선택기가 알려 주는 지금 선택 전체(고른 순서).
        case pickerChanged([PickedPrintPhoto])
        /// 위쪽 칸을 눌러 그 사진을 뺀다.
        case slotTapped(String)
        case nextTapped
        case againTapped
        case replaceTapped(String)
        case addTapped
        /// 한 장짜리 선택기의 결과. 취소하면 nil.
        case singlePicked(PickedPrintPhoto?)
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

            case let .pickerChanged(items):
                var next: IdentifiedArrayOf<Entry> = []
                var effects: [Effect<Action>] = []
                for item in items.prefix(PrintPhotoSet.counts.upperBound) {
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
                if !state.canContinue { state.isConfirming = false }
                return .merge(effects)

            case let .slotTapped(id):
                guard let entry = state.entries.remove(id: id) else { return .none }
                return discard(entry)

            case .nextTapped:
                guard state.canContinue else { return .none }
                state.isConfirming = true
                return .none

            case .againTapped:
                state.isConfirming = false
                return .none

            case let .replaceTapped(id):
                guard state.entries[id: id] != nil else { return .none }
                state.single = .replace(id)
                return .none

            case .addTapped:
                guard state.canAdd else { return .none }
                state.single = .add
                return .none

            case let .singlePicked(item):
                guard let single = state.single else { return .none }
                state.single = nil
                guard let item else { return .none }
                let id = Self.id(item)
                // 이미 고른 사진을 다시 고르면 그대로 둔다.
                guard state.entries[id: id] == nil else { return .none }
                switch single {
                case let .replace(old):
                    guard let index = state.entries.index(id: old) else { return .none }
                    let removed = state.entries.remove(at: index)
                    state.entries.insert(Entry(id: id, item: item), at: index)
                    state.pickerRevision += 1
                    return .merge(discard(removed), load(id, item))
                case .add:
                    guard state.canAdd else { return .none }
                    state.entries.append(Entry(id: id, item: item))
                    state.pickerRevision += 1
                    return load(id, item)
                }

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
                state.isConfirming = false
                // 아직 읽는 쌍 영상은 편집기가 움직임을 켤 때 다시 읽는다.
                return .merge(state.entries.map { .cancel(id: CancelID.clip($0.id)) })

            case .disappeared:
                let cancels = state.entries.flatMap { entry -> [Effect<Action>] in
                    [.cancel(id: CancelID.photo(entry.id)), .cancel(id: CancelID.clip(entry.id))]
                }
                return .merge(cancels + [Self.remove(state.folder)])
            }
        }
    }

    /// 선택기가 사진 앱 식별자를 주지 않는 경우(보관함을 지정하지 않은 선택기)에도 같은 공급자는 같은 키다.
    static func id(_ item: PickedPrintPhoto) -> String {
        item.assetID ?? "provider-\(UInt(bitPattern: ObjectIdentifier(item.provider)))"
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

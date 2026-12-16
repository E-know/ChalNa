import AVFoundation
import ComposableArchitecture
import DesignSystem
import Models
import PhotosUI
import SwiftUI

/// 라이브 포토카드의 첫 화면. 위에 안내와 고른 사진 4칸, 가운데 앱 안의 사진 선택기, 아래 버튼 하나다.
/// 버튼 문구가 다음 행동을 알려 준다(`사진 3장을 골라 주세요` → `1장 더 골라 주세요` → `다음`).
struct PrintPhotoPickingView: View {
    @Bindable var store: StoreOf<PrintPhotoPicking>
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                if ChalNaLayout.isSplit(proxy.size) {
                    HStack(spacing: 0) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 16) {
                                header
                                tray
                            }
                            .padding(.vertical, 8)
                        }
                        .frame(width: min(360, proxy.size.width * 0.42))
                        .safeAreaInset(edge: .bottom) { ChalNaBottomBar { nextButton } }
                        Rectangle().fill(ChalNaColor.border).frame(width: 1)
                        picker
                    }
                } else {
                    VStack(spacing: 0) {
                        // 가장 큰 글자에서도 선택기 자리가 남도록 안내만 스크롤한다.
                        ScrollView {
                            VStack(alignment: .leading, spacing: 16) {
                                header
                                tray
                            }
                            .padding(.top, 8)
                            .padding(.bottom, 16)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .frame(maxHeight: min(proxy.size.height * 0.42, 260))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("photoPick.header")
                        Rectangle().fill(ChalNaColor.border).frame(height: 1)
                        picker
                    }
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        VStack(spacing: 0) {
                            Rectangle().fill(ChalNaColor.border).frame(height: 1)
                            ChalNaBottomBar { nextButton }
                        }
                    }
                }
            }
            .chalNaScreen()
            .navigationTitle("사진 고르기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기", systemImage: "xmark") { dismiss() }
                        .accessibilityIdentifier("photoPick.close")
                }
            }
            .navigationDestination(isPresented: $store.isConfirming) {
                PrintPhotoConfirmView(store: store)
            }
        }
        .tint(ChalNaColor.textPrimary)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Live Photo 3장이나 4장을 골라 주세요")
                .font(ChalNaTypography.title)
                .foregroundStyle(ChalNaColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text("고른 순서대로 카드에 놓여요. 칸을 누르면 그 사진을 빼요.")
                .font(ChalNaTypography.label)
                .foregroundStyle(ChalNaColor.textSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 24)
    }

    private var tray: some View {
        HStack(alignment: .bottom, spacing: 10) {
            ForEach(0..<PrintPhotoSet.counts.upperBound, id: \.self) { index in
                if store.entries.indices.contains(index) {
                    let entry = store.entries[index]
                    Button {
                        store.send(.slotTapped(entry.id), animation: ChalNaMotion.fast)
                    } label: {
                        PrintPickSlot(index: index, entry: entry)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("\(index + 1)번 사진 빼기"))
                    .accessibilityIdentifier("photoPick.slot.\(index)")
                } else {
                    PrintPickSlot(index: index, entry: nil)
                        .accessibilityHidden(true)
                }
            }
            Spacer(minLength: 0)
            Text(verbatim: "\(store.entries.count) / \(PrintPhotoSet.counts.upperBound)")
                .font(ChalNaTypography.label)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(store.canContinue ? ChalNaColor.textPrimary : ChalNaColor.textSecondary)
                .accessibilityLabel(Text("\(store.entries.count)장 고름"))
                .accessibilityIdentifier("photoPick.count")
        }
        .padding(.horizontal, 24)
    }

    private var picker: some View {
        PrintPhotoLibraryPicker(selected: store.ids) { items in
            store.send(.pickerChanged(items), animation: ChalNaMotion.fast)
        }
        // 확인 화면에서 바꾸거나 더하면 새 선택으로 다시 만든다.
        .id(store.pickerRevision)
    }

    private var nextButton: some View {
        Button {
            store.send(.nextTapped)
        } label: {
            if store.entries.isEmpty {
                Text("사진 3장을 골라 주세요")
            } else if store.missing > 0 {
                Text("\(store.missing)장 더 골라 주세요")
            } else {
                Text("다음")
            }
        }
        .buttonStyle(.chalNa(.primary, size: .lg, fillWidth: true))
        .disabled(!store.canContinue)
        .accessibilityIdentifier("photoPick.next")
    }
}

/// 고른 사진 한 칸. 1~3번 빈 칸은 실선, 4번은 비워도 되는 점선 칸이다.
private struct PrintPickSlot: View {
    let index: Int
    let entry: PrintPhotoPicking.Entry?
    @ScaledMetric(relativeTo: .body) private var width: CGFloat = 56

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ChalNaRadius.sm, style: .continuous)
        // 가장 큰 글자에서도 네 칸과 장수가 한 줄에 들어가는 폭(64)까지만 커진다.
        let size = CGSize(width: min(width, 64), height: min(width, 64) * 1.25)
        ZStack(alignment: .topLeading) {
            if let entry {
                Group {
                    if let data = entry.photo?.thumbnail, let image = UIImage(data: data) {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        ChalNaColor.surface.overlay {
                            if entry.failed {
                                Image(systemName: "exclamationmark.triangle")
                                    .font(ChalNaTypography.caption)
                                    .foregroundStyle(ChalNaColor.textSecondary)
                            } else {
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                }
                .frame(width: size.width, height: size.height)
                .clipShape(shape)
                PrintPickNumber(index: index).padding(5)
            } else if PrintPhotoSet.counts.contains(index) {
                shape.strokeBorder(ChalNaColor.border, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .frame(width: size.width, height: size.height)
                    .overlay {
                        Text("선택")
                            .font(ChalNaTypography.caption)
                            .foregroundStyle(ChalNaColor.textTertiary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .padding(.horizontal, 3)
                    }
            } else {
                shape.strokeBorder(ChalNaColor.borderStrong, lineWidth: 1.5)
                    .frame(width: size.width, height: size.height)
                    .overlay {
                        Text(verbatim: "\(index + 1)")
                            .font(ChalNaTypography.caption)
                            .foregroundStyle(ChalNaColor.textSecondary)
                    }
            }
        }
        .frame(width: size.width, height: size.height)
    }
}

/// 사진 위 고른 순서 번호.
struct PrintPickNumber: View {
    let index: Int

    var body: some View {
        Text(verbatim: "\(index + 1)")
            .font(ChalNaTypography.caption)
            .monospacedDigit()
            .foregroundStyle(ChalNaColor.onAccent)
            .frame(minWidth: 20, minHeight: 20)
            .background(ChalNaColor.textPrimary, in: Circle())
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .accessibilityHidden(true)
    }
}

/// 앱 화면 안의 사진 선택기. 고를 때마다 지금 선택 전체를 고른 순서대로 알려 준다.
/// 사진 앱 식별자만 받으므로 읽기 권한을 묻지 않는다. 시스템의 추가·선택 취소 막대와 아래 고른 사진 줄은 숨긴다.
struct PrintPhotoLibraryPicker: UIViewControllerRepresentable {
    /// 화면이 아는 지금 선택. 위쪽 칸에서 뺀 사진은 선택기에서도 푼다.
    let selected: [String]
    let onChange: ([PickedPrintPhoto]) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.filter = .images
        config.selection = .continuousAndOrdered
        config.selectionLimit = PrintPhotoSet.counts.upperBound
        config.preferredAssetRepresentationMode = .current
        config.preselectedAssetIdentifiers = selected
        config.disabledCapabilities = [.selectionActions, .stagingArea]
        config.edgesWithoutContentMargins = .all
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        context.coordinator.shown = selected
        return picker
    }

    func updateUIViewController(_ picker: PHPickerViewController, context: Context) {
        context.coordinator.onChange = onChange
        let removed = context.coordinator.shown.filter { !selected.contains($0) }
        guard !removed.isEmpty else { return }
        context.coordinator.shown.removeAll { removed.contains($0) }
        picker.deselectAssets(withIdentifiers: removed)
    }

    func makeCoordinator() -> Coordinator { Coordinator(onChange: onChange) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        var onChange: ([PickedPrintPhoto]) -> Void
        /// 선택기 안에서 지금 고른 사진.
        var shown: [String] = []

        init(onChange: @escaping ([PickedPrintPhoto]) -> Void) {
            self.onChange = onChange
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            shown = results.compactMap(\.assetIdentifier)
            onChange(results.map { PickedPrintPhoto($0.itemProvider, assetID: $0.assetIdentifier) })
        }
    }
}

/// 고른 3~4장을 크게 보여 주는 확인 화면. Live Photo는 쌍 영상을 소리 없이 반복 재생한다.
struct PrintPhotoConfirmView: View {
    @Bindable var store: StoreOf<PrintPhotoPicking>
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    /// 동작 줄이기에서 누른 칸만 재생한다.
    @State private var playing: Set<String> = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("이 사진으로 만들까요?")
                        .font(ChalNaTypography.title)
                        .foregroundStyle(ChalNaColor.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    summary
                        .font(ChalNaTypography.label)
                        .foregroundStyle(ChalNaColor.textSecondary)
                        .accessibilityIdentifier("photoPick.summary")
                }
                .fixedSize(horizontal: false, vertical: true)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 260), spacing: 12, alignment: .top)],
                          alignment: .leading, spacing: 16) {
                    ForEach(Array(store.entries.enumerated()), id: \.element.id) { index, entry in
                        PrintConfirmTile(index: index, entry: entry,
                                         playing: scenePhase == .active && (!reduceMotion || playing.contains(entry.id)),
                                         reduceMotion: reduceMotion,
                                         togglePlay: { toggle(entry.id) },
                                         replace: { store.send(.replaceTapped(entry.id)) },
                                         retry: { store.send(.retryTapped(entry.id)) })
                    }
                    if store.canAdd {
                        addTile
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .chalNaScreen()
        .navigationTitle("사진 확인")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Rectangle().fill(ChalNaColor.border).frame(height: 1)
                ChalNaBottomBar {
                    VStack(spacing: 8) {
                        Button {
                            store.send(.makeTapped)
                        } label: {
                            if store.isLoading {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small)
                                    Text("사진을 불러오고 있어요")
                                }
                            } else {
                                Text("이 사진으로 만들기")
                            }
                        }
                        .buttonStyle(.chalNa(.primary, size: .lg, fillWidth: true))
                        .disabled(!store.canMake)
                        .accessibilityIdentifier("photoPick.make")
                        Button("다시 고르기") { store.send(.againTapped) }
                            .buttonStyle(.chalNa(.ghost, size: .md, fillWidth: true))
                            .accessibilityIdentifier("photoPick.again")
                    }
                }
            }
        }
        .fullScreenCover(isPresented: Binding(get: { store.single != nil },
                                              set: { if !$0 { store.send(.singlePicked(nil)) } })) {
            // 바꾸기·한 장 더는 한 장만 고른다. 사진 앱 식별자로 이미 고른 사진인지 가린다.
            PrintPhotoPicker(limit: 1, library: true) { results in
                store.send(.singlePicked(results.first))
            }
            .ignoresSafeArea()
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
    }

    @ViewBuilder
    private var summary: some View {
        let live = store.liveCount
        let still = store.stillCount
        if store.isLoading {
            Text("사진을 불러오고 있어요. Live Photo는 영상으로 보여 드려요.")
        } else if still == 0 {
            Text("Live Photo \(live)장이 카드 안에서 계속 움직여요.")
        } else if live == 0 {
            Text("Live Photo가 없어요. 사진은 카드 안에서 천천히 확대돼요.")
        } else {
            Text("Live Photo \(live)장은 계속 움직이고, 사진 \(still)장은 천천히 확대돼요.")
        }
    }

    private var addTile: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                store.send(.addTapped)
            } label: {
                RoundedRectangle(cornerRadius: ChalNaRadius.sm, style: .continuous)
                    .strokeBorder(ChalNaColor.border, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .aspectRatio(PrintConfirmTile.aspect, contentMode: .fit)
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: "plus")
                                .font(ChalNaTypography.title)
                                .accessibilityHidden(true)
                            Text("한 장 더")
                                .font(ChalNaTypography.headline)
                        }
                        .foregroundStyle(ChalNaColor.textPrimary)
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("한 장 더 넣기"))
            .accessibilityIdentifier("photoPick.add")
            Text("넣지 않아도 돼요")
                .font(ChalNaTypography.caption)
                .foregroundStyle(ChalNaColor.textSecondary)
                .frame(minHeight: 36, alignment: .leading)
        }
    }

    private func toggle(_ id: String) {
        if playing.contains(id) { playing.remove(id) } else { playing.insert(id) }
    }
}

/// 확인 화면의 사진 한 칸. 고른 사진이 맞는지 보는 화면이라 사진과 영상을 자르지 않고 칸 안에 전체를 보인다.
/// 칸은 아이폰 사진 비율(3:4)이라 세로 Live Photo는 칸을 꽉 채우고, 가로 사진은 위아래가 빈다.
private struct PrintConfirmTile: View {
    static let aspect: CGFloat = 3 / 4

    let index: Int
    let entry: PrintPhotoPicking.Entry
    let playing: Bool
    let reduceMotion: Bool
    let togglePlay: () -> Void
    let replace: () -> Void
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            media
            // 큰 글자나 긴 번역에서는 버튼이 낱말 중간에서 꺾이지 않도록 설명 아래로 내린다.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    captionText.lineLimit(2)
                    Spacer(minLength: 0)
                    replaceButton
                }
                VStack(alignment: .leading, spacing: 6) {
                    captionText
                    replaceButton
                }
            }
        }
    }

    private var captionText: some View {
        caption
            .font(ChalNaTypography.caption)
            .foregroundStyle(ChalNaColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var replaceButton: some View {
        Button(action: replace) {
            Text("바꾸기").lineLimit(1).fixedSize()
        }
        .buttonStyle(.chalNa(.secondary, size: .sm))
        .accessibilityLabel(Text("\(index + 1)번 사진 바꾸기"))
        .accessibilityIdentifier("photoPick.replace.\(index)")
    }

    private var media: some View {
        let shape = RoundedRectangle(cornerRadius: ChalNaRadius.sm, style: .continuous)
        return Color.clear
            .aspectRatio(Self.aspect, contentMode: .fit)
            .background(ChalNaColor.surface)
            .overlay {
                if let image = entry.photo?.image {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                }
            }
            .overlay {
                if let url = entry.clipURL {
                    PrintLoopPlayer(url: url, playing: playing)
                }
            }
            .overlay { status }
            .clipShape(shape)
            .overlay(alignment: .topLeading) { PrintPickNumber(index: index).padding(8) }
            .overlay(alignment: .topTrailing) {
                if entry.photo != nil {
                    ChalNaTag(entry.isLive ? "LIVE" : String(localized: "사진", bundle: AppLocalization.bundle,
                                                             locale: AppLocalization.locale), variant: entry.isLive ? .live : .neutral)
                        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                        .padding(8)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(shape)
            .onTapGesture { if reduceMotion, entry.clipURL != nil { togglePlay() } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("\(index + 1)번 사진"))
            .accessibilityValue(value)
            .accessibilityAddTraits(reduceMotion && entry.clipURL != nil ? .isButton : [])
            .accessibilityIdentifier("photoPick.tile.\(index)")
    }

    @ViewBuilder
    private var status: some View {
        if entry.failed {
            VStack(spacing: 8) {
                Text("불러오지 못했어요")
                    .font(ChalNaTypography.label)
                    .foregroundStyle(ChalNaColor.textPrimary)
                Button("다시 시도", action: retry)
                    .buttonStyle(.chalNa(.primary, size: .sm))
                    .accessibilityIdentifier("photoPick.retry.\(index)")
            }
            .multilineTextAlignment(.center)
            .padding(8)
        } else if entry.photo == nil {
            ProgressView()
        } else if entry.clip == .loading {
            ProgressView()
                .padding(10)
                .background(ChalNaColor.scrim, in: Circle())
                .tint(ChalNaColor.onMedia)
        } else if reduceMotion, entry.clipURL != nil, !playing {
            Image(systemName: "play.fill")
                .font(ChalNaTypography.title)
                .foregroundStyle(ChalNaColor.onMedia)
                .frame(width: 48, height: 48)
                .background(ChalNaColor.scrim, in: Circle())
        }
    }

    @ViewBuilder
    private var caption: some View {
        if entry.failed {
            Text("다른 사진으로 바꿔 주세요")
        } else if entry.photo == nil {
            Text("불러오는 중")
        } else if !entry.isLive {
            Text("천천히 확대돼요")
        } else {
            switch entry.clip {
            case .loading, .none: Text("영상 불러오는 중")
            case .failed: Text("영상을 받지 못했어요")
            case let .ready(_, seconds):
                if let seconds {
                    Text("\(FilmStillView.loopSeconds(seconds))초 영상")
                } else {
                    Text("영상")
                }
            }
        }
    }

    private var value: Text {
        if entry.failed { return Text("불러오지 못했어요") }
        if entry.photo == nil { return Text("불러오는 중") }
        if !entry.isLive { return Text("사진") }
        switch entry.clip {
        case .ready: return playing ? Text("Live Photo, 영상 재생 중") : Text("Live Photo, 영상 멈춤")
        case .failed: return Text("Live Photo, 영상을 받지 못했어요")
        case .loading, .none: return Text("Live Photo, 영상 불러오는 중")
        }
    }
}

/// 쌍 영상을 자르지 않고 칸 안에 전체가 보이게 소리 없이 반복 재생한다.
private struct PrintLoopPlayer: UIViewRepresentable {
    let url: URL
    let playing: Bool

    func makeUIView(context: Context) -> MotionPlayerView { MotionPlayerView() }

    func updateUIView(_ view: MotionPlayerView, context: Context) {
        view.show(url, playing: playing, gravity: .resizeAspect)
    }

    static func dismantleUIView(_ view: MotionPlayerView, coordinator: ()) {
        view.stop()
    }
}

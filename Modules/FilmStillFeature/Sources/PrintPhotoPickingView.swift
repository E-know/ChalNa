import AVFoundation
import ComposableArchitecture
import DesignSystem
import Models
import PhotosUI
import SwiftUI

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

/// iOS 사진 선택기에서 고른 사진을 크게 보여 주는 확인 화면. Live Photo는 쌍 영상을 소리 없이 반복 재생한다.
/// 여기서 바꾸기·사진 추가·다시 고르기로 고친 뒤 편집기로 넘어간다. 3장보다 적게 골랐으면 `사진 추가`로 채운다.
struct PrintPhotoConfirmView: View {
    @Bindable var store: StoreOf<PrintPhotoPicking>
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    /// 동작 줄이기에서 누른 칸만 재생한다.
    @State private var playing: Set<String> = []

    var body: some View {
        NavigationStack {
            content
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("닫기", systemImage: "xmark") { dismiss() }
                            .accessibilityIdentifier("photoPick.close")
                    }
                }
        }
        .tint(ChalNaColor.textPrimary)
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(store.missing > 0 ? LocalizedStringKey("Live Photo 3장이나 4장을 골라 주세요") : "이 사진으로 만들까요?")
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
                            if store.missing > 0 {
                                Text("\(store.missing)장 더 골라 주세요")
                            } else if store.isLoading {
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
        .fullScreenCover(isPresented: Binding(get: { store.picker != nil },
                                              set: { if !$0 { store.send(.pickerDismissed) } })) {
            // 다시 고르기는 지금 고른 사진을 미리 고른 채 연다. 바꾸기는 한 장, 사진 추가는 남은 장수만큼 고른다.
            // 사진 앱 식별자로 이미 고른 사진인지 가린다.
            PrintPhotoPicker(limit: store.picker?.limit ?? 1, library: true,
                             preselected: store.picker == .all ? store.ids : []) { results in
                store.send(.pickerFinished(results), animation: ChalNaMotion.fast)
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
            Text("Live Photo가 없어요. 사진은 카드 안에서 멈춰 있어요.")
        } else {
            Text("Live Photo \(live)장은 계속 움직이고, 사진 \(still)장은 멈춰 있어요.")
        }
    }

    /// 3장보다 적으면 모자란 장수를 채우는 `사진 추가`(실선), 3장이면 넣지 않아도 되는 `한 장 더`(점선)다.
    private var addTile: some View {
        let needed = store.missing > 0
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                store.send(.addTapped)
            } label: {
                RoundedRectangle(cornerRadius: ChalNaRadius.sm, style: .continuous)
                    .strokeBorder(needed ? ChalNaColor.borderStrong : ChalNaColor.border,
                                  style: needed ? StrokeStyle(lineWidth: 1.5) : StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .aspectRatio(PrintConfirmTile.aspect, contentMode: .fit)
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: "plus")
                                .font(ChalNaTypography.title)
                                .accessibilityHidden(true)
                            Text(needed ? LocalizedStringKey("사진 추가") : "한 장 더")
                                .font(ChalNaTypography.headline)
                        }
                        .foregroundStyle(ChalNaColor.textPrimary)
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(needed ? Text("사진 추가") : Text("한 장 더 넣기"))
            .accessibilityIdentifier("photoPick.add")
            Group {
                if needed {
                    Text("\(store.missing)장 더 골라 주세요")
                } else {
                    Text("넣지 않아도 돼요")
                }
            }
            .font(ChalNaTypography.caption)
            .foregroundStyle(needed ? ChalNaColor.textPrimary : ChalNaColor.textSecondary)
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
            ChalNaSkeleton(radius: ChalNaRadius.sm)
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
            Text("멈춰 있어요")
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

/// 영상을 자르지 않고 칸 안에 전체가 보이게 소리 없이 반복 재생한다. 확인 화면의 쌍 영상과 완성 알림의 결과 영상이 쓴다.
struct PrintLoopPlayer: UIViewRepresentable {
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

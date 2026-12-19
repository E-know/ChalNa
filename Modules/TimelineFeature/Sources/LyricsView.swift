import ComposableArchitecture
import DesignSystem
import Models
import SwiftUI

struct LyricsView: View {
    @Bindable var store: StoreOf<LyricsFeature>
    let filmDuration: TimeInterval
    @Environment(\.dismiss) private var dismiss
    @FocusState private var searching: Bool
    @FocusState private var editingStart: Bool
    @State private var selection: TextSelection?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let track = store.track {
                    settings(track)
                } else {
                    search
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
        .scrollDismissesKeyboard(.interactively)
        .font(ChalNaTypography.body)
        .foregroundStyle(ChalNaColor.textPrimary)
        .chalNaScreen()
        .navigationTitle("가사")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("취소") { dismiss() }
                    .accessibilityIdentifier("lyrics.cancel")
            }
            if store.track != nil {
                ToolbarItem(placement: .confirmationAction) {
                    Button("적용") { store.send(.applyTapped) }
                        .disabled(store.draft == nil)
                        .accessibilityIdentifier("lyrics.apply")
                }
            }
        }
    }

    @ViewBuilder private var search: some View {
        HStack(spacing: 8) {
            TextField("곡명 또는 가수", text: $store.query.sending(\.queryChanged))
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .focused($searching)
                .submitLabel(.search)
                .onSubmit(submit)
                .accessibilityIdentifier("lyrics.query")
            Button("검색", action: submit)
                .buttonStyle(.chalNa(.primary, size: .md))
                .fixedSize()
                .disabled(!store.canSearch)
                .accessibilityIdentifier("lyrics.search")
        }
        switch store.search {
        case .idle:
            Text("LRCLIB에서 가사만 가져와요. 음악은 추가되지 않아요.")
                .font(ChalNaTypography.label)
                .foregroundStyle(ChalNaColor.textSecondary)
        case .loading:
            VStack(spacing: 0) {
                ForEach(0..<3) { index in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 8) {
                            ChalNaSkeleton().frame(maxWidth: index == 1 ? 112 : 156).frame(height: 16)
                            ChalNaSkeleton().frame(maxWidth: index == 1 ? 184 : 124).frame(height: 12)
                        }
                        Spacer()
                        ChalNaSkeleton().frame(width: 40, height: 12)
                    }
                    .padding(.vertical, 14)
                    Divider()
                }
            }
            .chalNaLoading()
        case .limited:
            Text("잠시 후 다시 검색해 주세요.")
        case .failed:
            Text("가사를 불러오지 못했어요. 네트워크 연결을 확인하고 다시 시도해 주세요.")
        case let .results(tracks):
            if tracks.isEmpty {
                Text("시간 정보가 있는 가사를 찾지 못했어요. 다른 곡명이나 가수로 검색해 보세요.")
            } else {
                VStack(spacing: 0) {
                    ForEach(tracks) { track in
                        Button { store.send(.selected(track)) } label: {
                            trackRow(track).padding(.vertical, 14).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("lyrics.track.\(track.id)")
                        Divider()
                    }
                }
            }
        }
    }

    private func submit() {
        searching = false
        store.send(.searchTapped)
    }

    private func trackRow(_ track: LyricsTrack) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: track.title).font(ChalNaTypography.headline)
                Text(verbatim: [track.artist, track.album].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(ChalNaTypography.label)
                    .foregroundStyle(ChalNaColor.textSecondary)
            }
            .multilineTextAlignment(.leading)
            Spacer()
            Text(verbatim: chalNaClock(track.duration))
                .font(ChalNaTypography.caption)
                .monospacedDigit()
                .foregroundStyle(ChalNaColor.textSecondary)
                .fixedSize()
        }
    }

    @ViewBuilder private func settings(_ track: LyricsTrack) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            trackRow(track)
            Button("다른 곡 선택") { store.send(.selected(nil)) }
                .font(ChalNaTypography.label)
                .foregroundStyle(ChalNaColor.accent)
        }
        Divider()
        HStack {
            Text("곡 시작 지점(초)").accessibilityHidden(true)
            Spacer()
            TextField("0", text: $store.start.sending(\.startChanged), selection: $selection)
                .keyboardType(.decimalPad)
                .textFieldStyle(.roundedBorder)
                .focused($editingStart)
                .onChange(of: editingStart) { _, focused in
                    if focused { selection = TextSelection(range: store.start.startIndex..<store.start.endIndex) }
                }
                .monospacedDigit()
                .frame(width: 108)
                .accessibilityLabel("곡 시작 지점(초)")
                .accessibilityIdentifier("lyrics.start")
        }
        if let draft = store.draft {
            let end = min(track.duration, draft.startSeconds + filmDuration)
            LabeledContent("가사 구간") {
                Text(verbatim: "\(chalNaClock(draft.startSeconds)) – \(chalNaClock(end))")
                    .monospacedDigit()
            }
            .font(ChalNaTypography.label)
            ChalNaCard(padding: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    if let text = draft.firstText(during: filmDuration) {
                        Text("영상에 나오는 첫 가사")
                            .font(ChalNaTypography.caption)
                            .foregroundStyle(ChalNaColor.textSecondary)
                        Text(verbatim: text).font(ChalNaTypography.headline)
                    } else {
                        Text("이 구간에는 가사가 없어요. 시작 지점을 바꿔 보세요.")
                    }
                }
                .padding(16)
            }
        } else {
            Text("0 이상, 곡 길이 미만의 초를 입력해 주세요. 소수점 아래 세 자리까지 가능해요.")
                .font(ChalNaTypography.label)
                .foregroundStyle(ChalNaColor.danger)
        }
        if store.canRemove {
            Button("가사 삭제") { store.send(.removeTapped) }
                .buttonStyle(.chalNa(.ghost, fillWidth: true, destructive: true))
                .accessibilityIdentifier("lyrics.remove")
        }
    }
}

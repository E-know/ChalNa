import FilmStillFeature
import SwiftUI
import ComposableArchitecture
import AppCore
import DesignSystem

public struct HomeView: View {
    @Environment(AppLanguageStore.self) private var languageStore
    @State private var pickingPhotos = false
    @State private var waitingForStudio = false
    @Dependency(\.exportQuotaClient) private var quota
    private var films: [ArchivedFilm] { store.films }
    let store: StoreOf<HomeFeature>

    public init(store: StoreOf<HomeFeature> = Store(initialState: HomeFeature.State()) { HomeFeature() }) {
        self.store = store
    }

    public var body: some View {
        GeometryReader { proxy in
            let split = ChalNaLayout.isSplit(proxy.size) && !films.isEmpty
            VStack(alignment: .leading, spacing: 16) {
                header
                if store.readFailed && !films.isEmpty { retryLoad }
                if let latest = films.first {
                    if split {
                        HStack(alignment: .top, spacing: 32) {
                            coverButton(latest)
                                .frame(width: max(1, (proxy.size.width - 80) * 0.51))
                                .frame(maxHeight: .infinity)
                            VStack(spacing: 12) {
                                ScrollView {
                                    LazyVStack(alignment: .leading, spacing: Self.rowGap) {
                                        featuredInfo(latest)
                                        archive(sectionGap: 32)
                                        livePhotoGuideRow.padding(.top, 32 - Self.rowGap)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                primaryAction
                            }
                        }
                    } else {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: Self.rowGap) {
                                coverButton(latest)
                                    .frame(height: max(0, min((proxy.size.width - 48) * 0.78, proxy.size.height * 0.40)))
                                featuredInfo(latest).padding(.top, 16 - Self.rowGap)
                                archive(sectionGap: 16)
                                livePhotoGuideRow.padding(.top, 16 - Self.rowGap)
                            }
                            .padding(.bottom, 8)
                        }
                    }
                } else if store.readFailed {
                    retryLoad.frame(maxHeight: .infinity, alignment: .topLeading)
                } else if store.isLoading {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    emptyLibrary
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !split {
                    primaryAction.padding(.horizontal, 24).padding(.vertical, 8)
                        .background(ChalNaColor.bg)
                }
            }
        }
        .chalNaScreen()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("설정", systemImage: "gearshape") {
                    waitingForStudio = false
                    store.send(.settingsButtonTapped)
                }
                    .accessibilityIdentifier("home.settings")
            }
        }
        .modifier(PhotoPrintPresentation(picking: $pickingPhotos))
        .modifier(LivePhotoGuidePresentation(isPresented: Binding(
            get: { store.showsLivePhotoGuide },
            set: { store.send(.livePhotoGuidePresented($0)) }
        )))
        .onAppear { store.send(.onAppear) }
        .task { await store.send(.task).finish() }
        .onDisappear {
            waitingForStudio = false
            store.send(.disappeared)
        }
        .onChange(of: pickingPhotos) { _, picking in
            if picking { waitingForStudio = false }
        }
        .onChange(of: StudioStore.shared.checkingFirstEntitlement) { _, checking in
            if !checking { finishWaitingForAccess() }
        }
        .task(id: waitingForStudio) {
            guard waitingForStudio else { return }
            do { try await Task.sleep(for: .milliseconds(800)) } catch { return }
            finishWaitingForAccess()
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("필름 보관함")
                .font(ChalNaTypography.display)
                .foregroundStyle(ChalNaColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if !films.isEmpty {
                Text("\(films.count)편")
                    .font(ChalNaTypography.label)
                    .foregroundStyle(ChalNaColor.textSecondary)
            }
        }
    }

    private var retryLoad: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("필름 보관함을 불러오지 못했어요.").font(ChalNaTypography.headline)
            Button("다시 시도") { store.send(.retryTapped) }
                .buttonStyle(.chalNa(.secondary, size: .md))
        }
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyLibrary: some View {
        ScrollView {
            VStack(spacing: 16) {
                ChalNaEmptyState(icon: .film, title: "아직 완성한 필름이 없어요",
                                 message: "사진과 동영상으로 필름을 만들거나\n사진을 한 장에서 세 장까지 인화해 보세요.")
                livePhotoGuideRow.frame(maxWidth: 420)
                if !languageStore.isKoreanUI {
                    Text("'찰나'는 아주 짧은 순간이라는 뜻이에요.")
                        .font(ChalNaTypography.label)
                        .foregroundStyle(ChalNaColor.textSecondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 48)
        }
    }

    /// Live Photo 찍는 법 안내를 연다. 빈 보관함에서는 안내 문구 아래, 필름이 있으면 목록 맨 아래에 둔다.
    private var livePhotoGuideRow: some View {
        LivePhotoGuideRow {
            waitingForStudio = false
            store.send(.livePhotoGuideTapped)
        }
    }

    private func coverButton(_ film: ArchivedFilm) -> some View {
        Button {
            waitingForStudio = false
            store.send(.filmTapped(filmID: film.id))
        } label: {
            cover(film)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: "\(film.title), \(film.metaLabel)"))
        .accessibilityIdentifier("home.latestFilm")
    }

    private func featuredInfo(_ film: ArchivedFilm) -> some View {
        Button {
            waitingForStudio = false
            store.send(.filmTapped(filmID: film.id))
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 8) {
                    Text("최근 완성한 필름")
                        .font(ChalNaTypography.label).foregroundStyle(ChalNaColor.accent)
                    Text(verbatim: film.title)
                        .font(ChalNaTypography.screenTitle).foregroundStyle(ChalNaColor.textPrimary)
                    Text(verbatim: film.metaLabel)
                        .font(ChalNaTypography.caption).foregroundStyle(ChalNaColor.textSecondary)
                }
                Spacer(minLength: 0)
                ChalNaIcon(.chevronRight, size: 16)
                    .foregroundStyle(ChalNaColor.textPrimary)
                    .frame(width: 44, height: 44)
                    .background(ChalNaColor.surface, in: Circle())
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: "\(film.title), \(film.metaLabel)"))
    }

    /// 줄 사이 간격. 구역 사이(16 또는 32)는 줄마다 위쪽 여백으로 더한다.
    private static let rowGap: CGFloat = 12

    /// 이전 필름 줄들. 감싸는 스택 없이 줄을 그대로 내놓아 스크롤 뷰 바로 아래의 `LazyVStack` 하나에 놓는다.
    /// `VStack` 안에 `LazyVStack`을 따로 두면 그 높이가 어림값으로 남는다 — 필름 12편에서 목록 끝까지 내리면
    /// 마지막 필름 자리에 다음 줄(촬영 안내)이 놓였다가, 화면이 다시 그려질 때 아래로 밀려났다(실측).
    @ViewBuilder
    private func archive(sectionGap: CGFloat) -> some View {
        if films.count > 1 {
            Divider().padding(.top, sectionGap - Self.rowGap)
            Text("이전 필름")
                .font(ChalNaTypography.headline)
                .foregroundStyle(ChalNaColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
            ForEach(films.dropFirst(), id: \.id) { film in
                Button {
                    waitingForStudio = false
                    store.send(.filmTapped(filmID: film.id))
                } label: {
                    HStack(spacing: 14) {
                        cover(film).frame(width: 76, height: 76)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: film.title).font(ChalNaTypography.headline)
                                .foregroundStyle(ChalNaColor.textPrimary)
                            Text(verbatim: film.metaLabel).font(ChalNaTypography.caption)
                                .foregroundStyle(ChalNaColor.textSecondary)
                        }
                        Spacer(minLength: 0)
                        ChalNaIcon(.chevronRight, size: 13).foregroundStyle(ChalNaColor.textSecondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: "\(film.title), \(film.metaLabel)"))
            }
        }
    }

    private func cover(_ film: ArchivedFilm) -> some View {
        Rectangle().fill(ChalNaColor.surface)
            .overlay {
                if let data = film.thumbnailData, let image = UIImage(data: data) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    ChalNaIcon(.film, size: 24).foregroundStyle(ChalNaColor.textSecondary)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: ChalNaRadius.xxs))
    }

    private var primaryAction: some View {
        // 두 버튼은 같은 너비다. 글자를 줄여도 한 줄에 들어가지 않으면 주 행동인 새 필름 만들기를 위로 쌓는다.
        HomeActionRow(spacing: 8) {
            PhotoPrintButton { pickingPhotos = true }
            makeFilmButton
        }
    }

    private func finishWaitingForAccess() {
        guard waitingForStudio else { return }
        waitingForStudio = false
        store.send(.newVlogButtonTapped)
    }

    private var makeFilmButton: some View {
        Button {
            guard !waitingForStudio else { return }
            if StudioStore.shared.checkingFirstEntitlement, case .blocked = quota.checkExport() {
                waitingForStudio = true
            } else {
                store.send(.newVlogButtonTapped)
            }
        } label: {
            HStack {
                ChalNaIcon(.plus, size: 16)
                Text(films.isEmpty ? "첫 필름 만들기" : "새 필름 만들기")
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
        }
        .buttonStyle(.chalNa(.primary, size: .lg, fillWidth: true))
        .accessibilityIdentifier("home.newFilm")
    }
}

/// 버튼 둘을 같은 너비로 한 줄에 놓는다. 버튼마다 자연 너비의 `shrink` 배까지는 글자를 줄여(버튼의
/// `minimumScaleFactor`) 한 줄에 두고, 그보다 좁으면 둘째 버튼을 위로 올려 위아래로 쌓는다.
/// `ViewThatFits`는 자연 너비로만 견줘서 이름이 긴 언어나 펼친 화면의 좁은 열에서 너무 일찍 쌓였다.
private struct HomeActionRow: Layout {
    var spacing: CGFloat
    /// 버튼 안 글자가 0.72~0.74배까지 줄어드는 것을 버튼 전체 너비(여백·아이콘 포함)로 옮긴 값.
    var shrink: CGFloat = 0.8

    private func fitsRow(width: CGFloat, subviews: Subviews) -> Bool {
        guard subviews.count > 1 else { return true }
        let natural = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        return natural * shrink <= columnWidth(width, count: subviews.count)
    }

    private func columnWidth(_ width: CGFloat, count: Int) -> CGFloat {
        max(0, (width - spacing * CGFloat(count - 1)) / CGFloat(count))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let natural = subviews.map { $0.sizeThatFits(.unspecified) }
        let width = proposal.width ?? (natural.map(\.width).max() ?? 0) * CGFloat(subviews.count)
            + spacing * CGFloat(max(0, subviews.count - 1))
        if fitsRow(width: width, subviews: subviews) {
            let column = ProposedViewSize(width: columnWidth(width, count: subviews.count), height: nil)
            return CGSize(width: width, height: subviews.map { $0.sizeThatFits(column).height }.max() ?? 0)
        }
        let row = ProposedViewSize(width: width, height: nil)
        let heights = subviews.map { $0.sizeThatFits(row).height }
        return CGSize(width: width, height: heights.reduce(0, +) + spacing * CGFloat(max(0, subviews.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        if fitsRow(width: bounds.width, subviews: subviews) {
            let column = columnWidth(bounds.width, count: subviews.count)
            for (index, subview) in subviews.enumerated() {
                subview.place(at: CGPoint(x: bounds.minX + CGFloat(index) * (column + spacing), y: bounds.minY),
                              proposal: ProposedViewSize(width: column, height: bounds.height))
            }
            return
        }
        var y = bounds.minY
        for subview in subviews.reversed() {
            let size = subview.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            subview.place(at: CGPoint(x: bounds.minX, y: y), proposal: ProposedViewSize(width: bounds.width, height: size.height))
            y += size.height + spacing
        }
    }
}

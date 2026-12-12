import SwiftUI
import ComposableArchitecture
import AppCore
import DesignSystem
import Models

public struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var preferredCompactColumn = NavigationSplitViewColumn.sidebar
    @Bindable var store: StoreOf<SettingsFeature>

    @State private var showsStudio = false
    @Dependency(\.exportQuotaClient) private var quota
    private let cover: Data?

    public init(store: StoreOf<SettingsFeature>, cover: Data? = nil) {
        self.store = store
        self.cover = cover
    }

    public var body: some View {
        NavigationSplitView(preferredCompactColumn: $preferredCompactColumn) {
            List(selection: $store.selectedSection.sending(\.sectionSelected)) {
                studioEntry
                menuLink(.filmStorage, title: "영상 저장 위치", subtitle: "완성한 영상을 저장할 곳을 선택하세요")
                    .accessibilityIdentifier("settings.filmStorage")
                menuLink(.language, title: "언어", subtitle: "앱 표시 언어를 선택하세요")
                    .accessibilityIdentifier("settings.language")
                menuLink(.support, title: "문의·신고", subtitle: "불편한 점이나 제안을 보내주세요")
                    .accessibilityIdentifier("settings.support")
                outputResolutionPicker
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .chalNaScreen()
            .navigationTitle("설정")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기", systemImage: "xmark") { dismiss() }
                        .accessibilityIdentifier("settings.close")
                }
            }
        } detail: {
            switch store.selectedSection {
            case .filmStorage:
                filmStorageDetail
            case .language:
                LanguageView(store: store.scope(state: \.language, action: \.language))
            case .support:
                SupportView(store: store.scope(state: \.support, action: \.support))
            case nil:
                Text("설정 항목을 선택하세요")
                    .font(ChalNaTypography.body)
                    .foregroundStyle(ChalNaColor.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .chalNaScreen()
            }
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of: store.selectedSection) { _, section in
            preferredCompactColumn = section == nil ? .sidebar : .detail
        }
        .onAppear { store.send(.onAppear) }
        .sheet(isPresented: $showsStudio) {
            StudioView(cover: cover)
        }
    }

    private var studioEntry: some View {
        let studio = StudioStore.shared
        let mayBuy = studio.canPurchase && !quota.isPromotionActive()
        return Button { showsStudio = true } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("찰나 스튜디오")
                        .font(ChalNaTypography.body)
                        .foregroundStyle(ChalNaColor.textPrimary)
                    Group {
                        if studio.isPurchased {
                            Text("스튜디오 이용 중")
                        } else if studio.pending {
                            Text("승인을 기다리고 있어요")
                        } else if mayBuy {
                            Text("영상 제작 횟수 제한 해제 · 구입 복원")
                        } else {
                            Text("구입 복원")
                        }
                    }
                    .font(ChalNaTypography.label)
                    .foregroundStyle(ChalNaColor.textSecondary)
                }
                Spacer()
                ChalNaIcon(.chevronRight, size: 14)
                    .foregroundStyle(ChalNaColor.textSecondary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 8)
            .frame(minHeight: 56, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings.studio")
        .listRowBackground(ChalNaColor.bg)
        .listRowSeparatorTint(ChalNaColor.border)
    }

    private var outputResolutionPicker: some View {
        Picker(selection: $store.outputResolution.sending(\.outputResolutionSelected)) {
            ForEach(FilmOutputResolution.allCases, id: \.self) { resolution in
                Text(verbatim: resolution.title).tag(resolution)
            }
        } label: {
            Text("영상 해상도")
                .font(ChalNaTypography.body)
                .foregroundStyle(ChalNaColor.textPrimary)
        }
        .pickerStyle(.menu)
        .tint(ChalNaColor.accent)
        .frame(minHeight: 56)
        .listRowBackground(ChalNaColor.bg)
        .listRowSeparatorTint(ChalNaColor.border)
        .accessibilityHint(Text("내보낼 영상의 해상도를 선택하세요"))
        .accessibilityIdentifier("settings.filmOutputResolution")
    }

    private var filmStorageDetail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                storageOption(.photosOnly, title: String(localized: "사진 앱에만 저장",
                                                             bundle: AppLocalization.bundle, locale: AppLocalization.locale))
                ChalNaListDivider()
                storageOption(.appAndPhotos, title: String(localized: "이 앱과 사진 앱에 저장",
                                                             bundle: AppLocalization.bundle, locale: AppLocalization.locale))
                Text("앞으로 내보내는 영상에 적용돼요.")
                    .font(ChalNaTypography.label)
                    .foregroundStyle(ChalNaColor.textSecondary)
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
            }
            .frame(maxWidth: 620)
            .padding(.horizontal, 24)
            .padding(.top, 16)
            .padding(.bottom, 32)
        }
        .chalNaScreen()
        .navigationTitle("영상 저장 위치")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func storageOption(_ mode: FilmStorageMode, title: String) -> some View {
        ChalNaListRow.check(verbatimTitle: title, isChecked: store.filmStorageMode == mode) {
            store.send(.filmStorageModeSelected(mode))
        }
        .accessibilityIdentifier("settings.filmStorage.\(mode.rawValue)")
    }

    private func menuLink(_ section: SettingsFeature.Section, title: LocalizedStringKey,
                          subtitle: LocalizedStringKey) -> some View {
        NavigationLink(value: section) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(ChalNaTypography.body)
                    .foregroundStyle(ChalNaColor.textPrimary)
                Text(subtitle)
                    .font(ChalNaTypography.label)
                    .foregroundStyle(ChalNaColor.textSecondary)
            }
            .padding(.vertical, 8)
            .frame(minHeight: 56, alignment: .leading)
        }
        .tag(section)
        .listRowBackground(store.selectedSection == section ? ChalNaColor.selection : ChalNaColor.bg)
        .listRowSeparatorTint(ChalNaColor.border)
    }
}

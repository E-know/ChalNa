import ComposableArchitecture
import CoreTransferable
import DesignSystem
import SwiftUI
import UniformTypeIdentifiers

public struct FilmStillView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    // 탐색 중에는 마지막 사진을 남기되 새 장면을 렌더링할 때까지 공유와 저장은 잠근다.
    @State private var previewImage: UIImage?
    @State private var showsStyles = false
    @State private var store: StoreOf<FilmStillFeature>

    public init(url: URL, title: String = "") {
        _store = State(initialValue: Store(initialState: FilmStillFeature.State(url: url, title: title)) {
            FilmStillFeature()
        })
    }

    public var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let size = proxy.size
                if store.loadFailed && store.duration <= 0 {
                    failure
                } else if store.duration <= 0 {
                    ProgressView("장면을 불러오는 중이에요")
                        .font(ChalNaTypography.label)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if ChalNaLayout.isSplit(size) {
                    HStack(spacing: 24) {
                        preview(height: size.height - 24)
                        ScrollView {
                            VStack(spacing: 16) {
                                formats
                                controls
                            }
                            .padding(.vertical, 12)
                        }
                        .frame(width: size.width * 0.45)
                    }
                    .padding(.horizontal, 24)
                } else {
                    ScrollView {
                        VStack(spacing: 16) {
                            formats
                            preview(height: min((size.width - 48) * 1.25, max(220, size.height - (store.mode != .single ? 410 : 378))))
                            controls
                        }
                        .padding(.horizontal, 24)
                        .padding(.vertical, 10)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
            .foregroundStyle(ChalNaColor.textPrimary)
            .chalNaScreen()
            .navigationTitle("사진 만들기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if store.duration > 0 {
                    ToolbarItem(placement: .principal) { modeSelector }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("내 사진 스타일", systemImage: store.savedStyle == nil ? "bookmark" : "bookmark.fill") {
                            store.send(.refreshStyle)
                            showsStyles = true
                        }
                        .tint(ChalNaColor.textPrimary)
                        .disabled(isSaving)
                        .accessibilityIdentifier("filmStill.style")
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기", systemImage: "xmark") {
                        store.send(.cancelTapped)
                        dismiss()
                    }
                    .disabled(isSaving)
                    .accessibilityIdentifier("filmStill.close")
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .sheet(isPresented: $showsStyles) { PrintStyleSheet(store: store) }
        .interactiveDismissDisabled(isSaving)
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: store.mode) { _, _ in previewImage = store.jpeg.flatMap { UIImage(data: $0) } }
        .onChange(of: store.format) { _, _ in previewImage = store.jpeg.flatMap { UIImage(data: $0) } }
        .onChange(of: store.jpeg, initial: true) { _, data in
            if let data { previewImage = UIImage(data: data) }
        }
        .task { await store.send(.task).finish() }
    }

    private var isSaving: Bool { store.saveStatus == .saving }

    private var modeSelector: some View {
        HStack(spacing: 2) {
            modeButton(.single, title: "한 컷", id: "single", action: .stripModeChanged(false))
            modeButton(.strip, title: "세 컷", id: "strip", action: .stripModeChanged(true))
            modeButton(.series, title: "세 장 따로", id: "series", action: .seriesModeChanged(true))
        }
        .padding(3)
        .frame(minWidth: 218, idealWidth: 258, maxWidth: 258)
        .background(ChalNaColor.surface, in: RoundedRectangle(cornerRadius: ChalNaRadius.sm))
        .disabled(isSaving)
    }

    private func modeButton(_ mode: FilmStillFeature.Mode, title: LocalizedStringKey,
                            id: String, action: FilmStillFeature.Action) -> some View {
        let selected = store.mode == mode
        return Button { store.send(action) } label: {
            Text(title)
                .font(ChalNaTypography.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.68)
                .foregroundStyle(selected ? ChalNaColor.textPrimary : ChalNaColor.textSecondary)
                .padding(.horizontal, 6)
                .frame(minWidth: 60, idealWidth: 82, maxWidth: .infinity, minHeight: 38)
                .background(selected ? ChalNaColor.surfaceRaised : .clear,
                            in: RoundedRectangle(cornerRadius: ChalNaRadius.xs))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("filmStill.\(id)")
    }

    private var formats: some View {
        HStack(spacing: 2) {
            ForEach(FilmStillFormat.allCases, id: \.self) { format in
                let selected = store.format == format
                Button { store.send(.formatSelected(format)) } label: {
                    Text(format == .story ? LocalizedStringKey("스토리 9:16") : "피드 4:5")
                        .font(ChalNaTypography.headline)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(selected ? ChalNaColor.onAccent : ChalNaColor.textSecondary)
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(selected ? ChalNaColor.accentFill : .clear,
                                    in: RoundedRectangle(cornerRadius: ChalNaRadius.xs))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("filmStill.\(format.rawValue)")
            }
        }
        .padding(3)
        .background(ChalNaColor.surface, in: RoundedRectangle(cornerRadius: ChalNaRadius.sm))
        .disabled(isSaving)
    }

    private func preview(height: CGFloat) -> some View {
        ZStack {
            if store.loadFailed {
                VStack(spacing: 12) {
                    Text("다른 장면을 선택하거나 다시 시도해 주세요.")
                        .font(ChalNaTypography.body)
                        .multilineTextAlignment(.center)
                    Button("다시 시도") { store.send(.retryTapped) }
                        .buttonStyle(.chalNa(.secondary, size: .md))
                }
            } else if store.isSeries {
                FilmSeriesPreview(store: store, image: previewImage)
            } else if store.isStrip {
                ZStack {
                    if let image = previewImage {
                        Image(uiImage: image).resizable().scaledToFit().accessibilityHidden(true)
                    }
                    if !store.isGrading && !store.isDesigningCover {
                        FilmStripOverlay(store: store)
                            .disabled(isSaving)
                    }
                }
                .aspectRatio(CGFloat(store.format.width) / CGFloat(store.format.height), contentMode: .fit)
            } else if let image = previewImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: ChalNaRadius.xs))
                    .accessibilityLabel("선택한 장면")
                    .accessibilityIdentifier("filmStill.preview")
            }
            if store.isRendering && (previewImage == nil || !store.isStrip) {
                ProgressView()
                    .padding(12)
                    .background(ChalNaColor.bg, in: Circle())
                    .accessibilityLabel("사진 만드는 중")
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: max(1, height))
    }

    private var controls: some View {
        VStack(spacing: 12) {
            StillTools(store: store)
                .disabled(isSaving)
            if store.isDesigningCover {
                PrintCoverControls(store: store)
                    .disabled(isSaving)
                if store.saveStatus != .idle { status.font(ChalNaTypography.label) }
            } else if store.isGrading {
                FilmPrintControls(store: store)
                    .disabled(isSaving)
                if store.saveStatus != .idle {
                    status.font(ChalNaTypography.label)
                } else if store.mode != .single {
                    Text("세 컷에 같은 색감을 적용해요")
                        .font(ChalNaTypography.label)
                        .foregroundStyle(ChalNaColor.textSecondary)
                }
            } else {
                sceneControls
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { actionButtons }
                VStack(spacing: 8) { actionButtons }
            }
        }
    }

    @ViewBuilder private var sceneControls: some View {
        if store.isSeries {
            Text("순서대로 한 장씩 따로 저장해요")
                .font(ChalNaTypography.label)
                .foregroundStyle(ChalNaColor.textSecondary)
                .multilineTextAlignment(.center)
        } else if store.isStrip {
            Text("위아래로 밀어 구도를 바꿔 보세요")
                .font(ChalNaTypography.label)
                .foregroundStyle(ChalNaColor.textSecondary)
                .multilineTextAlignment(.center)
                .accessibilityHidden(true)
        }
        StillScrubber(seconds: store.activeSeconds, duration: store.duration, thumbnails: store.thumbnails,
                      stripIndex: store.mode == .single ? nil : store.selectedIndex) {
            store.send(.seek($0))
        }
        .disabled(isSaving)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                status
                if store.isStrip && store.cover.paper == .none { Spacer(minLength: 0); papers }
            }
            VStack(spacing: 6) {
                status
                if store.isStrip && store.cover.paper == .none { papers }
            }
        }
        .font(ChalNaTypography.label)
        .foregroundStyle(ChalNaColor.textSecondary)
        .multilineTextAlignment(.center)
        .frame(minHeight: 24)
    }

    private var papers: some View {
        HStack(spacing: 4) {
            ForEach(FilmStripPaper.allCases, id: \.self) { paper in
                let selected = store.strip?.paper == paper
                Button { store.send(.paperChanged(paper)) } label: {
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: ChalNaRadius.xxs)
                            .fill(paper.color)
                            .overlay(RoundedRectangle(cornerRadius: ChalNaRadius.xxs).stroke(ChalNaColor.border))
                            .frame(width: 18, height: 18)
                        Text(paper == .light ? LocalizedStringKey("흰색") : "검정")
                            .foregroundStyle(selected ? ChalNaColor.accent : ChalNaColor.textPrimary)
                    }
                    .padding(.horizontal, 10)
                    .frame(minWidth: 78, minHeight: 44)
                    .background(selected ? ChalNaColor.selection : .clear,
                                in: RoundedRectangle(cornerRadius: ChalNaRadius.sm))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("filmStill.paper.\(paper.rawValue)")
            }
        }
        .disabled(isSaving)
    }

    @ViewBuilder private var actionButtons: some View {
        Group {
            if store.isSeries, store.seriesJPEGs.count == 3, !store.isRendering {
                ShareLink(items: SharedStill.numbered(store.seriesJPEGs)) { item in
                    SharePreview(item.filename, image: Image(uiImage: UIImage(data: item.data) ?? UIImage()))
                } label: {
                    Text("세 장 공유").frame(maxWidth: .infinity)
                }
            } else if !store.isSeries, let jpeg = store.jpeg, let image = previewImage, !store.isRendering {
                ShareLink(item: SharedStill(data: jpeg),
                          preview: SharePreview("찰나", image: Image(uiImage: image))) {
                    Text("사진 공유").frame(maxWidth: .infinity)
                }
            } else {
                Button(store.isSeries ? LocalizedStringKey("세 장 공유") : "사진 공유") {}.disabled(true)
            }
        }
        .buttonStyle(.chalNa(.primary, size: .lg, fillWidth: true))
        .accessibilityIdentifier("filmStill.share")
        .disabled(isSaving)

        Button {
            store.send(.saveTapped)
        } label: {
            switch store.saveStatus {
            case .saving: ProgressView().accessibilityLabel("저장 중…")
            case .saved: Label("저장 완료", systemImage: "checkmark")
            case .failed: Text("다시 저장")
            default: Text(store.isSeries ? LocalizedStringKey("세 장 저장") : "사진 저장")
            }
        }
        .buttonStyle(.chalNa(.secondary, size: .lg, fillWidth: true))
        .accessibilityIdentifier("filmStill.save")
        .disabled(store.jpeg == nil || store.isRendering || isSaving || store.saveStatus == .saved)
    }

    @ViewBuilder private var status: some View {
        switch store.saveStatus {
        case .idle, .saving:
            HStack(spacing: 4) {
                Text(verbatim: "\(store.format.width) × \(store.format.height)")
                    .monospacedDigit()
                if store.isSeries { Text("· 3장") }
            }
        case .saved:
            Text(store.isSeries ? LocalizedStringKey("사진 앱에 세 장을 저장했어요") : "사진 앱에 저장했어요")
                .foregroundStyle(ChalNaColor.accent)
                .accessibilityIdentifier("filmStill.saved")
        case .denied:
            VStack(spacing: 0) {
                Text("사진 추가 권한이 필요해요")
                Button("설정 열기") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .buttonStyle(.chalNa(.ghost, size: .md))
            }
        case .failed:
            Text("사진을 저장하지 못했어요. 다시 시도해 주세요.")
                .foregroundStyle(ChalNaColor.danger)
        }
    }

    private var failure: some View {
        ContentUnavailableView {
            Label("장면을 불러올 수 없어요", systemImage: "photo")
                .font(ChalNaTypography.title)
        } description: {
            Text("필름을 재생할 수 있는지 확인해 주세요.")
        } actions: {
            Button("다시 시도") { store.send(.retryTapped) }
                .buttonStyle(.chalNa(.secondary))
        }
    }
}

/// 미리 본 JPEG와 같은 바이트를 공유한다. 전체 동영상과 임시 파일을 공유하지 않는다.
struct SharedStill: Transferable {
    let data: Data
    var filename: String = "ChalNa.jpg"

    static func numbered(_ images: [Data]) -> [Self] {
        images.enumerated().map { index, data in
            SharedStill(data: data, filename: "ChalNa-0\(index + 1).jpg")
        }
    }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .jpeg) { value in value.data }
            .suggestedFileName { $0.filename }
    }
}

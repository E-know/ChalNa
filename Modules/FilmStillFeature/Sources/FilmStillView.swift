import ComposableArchitecture
import CoreTransferable
import DesignSystem
import Models
import SwiftUI
import UniformTypeIdentifiers

public struct FilmStillView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    // 탐색 중에는 마지막 사진을 남기되 새 장면을 렌더링할 때까지 공유와 저장은 잠근다.
    @State private var previewImage: UIImage?
    @State private var showsStyles = false
    /// 열려 있는 `위치 조정` 화면. 연 순간의 사진·칸·구도를 담는다.
    @State private var adjustment: FilmStillFeature.PhotoAdjustment?
    @State private var store: StoreOf<FilmStillFeature>

    public init(url: URL, title: String = "") {
        _store = State(initialValue: Store(initialState: FilmStillFeature.State(url: url, title: title)) {
            FilmStillFeature()
        })
    }

    init(photos: PrintPhotoSet) {
        _store = State(initialValue: Store(initialState: FilmStillFeature.State(photos: photos)) {
            FilmStillFeature()
        })
    }

    public var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let size = proxy.size
                if store.loadFailed && !store.isReady {
                    failure
                } else if !store.isReady {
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
                            preview(height: min((size.width - 48) * 1.25, max(220, size.height - controlsHeight)))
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
            // 사진 선택기와 다른 층에 둔다. 한 뷰에 전체 화면 표시를 둘 겹치지 않는다.
            .fullScreenCover(item: $adjustment) { item in
                PrintPhotoAdjustView(adjustment: item) { store.send(.photoAdjusted(id: item.id, $0)) }
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
            .navigationTitle(store.photoCount > 0 ? LocalizedStringKey("라이브 포토카드") : "사진 만들기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if store.isReady {
                    ToolbarItem(placement: .principal) { modeSelector }
                }
                if store.isReady && !store.isPanorama {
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
        .fullScreenCover(isPresented: Binding(get: { store.picker != nil },
                                              set: { if !$0 { store.send(.pickerDismissed) } })) {
            // 교체는 한 장, 추가는 남은 장수만큼. 보관함을 지정하지 않아 읽기 권한을 묻지 않는다.
            PrintPhotoPicker(limit: store.picker?.limit ?? 1) { results in
                store.send(results.isEmpty ? .pickerDismissed : .photosPicked(results))
            }
            .ignoresSafeArea()
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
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

    private func openAdjustment() {
        adjustment = store.photoAdjustment
    }

    private var modeSelector: some View {
        HStack(spacing: 2) {
            if store.photoCount == 1 {
                modeButton(.single, title: "한 컷", id: "single", action: .panoramaChanged(false))
                modeButton(.panorama, title: "이어 보기", id: "panorama", action: .panoramaChanged(true))
            } else {
                modeButton(.single, title: "한 컷", id: "single", action: .stripModeChanged(false))
                modeButton(.strip, title: store.frameCount == 2 ? "두 컷" : "세 컷", id: "strip", action: .stripModeChanged(true))
                modeButton(.series, title: store.frameCount == 2 ? "두 장 따로" : "세 장 따로", id: "series", action: .seriesModeChanged(true))
            }
        }
        .padding(3)
        .frame(minWidth: store.photoCount == 1 ? 154 : 218, maxWidth: store.photoCount == 1 ? 206 : 258)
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

    @ViewBuilder private var formats: some View {
        if store.isPanorama {
            PanoramaCountPicker(store: store)
        } else {
            FilmAspectSelector(selection: store.format == .story ? .story : .feed, idPrefix: "filmStill") {
                store.send(.formatSelected($0 == .story ? .story : .feed))
            }
            .disabled(isSaving)
        }
    }

    private func preview(height: CGFloat) -> some View {
        ZStack {
            if store.loadFailed {
                VStack(spacing: 12) {
                    Text(store.photoCount > 0
                         ? LocalizedStringKey("다시 시도하거나 창을 닫고 사진을 다시 골라 주세요.")
                         : "다른 장면을 선택하거나 다시 시도해 주세요.")
                        .font(ChalNaTypography.body)
                        .multilineTextAlignment(.center)
                    Button("다시 시도") { store.send(.retryTapped) }
                        .buttonStyle(.chalNa(.secondary, size: .md))
                }
            } else if store.isPanorama {
                PanoramaPreview(store: store)
            } else if store.isSeries && store.photoCount == 0 {
                FilmSeriesPreview(store: store, image: previewImage)
            } else if store.isStrip {
                ZStack {
                    if let image = previewImage {
                        Image(uiImage: image).resizable().scaledToFit().accessibilityHidden(true)
                    }
                    if let page = store.motionPage { MotionPrintPlayer(page: page) }
                    if store.photos != nil {
                        // 칸 고르기·벌리기·밀기는 합본의 사진 탭에서만 한다.
                        if store.editor == .scene && store.isStrip {
                            PrintLayoutOverlay(store: store, open: openAdjustment)
                                .disabled(isSaving)
                        }
                    } else if !store.isGrading && !store.isDesigningCover {
                        FilmStripOverlay(store: store)
                            .disabled(isSaving)
                    }
                }
                .aspectRatio(CGFloat(store.format.width) / CGFloat(store.format.height), contentMode: .fit)
                .overlay(alignment: .topLeading) { MotionChip(store: store) }
            } else if let image = previewImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .overlay { if let page = store.motionPage { MotionPrintPlayer(page: page) } }
                    .clipShape(RoundedRectangle(cornerRadius: ChalNaRadius.xs))
                    // 구도 탭의 채우기에서는 미리보기를 눌러도 `위치 조정`이 열린다.
                    .onTapGesture { if store.isFraming && store.photoAdjustment != nil { openAdjustment() } }
                    .accessibilityLabel("선택한 장면")
                    .accessibilityIdentifier("filmStill.preview")
                    .overlay(alignment: .topLeading) { MotionChip(store: store) }
            }
            if store.isRendering && !store.isPanorama && (previewImage == nil || !store.isStrip) {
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

    private var controlsHeight: CGFloat {
        if store.isPanorama { return store.isGrading ? 424 : 360 }
        if store.photoCount > 0 {
            // 탭마다 실제 높이. 작은 화면에서도 저장·공유 버튼이 화면 안에 있게 미리보기를 줄인다.
            if store.isFraming { return store.photoCount > 1 ? 416 : 330 }
            if store.isLayoutEditing { return 430 }
            if store.isGrading { return store.photoCount > 1 ? 470 : 378 }
            if store.isDesigningCover { return store.photoCount > 1 && !store.isStrip ? 426 : (store.mode == .single ? 378 : 410) }
            return store.photoEditFailed ? 438 : 414
        }
        if store.isFraming { return store.photoCount > 1 ? 444 : 374 }
        if store.photoCount > 0, !store.isGrading, !store.isDesigningCover {
            return store.isSeries ? 356 : 312
        }
        return store.mode == .single ? 378 : 410
    }

    private var controls: some View {
        VStack(spacing: 12) {
            if store.isPanorama { PanoramaPagePicker(store: store) }
            StillTools(store: store)
                .disabled(isSaving)
            if !store.zoomPhotoNumbers.isEmpty {
                let numbers = store.zoomPhotoNumbers.map(String.init).joined(separator: "·")
                Text("\(numbers)번은 Live Photo 움직임이 없어 천천히 확대·축소돼요")
                    .font(ChalNaTypography.label)
                    .foregroundStyle(ChalNaColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("filmStill.zoomPhotos")
            }
            if store.photoCount > 1, !store.isStrip, store.isDesigningCover || store.isFraming {
                PhotoTray(store: store, editable: false)
            }
            if store.isFraming {
                PrintFramingControls(store: store, adjust: openAdjustment)
                    .disabled(isSaving)
                if showsStatus { status.font(ChalNaTypography.label) }
            } else if store.isLayoutEditing {
                PrintLayoutControls(store: store)
                if showsStatus { status.font(ChalNaTypography.label) }
            } else if store.isDesigningCover {
                PrintCoverControls(store: store)
                    .disabled(isSaving)
                if showsStatus { status.font(ChalNaTypography.label) }
            } else if store.isGrading {
                FilmPrintControls(store: store)
                    .disabled(isSaving)
                if showsStatus {
                    status.font(ChalNaTypography.label)
                } else if store.photoCount < 2, store.isSeries || store.isStrip {
                    Text(store.frameCount == 2 ? LocalizedStringKey("두 컷에 같은 색감을 적용해요") : "세 컷에 같은 색감을 적용해요")
                        .font(ChalNaTypography.label)
                        .foregroundStyle(ChalNaColor.textSecondary)
                }
            } else if store.isPanorama {
                Button("가운데 맞추기") { store.send(.panoramaPositionChanged(0.5)) }
                    .buttonStyle(.chalNa(.ghost, size: .md))
                    .accessibilityIdentifier("panorama.center")
                    .disabled(isSaving || store.panoramaPosition == 0.5)
                if store.saveStatus == .idle {
                    Text("왼쪽부터 한 장씩 나눠 저장해요")
                        .font(ChalNaTypography.label)
                        .foregroundStyle(ChalNaColor.textSecondary)
                        .multilineTextAlignment(.center)
                } else {
                    status.font(ChalNaTypography.label)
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

    /// 라이브 포토카드의 사진 탭. 사진 줄, 교체·빼기, 합본이면 고른 칸의 `위치 조정`.
    @ViewBuilder private var photoControls: some View {
        VStack(spacing: 8) {
            PhotoTray(store: store)
            if store.photoEditFailed {
                Text("사진을 불러오지 못했어요. 다른 사진을 골라 주세요.")
                    .font(ChalNaTypography.label)
                    .foregroundStyle(ChalNaColor.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("photoPrint.loadFailed")
            }
            // 한 줄에 다 들어가지 않으면(큰 글자의 영어 등) 교체·빼기 아래에 위치 조정을 둔다.
            // 버튼 글자가 단어 중간에서 줄바꿈되지 않게 한 줄 배치는 버튼을 제 크기로 잰다.
            // 따로 저장의 안내는 두 줄까지 줄어들므로 늘 한 줄에 둔다.
            if store.isStrip {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        photoEditButtons
                        Spacer(minLength: 8)
                        photoTrailing(fillWidth: false)
                    }
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            photoEditButtons
                            Spacer(minLength: 0)
                        }
                        photoTrailing(fillWidth: true)
                    }
                }
            } else {
                HStack(spacing: 8) {
                    photoEditButtons
                    Spacer(minLength: 8)
                    photoTrailing(fillWidth: false)
                }
            }
            status
                .font(ChalNaTypography.label)
                .foregroundStyle(ChalNaColor.textSecondary)
                .multilineTextAlignment(.center)
                .frame(minHeight: 24)
        }
    }

    @ViewBuilder private var photoEditButtons: some View {
        Button("교체") { store.send(.replaceTapped) }
            .buttonStyle(.chalNa(.secondary, size: .md))
            .fixedSize()
            .accessibilityIdentifier("photoPrint.replace")
            .disabled(!store.canEditPhotos)
        if store.photoCount > 1 {
            Button("빼기") { store.send(.removeTapped) }
                .buttonStyle(.chalNa(.secondary, size: .md))
                .fixedSize()
                .accessibilityIdentifier("photoPrint.remove")
                .disabled(!store.canEditPhotos)
        }
    }

    /// 합본은 고른 칸의 `위치 조정`(미리보기의 칸을 눌러도 열린다), 따로 저장은 안내.
    @ViewBuilder private func photoTrailing(fillWidth: Bool) -> some View {
        if store.isStrip {
            Button("위치 조정") { openAdjustment() }
                .buttonStyle(.chalNa(.secondary, size: .md, fillWidth: fillWidth))
                .fixedSize(horizontal: !fillWidth, vertical: false)
                .accessibilityHint(Text("칸 안에서 사진을 옮기고 키워요"))
                .accessibilityIdentifier("photoPrint.adjust")
                .disabled(isSaving || store.photoAdjustment == nil)
        } else if store.isSeries {
            Text("순서대로 한 장씩 따로 저장해요")
                .font(ChalNaTypography.label)
                .foregroundStyle(ChalNaColor.textSecondary)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        }
    }

    @ViewBuilder private var sceneControls: some View {
        if store.photos != nil {
            photoControls
        } else {
            filmSceneControls
        }
    }

    @ViewBuilder private var filmSceneControls: some View {
        if store.isSeries {
            Text("순서대로 한 장씩 따로 저장해요")
                .font(ChalNaTypography.label)
                .foregroundStyle(ChalNaColor.textSecondary)
                .multilineTextAlignment(.center)
        } else if store.isStrip {
            Text(store.photoCount > 0 ? LocalizedStringKey("사진을 밀어 구도를 바꿔 보세요") : "위아래로 밀어 구도를 바꿔 보세요")
                .font(ChalNaTypography.label)
                .foregroundStyle(ChalNaColor.textSecondary)
                .multilineTextAlignment(.center)
                .accessibilityHidden(true)
        }
        StillScrubber(seconds: store.activeSeconds, duration: store.duration, thumbnails: store.thumbnails,
                      stripIndex: store.mode == .single ? nil : store.selectedIndex,
                      window: store.motionWindow) {
            store.send(.seek($0))
        }
        .disabled(isSaving)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                status
                if store.isStrip && store.cover.paper == .none { Spacer(minLength: 0); PrintPaperChips(store: store).disabled(isSaving) }
            }
            VStack(spacing: 6) {
                status
                if store.isStrip && store.cover.paper == .none { PrintPaperChips(store: store).disabled(isSaving) }
            }
        }
        .font(ChalNaTypography.label)
        .foregroundStyle(ChalNaColor.textSecondary)
        .multilineTextAlignment(.center)
        .frame(minHeight: 24)
    }

    /// 편집 도구에서는 저장 결과가 있거나 움직임 상태를 알려야 할 때만 상태 줄을 보인다.
    private var showsStatus: Bool {
        store.saveStatus != .idle || store.isMotionOutput || store.motion.loadFailed
    }

    private var shareTitle: LocalizedStringKey {
        if store.isMotionOutput {
            guard store.outputCount > 1 else { return "영상 공유" }
            return store.outputCount == 2 ? "영상 2개 공유" : "영상 3개 공유"
        }
        guard store.outputCount > 1 else { return "사진 공유" }
        return store.outputCount == 2 ? "두 장 공유" : "세 장 공유"
    }

    private var saveTitle: LocalizedStringKey {
        if store.isMotionOutput {
            guard store.outputCount > 1 else { return "영상 저장" }
            return store.outputCount == 2 ? "영상 2개 저장" : "영상 3개 저장"
        }
        guard store.outputCount > 1 else { return "사진 저장" }
        return store.outputCount == 2 ? "두 장 저장" : "세 장 저장"
    }

    private var motionOutput: MotionPrintOutput? {
        guard store.isMotionOutput, !store.isRendering, !store.motion.isRendering,
              let output = store.motion.output, output.pages.count == store.outputCount else { return nil }
        return output
    }

    private var savedMessage: LocalizedStringKey {
        if store.isMotionOutput {
            guard store.outputCount > 1 else { return "사진 앱에 영상으로 저장했어요" }
            return store.outputCount == 2 ? "사진 앱에 영상 2개를 저장했어요" : "사진 앱에 영상 3개를 저장했어요"
        }
        if store.isPanorama { return "인스타그램에서 1번부터 선택해 주세요." }
        guard store.isSeries else { return "사진 앱에 저장했어요" }
        return store.frameCount == 2 ? "사진 앱에 두 장을 저장했어요" : "사진 앱에 세 장을 저장했어요"
    }

    @ViewBuilder private var actionButtons: some View {
        Group {
            if store.isMotionOutput {
                if let output = motionOutput, output.pages.count > 1 {
                    ShareLink(items: SharedMotion.items(output)) { item in
                        SharePreview(item.filename, image: Image(uiImage: UIImage(data: item.poster) ?? UIImage()))
                    } label: {
                        Text(shareTitle).frame(maxWidth: .infinity)
                    }
                } else if let output = motionOutput, let item = SharedMotion.items(output).first {
                    ShareLink(item: item, preview: SharePreview("찰나", image: Image(uiImage: UIImage(data: item.poster) ?? UIImage()))) {
                        Text(shareTitle).frame(maxWidth: .infinity)
                    }
                } else {
                    Button(shareTitle) {}.disabled(true)
                }
            } else if store.outputCount > 1, store.seriesJPEGs.count == store.outputCount, !store.isRendering {
                ShareLink(items: SharedStill.numbered(store.seriesJPEGs)) { item in
                    SharePreview(item.filename, image: Image(uiImage: UIImage(data: item.data) ?? UIImage()))
                } label: {
                    Text(shareTitle).frame(maxWidth: .infinity)
                }
            } else if store.outputCount == 1, let jpeg = store.jpeg, let image = previewImage, !store.isRendering {
                ShareLink(item: SharedStill(data: jpeg),
                          preview: SharePreview("찰나", image: Image(uiImage: image))) {
                    Text("사진 공유").frame(maxWidth: .infinity)
                }
            } else {
                Button(shareTitle) {}.disabled(true)
            }
        }
        .buttonStyle(.chalNa(.primary, size: .lg, fillWidth: true))
        .accessibilityIdentifier("filmStill.share")
        .disabled(isSaving || store.photoEdit != nil)

        Button {
            store.send(.saveTapped)
        } label: {
            switch store.saveStatus {
            case .saving: ProgressView().accessibilityLabel("저장 중…")
            case .saved: Label("저장 완료", systemImage: "checkmark")
            case .failed: Text("다시 저장")
            default: Text(saveTitle)
            }
        }
        .buttonStyle(.chalNa(.secondary, size: .lg, fillWidth: true))
        .accessibilityIdentifier("filmStill.save")
        .disabled(store.jpeg == nil || store.isRendering || isSaving || store.saveStatus == .saved
                  || store.photoEdit != nil || (store.isMotionOutput && motionOutput == nil))
    }

    @ViewBuilder private var status: some View {
        switch store.saveStatus {
        case .idle, .saving:
            let format: FilmStillFormat = store.isPanorama ? .feed : store.format
            if store.isMotionOutput, store.motion.output == nil {
                motionProgress
            } else if !store.isMotionOutput, store.motion.loadFailed {
                Text("영상을 만들지 못했어요. 다시 시도해 주세요.")
                    .foregroundStyle(ChalNaColor.danger)
            } else {
                HStack(spacing: 4) {
                    Text(verbatim: "\(format.width) × \(format.height)")
                        .monospacedDigit()
                    if store.outputCount > 1 { Text(store.outputCount == 2 ? LocalizedStringKey("· 2장") : "· 3장") }
                    if store.isMotionOutput, let page = store.motion.output?.pages.first {
                        Text("· \(Self.loopSeconds(page.periodSeconds))초 반복")
                    }
                }
            }
        case .saved:
            Text(savedMessage)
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
            Text(store.isMotionOutput ? LocalizedStringKey("영상을 저장하지 못했어요. 다시 시도해 주세요.")
                                      : "사진을 저장하지 못했어요. 다시 시도해 주세요.")
                .foregroundStyle(ChalNaColor.danger)
        }
    }

    @ViewBuilder private var motionProgress: some View {
        if store.motion.failed {
            VStack(spacing: 0) {
                Text("영상을 만들지 못했어요. 다시 시도해 주세요.")
                    .foregroundStyle(ChalNaColor.danger)
                Button("다시 시도") { store.send(.retryTapped) }
                    .buttonStyle(.chalNa(.ghost, size: .md))
                    .accessibilityIdentifier("filmStill.motionRetry")
            }
        } else if store.motion.isLoading {
            Text("움직임을 불러오는 중…")
        } else {
            HStack(spacing: 6) {
                Text("영상 만드는 중…")
                if store.motion.isRendering {
                    Text(store.motion.progress, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit()
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("filmStill.motionProgress")
        }
    }

    /// 정수 초는 `3`, 아니면 소수 첫째 자리(`2.6`)로 쓴다.
    static func loopSeconds(_ seconds: Double) -> String {
        let tenths = (seconds * 10).rounded()
        return tenths.truncatingRemainder(dividingBy: 10) == 0
            ? String(Int(tenths / 10)) : String(format: "%.1f", tenths / 10)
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

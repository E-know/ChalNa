import ComposableArchitecture
import DesignSystem
import SwiftUI
import UniformTypeIdentifiers

/// 라이브 포토카드의 사진 줄. 선택하고, 길게 눌러 끌어 순서를 바꾸고, 끝의 `+` 로 사진을 더한다.
/// 사진 탭이 아닌 곳에서는 선택만 한다(`editable == false`).
///
/// 순서 바꾸기는 시스템 끌어 놓기다. 길게 누르기 뒤 끌기를 이은 SwiftUI 제스처는 편집기 세로 스크롤 안에서
/// 손가락이 움직이자마자 취소됐다(실측: 끌기 쪽 값이 한 번도 오지 않음). 시스템 끌어 놓기는 스크롤과 함께 동작한다.
struct PhotoTray: View {
    let store: StoreOf<FilmStillFeature>
    var editable = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 끌기를 시작한 사진. 다음 끌기가 덮어쓰므로 사진 줄 밖에 놓아도 따로 비우지 않는다.
    @State private var dragging: UUID?
    /// 사진 줄 위에 있는 손가락의 가로 위치(첫 사진 왼쪽 끝 기준). 사진 줄을 벗어나면 비운다.
    @State private var hoverX: CGFloat?

    static let height: CGFloat = 62
    static let spacing: CGFloat = 10

    /// 끌고 있는 사진과 손가락 위치.
    private struct Drag: Equatable {
        let index: Int
        var center: CGFloat
    }

    private var widths: [CGFloat] { (store.photos?.aspects ?? []).map(Self.width(aspect:)) }

    /// 사진 줄 위에서 끌고 있을 때만 값이 있다.
    private var drag: Drag? {
        guard let dragging, let hoverX, let index = store.photoIDs.firstIndex(of: dragging),
              widths.indices.contains(index) else { return nil }
        return Drag(index: index, center: hoverX)
    }

    /// 사진 비율을 따르는 칸 너비. 세로 사진 48, 가로 사진 83.
    static func width(aspect: CGFloat) -> CGFloat {
        guard aspect.isFinite, aspect > 0 else { return 48 }
        return min(max((height * aspect).rounded(), 48), 83)
    }

    var body: some View {
        let ids = store.photoIDs
        let widths = self.widths
        // 사진은 최대 3장이라 가로 사진 셋(83×3 + 사이 20)도 가장 작은 아이폰 폭(327pt)에 들어간다.
        HStack(spacing: Self.spacing) {
            ForEach(Array(ids.enumerated()), id: \.element) { index, id in
                tile(index: index, id: id, widths: widths)
            }
            if editable, case let .add(count)? = store.photoEdit?.kind {
                ForEach(0..<count, id: \.self) { _ in placeholder }
            }
            if editable, store.photoCount < 3, store.photoEdit == nil {
                addTile
            }
        }
        .overlay(alignment: .topLeading) { ghost(widths: widths) }
        .onDrop(of: [.plainText], delegate: TrayDrop(ids: ids, widths: widths, hoverX: $hoverX, dragging: dragging) { from, to in
            withAnimation(reduceMotion ? nil : ChalNaMotion.standard) {
                _ = store.send(.photoMoved(from: from, to: to))
            }
        })
        // 놓을 자리가 바뀔 때만 비켜나기를 움직인다.
        .animation(reduceMotion ? nil : ChalNaMotion.fast, value: phase(widths: widths))
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Self.height + 16)
        .disabled(store.saveStatus == .saving)
    }

    // MARK: - 사진 칸

    private func tile(index: Int, id: UUID, widths: [CGFloat]) -> some View {
        let selected = store.selectedIndex == index
        // 끄는 동안 사진 줄 위에서는 시스템이 띄운 사진만 보이고 제자리는 비운다.
        let lifted = drag?.index == index
        let width = widths.indices.contains(index) ? widths[index] : 48
        let shape = RoundedRectangle(cornerRadius: ChalNaRadius.xs)
        let replacing = store.photoEdit?.kind == .replace(id)
        return thumbnail(index: index, width: width)
            .overlay(alignment: .topLeading) {
                Text(verbatim: String(index + 1))
                    .font(ChalNaTypography.caption)
                    .foregroundStyle(ChalNaColor.textPrimary)
                    .frame(width: 22, height: 22)
                    .background(ChalNaColor.bg, in: Circle())
                    .padding(4)
            }
            .overlay(alignment: .topTrailing) {
                if store.gradeOverrides[id] != nil {
                    Circle().fill(ChalNaColor.accent)
                        .frame(width: 7, height: 7)
                        .overlay(Circle().stroke(ChalNaColor.bg, lineWidth: 1.5))
                        .padding(5)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if store.photos?.isLive(index) == true {
                    Image(systemName: "livephoto")
                        .font(ChalNaTypography.caption)
                        .foregroundStyle(ChalNaColor.onMedia)
                        .frame(width: 20, height: 20)
                        .background(ChalNaColor.scrim, in: Circle())
                        .padding(4)
                        .accessibilityHidden(true)
                }
            }
            .overlay {
                if replacing {
                    ZStack {
                        shape.fill(ChalNaColor.bg.opacity(0.62))
                        ProgressView()
                    }
                }
            }
            .overlay {
                if selected { shape.stroke(ChalNaColor.accent, lineWidth: 2) }
            }
            .opacity(lifted ? 0 : 1)
            .offset(x: offset(for: index, widths: widths))
            .contentShape(Rectangle())
            .contentShape(.dragPreview, shape)
            .onTapGesture { select(index) }
            .reorderable(editable && store.photoCount > 1 && store.canEditPhotos) {
                dragging = id
                select(index)
                return NSItemProvider(object: id.uuidString as NSString)
            } preview: {
                thumbnail(index: index, width: width)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(StillScrubber.title(for: index)))
            .accessibilityValue(selected ? Text("선택됨") : Text(verbatim: ""))
            .accessibilityHint(hint(index: index, id: id))
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { select(index) }
            .accessibilityActions {
                if editable {
                    Button("교체") {
                        select(index)
                        store.send(.replaceTapped)
                    }
                    if store.photoCount > 1 {
                        Button("빼기") {
                            select(index)
                            store.send(.removeTapped)
                        }
                    }
                    if index > 0 {
                        Button("앞으로 옮기기") { store.send(.photoMoved(from: index, to: index - 1)) }
                    }
                    if index < store.photoCount - 1 {
                        Button("뒤로 옮기기") { store.send(.photoMoved(from: index, to: index + 1)) }
                    }
                }
            }
            .accessibilityIdentifier("photoPrint.slot.\(index)")
    }

    private func thumbnail(index: Int, width: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: ChalNaRadius.xs)
        return shape.fill(ChalNaColor.surface)
            .frame(width: width, height: Self.height)
            .overlay {
                if store.thumbnails.indices.contains(index), let image = UIImage(data: store.thumbnails[index]) {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .clipShape(shape)
    }

    private func hint(index: Int, id: UUID) -> Text {
        let live = store.photos?.isLive(index) == true
        let own = store.gradeOverrides[id] != nil
        switch (live, own) {
        case (true, true): return Text(verbatim: "Live Photo, ") + Text("따로 정한 색감")
        case (true, false): return Text(verbatim: "Live Photo")
        case (false, true): return Text("따로 정한 색감")
        case (false, false): return Text(verbatim: "")
        }
    }

    private func select(_ index: Int) {
        store.send(store.mode == .single ? .photoSelected(index) : .selectFrame(index))
    }

    private var placeholder: some View {
        RoundedRectangle(cornerRadius: ChalNaRadius.xs)
            .fill(ChalNaColor.surface)
            .frame(width: 48, height: Self.height)
            .overlay { ProgressView() }
            .accessibilityLabel("사진을 불러오는 중")
    }

    private var addTile: some View {
        let shape = RoundedRectangle(cornerRadius: ChalNaRadius.xs)
        return Button { store.send(.addTapped) } label: {
            shape.fill(ChalNaColor.bg)
                .frame(width: 48, height: Self.height)
                .overlay(shape.strokeBorder(ChalNaColor.textSecondary, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                .overlay { ChalNaIcon(.plus, size: 18).foregroundStyle(ChalNaColor.textPrimary) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!store.canEditPhotos)
        .accessibilityLabel("사진 추가")
        .accessibilityIdentifier("photoPrint.add")
    }

    // MARK: - 순서 바꾸기

    /// 끌고 있는 사진을 놓을 자리(다른 사진들 사이의 순번).
    private func target(_ drag: Drag, widths: [CGFloat]) -> Int {
        Self.target(index: drag.index, center: drag.center, widths: widths)
    }

    /// 손가락 위치보다 가운데가 왼쪽에 있는 다른 사진의 수가 놓을 자리다.
    static func target(index: Int, center: CGFloat, widths: [CGFloat]) -> Int {
        let starts = starts(widths)
        return widths.indices.filter { $0 != index }
            .filter { starts[$0] + widths[$0] / 2 < center }.count
    }

    private static func starts(_ widths: [CGFloat]) -> [CGFloat] {
        var x: CGFloat = 0
        return widths.map { width in
            defer { x += width + spacing }
            return x
        }
    }

    /// 끌고 있는 사진과 놓을 자리. 이 값이 바뀔 때만 움직임을 준다.
    private func phase(widths: [CGFloat]) -> [Int] {
        guard let drag, widths.indices.contains(drag.index) else { return [] }
        return [drag.index, target(drag, widths: widths)]
    }

    /// 사이에 있는 사진은 비켜난 자리로 간다. 끄는 사진은 시스템이 손가락 아래에 그린다.
    private func offset(for index: Int, widths: [CGFloat]) -> CGFloat {
        guard let drag, widths.indices.contains(drag.index) else { return 0 }
        if index == drag.index { return 0 }
        let destination = target(drag, widths: widths)
        let gap = widths[drag.index] + Self.spacing
        if drag.index < destination, index > drag.index, index <= destination { return -gap }
        if drag.index > destination, index >= destination, index < drag.index { return gap }
        return 0
    }

    /// 놓을 자리에 점선 칸을 보인다.
    @ViewBuilder private func ghost(widths: [CGFloat]) -> some View {
        if let drag, widths.indices.contains(drag.index) {
            let destination = target(drag, widths: widths)
            let starts = Self.starts(widths)
            let others = widths.indices.filter { $0 != drag.index }
            let x = others.prefix(destination).reduce(CGFloat(0)) { $0 + widths[$1] + Self.spacing }
            RoundedRectangle(cornerRadius: ChalNaRadius.xs)
                .fill(ChalNaColor.selection.opacity(0.6))
                .overlay(RoundedRectangle(cornerRadius: ChalNaRadius.xs)
                    .strokeBorder(ChalNaColor.accent, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
                .frame(width: widths[drag.index], height: Self.height)
                .offset(x: x)
                .opacity(starts.isEmpty ? 0 : 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// 사진 줄에 놓기. 손가락 위치로 놓을 자리를 그리고, 놓으면 순서를 바꾼다.
private struct TrayDrop: DropDelegate {
    let ids: [UUID]
    let widths: [CGFloat]
    @Binding var hoverX: CGFloat?
    let dragging: UUID?
    let move: (Int, Int) -> Void

    func validateDrop(info: DropInfo) -> Bool { dragging != nil }

    func dropEntered(info: DropInfo) { hoverX = info.location.x }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        hoverX = info.location.x
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) { hoverX = nil }

    func performDrop(info: DropInfo) -> Bool {
        defer { hoverX = nil }
        guard let dragging, let from = ids.firstIndex(of: dragging) else { return false }
        let to = PhotoTray.target(index: from, center: info.location.x, widths: widths)
        if to != from { move(from, to) }
        return true
    }
}

private extension View {
    /// 길게 눌러 끌 수 있게 한다. 끌 수 없을 때는 아무것도 붙이지 않는다.
    @ViewBuilder func reorderable(_ enabled: Bool, item: @escaping () -> NSItemProvider,
                                  @ViewBuilder preview: () -> some View) -> some View {
        if enabled { onDrag(item, preview: preview) } else { self }
    }
}


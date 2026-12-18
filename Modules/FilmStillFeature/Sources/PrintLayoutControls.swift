import ComposableArchitecture
import DesignSystem
import SwiftUI

/// 배치 탭. 실제 사진으로 그린 모양 후보, 채우기·전체 보기, 표지가 없을 때 칸 사이 종이색.
struct PrintLayoutControls: View {
    let store: StoreOf<FilmStillFeature>

    var body: some View {
        VStack(spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(Array(store.layoutCandidates.enumerated()), id: \.element.shape) { index, candidate in
                        candidateTile(candidate.shape, suggested: index == 0)
                    }
                }
                .padding(.horizontal, 2)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    styles
                    if store.cover.paper == .none {
                        Rectangle().fill(ChalNaColor.border).frame(width: 1, height: 24).accessibilityHidden(true)
                        PrintPaperChips(store: store)
                    }
                }
                VStack(spacing: 8) {
                    styles
                    if store.cover.paper == .none { PrintPaperChips(store: store) }
                }
            }
        }
        .disabled(store.saveStatus == .saving)
    }

    private func candidateTile(_ shape: PrintLayoutShape, suggested: Bool) -> some View {
        let selected = store.layout.shape == shape
        let outline = RoundedRectangle(cornerRadius: ChalNaRadius.sm)
        return Button { store.send(.layoutSelected(shape)) } label: {
            VStack(spacing: 4) {
                outline.fill(selected ? ChalNaColor.selection : ChalNaColor.surface)
                    .frame(width: 72, height: 80)
                    .overlay {
                        PrintLayoutThumbnail(shape: shape, style: store.layout.style, format: store.format,
                                             paper: store.cover.paper, stripPaper: store.strip?.paper ?? .light,
                                             paperColor: store.cover.color,
                                             aspects: store.photos?.aspects ?? [], thumbnails: store.thumbnails)
                            .frame(width: 56, height: 64)
                    }
                    .overlay { if selected { outline.strokeBorder(ChalNaColor.accent, lineWidth: 2) } }
                Text(suggested ? LocalizedStringKey("추천") : " ")
                    .font(ChalNaTypography.caption)
                    .fontWeight(.bold)
                    .foregroundStyle(ChalNaColor.accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(width: 72)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(suggested ? Text(shape.title) + Text(verbatim: ", ") + Text("추천") : Text(shape.title))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("photoPrint.layout.\(shape.rawValue)")
    }

    private var styles: some View {
        HStack(spacing: 6) {
            chip("채우기", selected: store.layout.style == .fill, id: "fill") { store.send(.layoutStyleSelected(.fill)) }
            chip("전체 보기", selected: store.layout.style == .whole, id: "whole") { store.send(.layoutStyleSelected(.whole)) }
        }
    }

    private func chip(_ title: LocalizedStringKey, selected: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(ChalNaTypography.label)
                .fontWeight(selected ? .bold : .medium)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(selected ? ChalNaColor.accent : ChalNaColor.textPrimary)
                .padding(.horizontal, 12)
                .frame(minWidth: 84, minHeight: 44)
                .background(selected ? ChalNaColor.selection : ChalNaColor.surface,
                            in: RoundedRectangle(cornerRadius: ChalNaRadius.sm))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("photoPrint.style.\(id)")
    }
}

/// 칸 사이 종이색. 표지가 없는 합본에서만 보인다.
struct PrintPaperChips: View {
    let store: StoreOf<FilmStillFeature>

    var body: some View {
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
                    .font(ChalNaTypography.label)
                    .padding(.horizontal, 10)
                    .frame(minWidth: 72, minHeight: 44)
                    .background(selected ? ChalNaColor.selection : .clear,
                                in: RoundedRectangle(cornerRadius: ChalNaRadius.sm))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("filmStill.paper.\(paper.rawValue)")
            }
        }
    }
}

/// 배치 후보의 작은 미리보기. 렌더러를 부르지 않고 같은 배치 함수로 썸네일을 놓는다.
struct PrintLayoutThumbnail: View {
    let shape: PrintLayoutShape
    let style: PrintLayoutStyle
    let format: FilmStillFormat
    let paper: PrintPaper
    let stripPaper: FilmStripPaper
    var paperColor = PrintPaperColor.initial
    let aspects: [CGFloat]
    let thumbnails: [Data]

    private var sheet: Color {
        switch paper {
        case .none: stripPaper.color
        case .ink: FilmStripPaper.ink.color
        case .custom: Color(cgColor: paperColor.cgColor)
        default: FilmStripPaper.light.color
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let page = CGSize(width: format.width, height: format.height)
            let scale = min(proxy.size.width / page.width, proxy.size.height / page.height)
            let size = CGSize(width: page.width * scale, height: page.height * scale)
            let area = PrintLayoutGeometry.area(format: format, paper: paper)
            let rects = PrintLayoutGeometry.rects(shape, aspects: aspects, area: area, style: style)
            ZStack(alignment: .topLeading) {
                Rectangle().fill(sheet)
                ForEach(rects.indices, id: \.self) { index in
                    let rect = rects[index]
                    Rectangle().fill(ChalNaColor.border)
                        .overlay {
                            if thumbnails.indices.contains(index), let image = UIImage(data: thumbnails[index]) {
                                Image(uiImage: image).resizable().scaledToFill()
                            }
                        }
                        .frame(width: max(1, rect.width * scale), height: max(1, rect.height * scale))
                        .clipped()
                        .offset(x: rect.minX * scale, y: rect.minY * scale)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .overlay(Rectangle().stroke(ChalNaColor.border, lineWidth: 0.5))
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .accessibilityHidden(true)
    }
}

/// 합본 미리보기 위의 칸. 누르면 그 사진을 고르고 `위치 조정` 화면을 연다. 확대·이동은 그 화면에서만 한다 —
/// 미리보기에서 바로 끌면 편집기의 세로 스크롤과 다투고, 손가락마다 JPEG를 다시 만들어 늦게 따라왔다.
/// 선택선과 누를 영역은 JPEG 바깥의 편집 화면에서만 쓴다.
struct PrintLayoutOverlay: View {
    let store: StoreOf<FilmStillFeature>
    let open: () -> Void

    var body: some View {
        GeometryReader { proxy in
            if let photos = store.photos, photos.images.count == store.layout.shape.count {
                let scale = proxy.size.width / CGFloat(store.format.width)
                let area = PrintLayoutGeometry.area(format: store.format, paper: store.cover.paper)
                let rects = PrintLayoutGeometry.rects(store.layout.shape, aspects: photos.aspects,
                                                      area: area, style: store.layout.style)
                ForEach(Array(rects.enumerated()), id: \.offset) { index, rect in
                    let id = photos.photoIDs[index]
                    PrintLayoutCell(index: index, selected: store.selectedIndex == index,
                                    framing: store.cellFramings[id] ?? PrintCellFraming(),
                                    open: {
                                        store.send(.selectFrame(index))
                                        open()
                                    },
                                    center: {
                                        store.send(.selectFrame(index))
                                        store.send(.cellCentered)
                                    })
                        .frame(width: rect.width * scale, height: rect.height * scale)
                        .position(x: rect.midX * scale, y: rect.midY * scale)
                }
            }
        }
    }
}

private struct PrintLayoutCell: View {
    let index: Int
    let selected: Bool
    let framing: PrintCellFraming
    let open: () -> Void
    let center: () -> Void

    var body: some View {
        Rectangle()
            .fill(Color.clear)
            .contentShape(Rectangle())
            .overlay {
                if selected { Rectangle().strokeBorder(ChalNaColor.accent, lineWidth: 2) }
            }
            .onTapGesture(perform: open)
            .accessibilityElement()
            .accessibilityLabel(Text("\(index + 1)번 칸"))
            .accessibilityValue(Text(framing.zoom, format: .number.precision(.fractionLength(0...1))) + Text(verbatim: "×"))
            .accessibilityHint(Text("칸 안에서 사진을 옮기고 키워요"))
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(.default, open)
            .accessibilityAction(named: Text("가운데 맞추기"), center)
            .accessibilityIdentifier("photoPrint.cell.\(index)")
    }
}

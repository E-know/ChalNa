import DesignSystem
import Models
import SwiftUI

/// 영상과 사진 만들기에 같은 이름과 순서로 비율을 표시한다.
public struct FilmAspectSelector: View {
    private let selection: FilmOutputAspect
    private let idPrefix: String
    private let select: (FilmOutputAspect) -> Void

    public init(selection: FilmOutputAspect, idPrefix: String, select: @escaping (FilmOutputAspect) -> Void) {
        self.selection = selection
        self.idPrefix = idPrefix
        self.select = select
    }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(FilmOutputAspect.allCases, id: \.self) { aspect in
                let selected = selection == aspect
                Button { select(aspect) } label: {
                    Text(aspect == .story ? LocalizedStringKey("스토리 9:16") : "피드 4:5")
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
                .accessibilityIdentifier("\(idPrefix).\(aspect.rawValue)")
            }
        }
        .padding(3)
        .background(ChalNaColor.surface, in: RoundedRectangle(cornerRadius: ChalNaRadius.sm))
    }
}

import DesignSystem
import SwiftUI

/// 필름을 만든 직후와 보관함에서 같은 편집기를 연다.
public struct FilmStillButton: View {
    private let action: () -> Void

    public init(action: @escaping () -> Void) {
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "photo")
                    .accessibilityHidden(true)
                Text("한 장 만들기").font(ChalNaTypography.headline)
                Spacer(minLength: 0)
                ChalNaIcon(.chevronRight, size: 15)
                    .foregroundStyle(ChalNaColor.textSecondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(ChalNaColor.surface, in: RoundedRectangle(cornerRadius: ChalNaRadius.sm))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("filmStill.open")
    }
}

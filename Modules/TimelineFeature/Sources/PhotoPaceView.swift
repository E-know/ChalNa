import ComposableArchitecture
import DesignSystem
import Models
import SwiftUI

/// 사진 한 장의 길이를 고르는 동안 달라질 필름 전체 시간을 미리 비교한다.
struct PhotoPaceView: View {
    let store: StoreOf<TimelineFeature>
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            if let pace = store.photoPace {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        summary(pace)
                        choices(pace)
                        if pace.canRestore {
                            Button("이전 길이로 복원") { store.send(.photoPaceRestoreSelected) }
                                .buttonStyle(.chalNa(.ghost, size: .md, fillWidth: true))
                                .accessibilityAddTraits(pace.isRestoring ? .isSelected : [])
                                .accessibilityIdentifier("pace.restore")
                        }
                    }
                    .frame(maxWidth: 520, alignment: .leading)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 10)
                }
                .safeAreaInset(edge: .bottom) {
                    Button {
                        store.send(.photoPaceApplyTapped)
                    } label: {
                        Text(pace.isRestoring ? LocalizedStringKey("이전 길이 적용") : "사진 길이 적용")
                    }
                    .buttonStyle(.chalNa(.primary, size: .lg, fillWidth: true))
                    .disabled(!pace.canApply)
                    .frame(maxWidth: 520)
                    .accessibilityIdentifier("pace.apply")
                    .padding(.horizontal, 24)
                    .padding(.vertical, 8)
                    .background(ChalNaColor.bg)
                }
                .foregroundStyle(ChalNaColor.textPrimary)
                .background(ChalNaColor.bg.ignoresSafeArea())
                .navigationTitle("사진 길이")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("취소") { store.send(.photoPaceDismissed) }
                            .accessibilityIdentifier("pace.cancel")
                    }
                }
            }
        }
    }

    private func duration(_ seconds: Double) -> String {
        let format = String(localized: "%.1f초", bundle: AppLocalization.bundle, locale: AppLocalization.locale)
        return String(format: format, locale: locale, seconds)
    }

    private func summary(_ pace: PhotoPace) -> some View {
        let current = duration(pace.currentDuration)
        let next = duration(pace.proposedDuration)
        return VStack(alignment: .leading, spacing: 10) {
            Group {
                if pace.photoCount == 1 { Text("사진 장면 1개") }
                else { Text("사진 장면 \(pace.photoCount)개") }
            }
            .font(ChalNaTypography.body)
            .foregroundStyle(ChalNaColor.textSecondary)
            Group {
                if pace.canApply {
                    ViewThatFits(in: .horizontal) {
                        Text(verbatim: "\(current) → \(next)").fixedSize()
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: current)
                            Text(verbatim: "→ \(next)")
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("필름 길이 \(current)에서 \(next)로 변경")
                } else {
                    Text(verbatim: current)
                        .accessibilityLabel("필름 길이 \(current)")
                }
            }
            .font(ChalNaTypography.screenTitle)
            .monospacedDigit()
            .accessibilityIdentifier("pace.total")
            Text("필름 전체 길이예요. 동영상과 Live Photo의 길이는 그대로 유지돼요.")
                .font(ChalNaTypography.body)
                .foregroundStyle(ChalNaColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func choices(_ pace: PhotoPace) -> some View {
        let count = typeSize >= .xxLarge ? 3 : 5
        let columns = Array(repeating: GridItem(.flexible(minimum: 44), spacing: 6), count: count)
        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(PhotoPace.options, id: \.self) { seconds in
                let selected = pace.selectedSeconds == seconds
                let value = seconds.formatted(.number.precision(.fractionLength(0...1)).locale(locale))
                Button {
                    store.send(.photoPaceSelected(seconds))
                } label: {
                    Text("\(value)초")
                        .font(ChalNaTypography.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .foregroundStyle(selected ? ChalNaColor.onAccent : ChalNaColor.textPrimary)
                        .background(selected ? ChalNaColor.accentFill : ChalNaColor.surface,
                                    in: RoundedRectangle(cornerRadius: ChalNaRadius.sm))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(seconds == 1 ? Text("사진 한 장당 1초") : Text("사진 한 장당 \(value)초"))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("pace.seconds.\(Int(seconds * 10))")
            }
        }
    }
}

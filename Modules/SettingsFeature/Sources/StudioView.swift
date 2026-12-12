import AppCore
import ComposableArchitecture
import DesignSystem
import Models
import SwiftUI

/// 구입 상태는 시트를 닫아도 앱에서 계속 관찰한다.
public struct StudioView: View {
    @Environment(\.dismiss) private var dismiss
    @Dependency(\.exportQuotaClient) private var quota
    private let studio: StudioStore
    private let image: UIImage?

    public init(cover: Data?, studio: StudioStore? = nil) {
        self.studio = studio ?? .shared
        self.image = cover.flatMap { UIImage(data: $0) }
    }

    public var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                if ChalNaLayout.isSplit(proxy.size) {
                    HStack(spacing: 28) {
                        examples(width: min(proxy.size.width * 0.40, max(1, proxy.size.height - 58) * 1.37))
                        ScrollView { details.padding(.vertical, 20) }
                            .frame(maxWidth: .infinity)
                    }
                    .padding(.horizontal, 24)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 32) {
                            examples(width: min(344, max(1, proxy.size.width - 48)))
                                .frame(maxWidth: .infinity)
                            details
                        }
                        .padding(24)
                        .frame(maxWidth: 500)
                        .frame(maxWidth: .infinity)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
            .chalNaScreen()
            .navigationTitle("찰나 스튜디오")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기", systemImage: "xmark") { dismiss() }
                        .accessibilityIdentifier("studio.close")
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(headline)
                .font(ChalNaTypography.screenTitle)
                .foregroundStyle(ChalNaColor.textPrimary)
                .accessibilityIdentifier("studio.title")
            Text(description)
                .font(ChalNaTypography.body)
                .foregroundStyle(ChalNaColor.textSecondary)
                .lineSpacing(4)
            if let message {
                Text(message)
                    .font(ChalNaTypography.label)
                    .foregroundStyle(ChalNaColor.accent)
                    .accessibilityIdentifier("studio.notice")
            }
            actions.padding(.top, 14)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var headline: LocalizedStringKey {
        if studio.isPurchased { return "스튜디오 이용 중" }
        if studio.pending { return "승인을 기다리고 있어요" }
        if quota.isPromotionActive() { return "프로모션 이용 중" }
        if studio.isBusy { return "구입 정보를 확인하고 있어요" }
        if !studio.canPurchase { return "이전에 구입하셨나요?" }
        return "영상을 원하는 만큼"
    }

    private var description: LocalizedStringKey {
        if studio.isPurchased { return "영상 제작 횟수 제한이 해제됐어요. 같은 여행을 스토리와 피드에 담아 보세요." }
        if studio.pending { return "승인이 끝나면 자동으로 적용돼요. 그동안에도 무료로 영상을 만들 수 있어요." }
        if quota.isPromotionActive() { return "2026년까지 영상 생성 제한이 해제됐어요." }
        if !studio.canPurchase { return "구입할 때 사용한 Apple 계정으로 스튜디오를 복원할 수 있어요." }
        return "영상은 하루 2편, 일주일에 5편까지 무료예요. 한 번 구입하면 횟수 제한이 사라져요."
    }

    private var message: LocalizedStringKey? {
        switch studio.notice {
        case .restored: "구입 내역을 복원했어요."
        case .notFound: "이 계정에서 스튜디오 구입 내역을 찾지 못했어요."
        case .verificationFailed: "구입 내역을 확인하지 못했어요. 잠시 후 다시 시도해 주세요."
        case .purchaseFailed: "구입을 마치지 못했어요. 잠시 후 다시 시도해 주세요."
        case .restoreFailed: "구입을 복원하지 못했어요. 잠시 후 다시 시도해 주세요."
        case .unavailable, nil: nil
        }
    }

    private var actions: some View {
        VStack(spacing: 12) {
            if studio.isBusy {
                ProgressView()
                    .frame(minHeight: 48)
                    .accessibilityLabel("구입 정보를 확인하고 있어요")
            } else if studio.isPurchased || studio.pending || quota.isPromotionActive() {
                Button("완료") { dismiss() }
                    .buttonStyle(.chalNa(.primary, size: .lg, fillWidth: true))
                    .accessibilityIdentifier("studio.done")
            } else if studio.canPurchase, let price = studio.price {
                Text("한 번만 결제하며 자동으로 갱신되지 않아요.")
                    .font(ChalNaTypography.label)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(ChalNaColor.textSecondary)
                Button("\(price)에 구입") {
                    Task { await studio.purchase() }
                }
                .buttonStyle(.chalNa(.primary, size: .lg, fillWidth: true))
                .accessibilityIdentifier("studio.buy")
            } else {
                Button("구입 정보 다시 확인") {
                    Task { await studio.refresh() }
                }
                .buttonStyle(.chalNa(.secondary, size: .lg, fillWidth: true))
                .accessibilityIdentifier("studio.retry")
            }
            if !studio.isPurchased {
                Button("구입 복원") {
                    Task { await studio.restore() }
                }
                .buttonStyle(.chalNa(.ghost, size: .md))
                .disabled(studio.isCheckingOut)
                .accessibilityIdentifier("studio.restore")
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// 사용자의 최근 표지만 기기 안에서 두 가지 비율로 보여 준다.
    private func examples(width: CGFloat) -> some View {
        let height = max(1, (width - 16) / (FilmOutputAspect.story.ratio + FilmOutputAspect.feed.ratio))
        return HStack(alignment: .top, spacing: 16) {
            example(.story, height: height)
            example(.feed, height: height)
        }
        .accessibilityHidden(true)
    }

    private func example(_ aspect: FilmOutputAspect, height: CGFloat) -> some View {
        let width = aspect.ratio * height
        let storyWidth = FilmOutputAspect.story.ratio * height
        return VStack(spacing: 10) {
            ZStack {
                if let image {
                    if aspect == .feed {
                        Image(uiImage: image).resizable().scaledToFill()
                            .frame(width: width, height: height)
                            .blur(radius: 12)
                    }
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: storyWidth, height: height)
                        .clipped()
                } else {
                    ChalNaColor.selection
                    Circle().fill(ChalNaColor.bg)
                        .frame(width: height * 0.16, height: height * 0.16)
                        .position(x: width * 0.68, y: height * 0.30)
                    VStack(spacing: 0) {
                        Spacer()
                        ChalNaColor.accent.frame(height: height * 0.02)
                        ChalNaColor.bg.frame(height: 1)
                        ChalNaColor.accent.frame(height: height * 0.30)
                    }
                }
            }
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: ChalNaRadius.xs))
            Group {
                if aspect == .story { Text("스토리 9:16") } else { Text("피드 4:5") }
            }
            .font(ChalNaTypography.caption)
            .multilineTextAlignment(.center)
            .foregroundStyle(ChalNaColor.textSecondary)
            .frame(width: width)
        }
    }
}

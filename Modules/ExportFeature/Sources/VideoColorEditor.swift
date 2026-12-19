import AppCore
import ComposableArchitecture
import DesignSystem
import FilmStillFeature
import Models
import SwiftUI

/// 취소하거나 아래로 쓸어 닫을 때는 편집 중인 색감이 원본 설정에 반영되지 않는다.
struct VideoColorEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(EditSession.self) private var session
    @Dependency(\.filmComposer) private var composer
    @State private var draft: FilmGrade
    @State private var original: Data?
    @State private var preview: (grade: FilmGrade, image: UIImage)?
    @State private var swatches: [Data] = []
    @State private var failed = false
    @State private var retry = 0

    let aspect: FilmOutputAspect
    let stamp: FilmStamp
    let apply: (FilmGrade) -> Void

    init(grade: FilmGrade, aspect: FilmOutputAspect, stamp: FilmStamp, apply: @escaping (FilmGrade) -> Void) {
        _draft = State(initialValue: grade)
        self.aspect = aspect
        self.stamp = stamp
        self.apply = apply
    }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                if ChalNaLayout.isSplit(proxy.size) {
                    HStack(spacing: 24) {
                        frame(height: proxy.size.height - 24)
                        ScrollView { tools.padding(.vertical, 12) }
                            .frame(width: proxy.size.width * 0.45)
                    }
                    .padding(.horizontal, 24)
                } else {
                    ScrollView {
                        VStack(spacing: 16) {
                            frame(height: min((proxy.size.width - 48) / aspect.ratio, max(210, proxy.size.height - 250)))
                            tools
                        }
                        .padding(.horizontal, 24)
                        .padding(.vertical, 16)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
            .foregroundStyle(ChalNaColor.textPrimary)
            .chalNaScreen()
            .navigationTitle("필름 색감")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") { dismiss() }
                        .accessibilityIdentifier("videoColor.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("적용") {
                        apply(draft)
                        dismiss()
                    }
                    .disabled(failed || preview?.grade != draft)
                    .accessibilityIdentifier("videoColor.apply")
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .task(id: Request(grade: draft, retry: retry)) { await updatePreview(for: draft) }
    }

    private struct Request: Equatable {
        let grade: FilmGrade
        let retry: Int
    }

    private var tools: some View {
        VStack(spacing: 14) {
            Text("모든 장면에 같은 색감을 적용해요")
                .font(ChalNaTypography.label)
                .multilineTextAlignment(.center)
                .foregroundStyle(ChalNaColor.textSecondary)
            FilmColorPicker(grade: draft, swatches: swatches, idPrefix: "videoColor",
                            isLoading: original == nil && !failed,
                            select: { draft.style = $0 }, intensityChanged: { draft.intensity = $0 })
        }
    }

    private func frame(height: CGFloat) -> some View {
        ZStack {
            if failed {
                VStack(spacing: 12) {
                    Text("첫 장면을 불러오지 못했어요")
                        .font(ChalNaTypography.body)
                        .multilineTextAlignment(.center)
                    Button("다시 시도") { retry &+= 1 }
                        .buttonStyle(.chalNa(.secondary, size: .md))
                }
            } else if let preview {
                Image(uiImage: preview.image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: ChalNaRadius.sm))
                    .accessibilityLabel("첫 장면 미리보기")
                    .accessibilityIdentifier("videoColor.image")
            } else {
                ChalNaSkeleton(radius: ChalNaRadius.sm)
                    .aspectRatio(aspect.ratio, contentMode: .fit)
                    .chalNaLoading("장면을 불러오는 중이에요")
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: max(1, height))
    }

    private func updatePreview(for grade: FilmGrade) async {
        failed = false
        guard let clip = session.clips.first else { failed = true; return }
        if preview != nil {
            do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
        }
        // 현재 편집의 첫 프레임에서만 견본을 만든다. 다른 강도를 고를 때는 다시 만들지 않는다.
        if original == nil {
            let data = await render(clip, grade: FilmGrade())
            guard !Task.isCancelled, grade == draft else { return }
            guard let data else { failed = true; return }
            let samples = try? await FilmColorSwatches.make(jpeg: data)
            guard !Task.isCancelled, grade == draft else { return }
            original = data
            swatches = samples ?? []
        }
        let data: Data?
        if grade.style == .original || grade.intensity == 0 {
            data = original
        } else {
            data = await render(clip, grade: grade)
        }
        guard !Task.isCancelled, grade == draft else { return }
        guard let data, let image = UIImage(data: data) else { failed = true; return }
        preview = (grade, image)
    }

    private func render(_ clip: Clip, grade: FilmGrade) async -> Data? {
        await composer.firstFrame(clip: clip, rotations: session.rotations, transforms: session.transforms,
                                  clipLabels: session.labels, lyrics: session.lyrics, aspect: aspect, grade: grade, stamp: stamp)
    }
}

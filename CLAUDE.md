# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

# ChalNa — iOS 앱

Live Photo와 동영상을 촬영일 순서로 이어 붙여 세로 필름을 만드는 iOS 앱.

> 타겟·번들·디자인 시스템은 `ChalNa` 이름을 사용한다. 홈부터 완성까지 밝은 사진집 디자인과 Apple SD Gothic Neo를 적용한다. 기준 시안은 [찰나 iPhone 필름 제작](https://www.figma.com/design/3tHbSyWi4pNhvurAPoyJGm/?node-id=33-1576)이다.

## 빌드 / 실행 / 테스트

**Tuist** 기반이라 `.xcodeproj`/`.xcworkspace`는 생성물이다. 클론 직후 또는 `Project.swift` / `Tuist/Package.swift` 수정 후에는 **반드시 재생성**한다.

```bash
# Xcode 프로젝트 생성/갱신 (필수, 첫 셋업·의존성 변경 후)
tuist generate

# 워크스페이스 열기
open ChalNa.xcworkspace

# CLI 빌드 (시뮬레이터)
xcodebuild -workspace ChalNa.xcworkspace -scheme ChalNa \
           -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build

# 전체 테스트 — 반드시 ChalNa-Workspace 스킴이어야 한다.
# `-scheme ChalNa` 의 test 액션은 앱 타겟에 의존하는 ChalNaUITests 만 포함하고
# 10개 유닛 스위트는 들어있지 않다 — 그걸로 돌리면 유닛 테스트가 조용히 빠진다.
xcodebuild -workspace ChalNa.xcworkspace -scheme ChalNa-Workspace \
           -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test

# UI 테스트만
xcodebuild -workspace ChalNa.xcworkspace -scheme ChalNa \
           -destination 'platform=iOS Simulator,name=iPhone SE (3rd generation)' \
           -only-testing:ChalNaUITests test

# 단일 테스트 (Swift Testing 파일/케이스 단위). 테스트 타겟명은 `<모듈>Tests`.
xcodebuild ... test \
  -only-testing:TimelineFeatureTests/TimelinePlaybackTests/testCurrentClipEnded_AdvancesCurrentIndex
```

문의·신고는 공개 지원 주소로 보낼 이메일 초안을 만든다. 앱과 빌드 설정에 전송용 자격 증명을 넣지 않는다. 문의 테스트에서는 작성기 표시, 취소, 복사와 초안 보존까지만 확인한다.

- **공유 스킴은 세 개다**:
  - `ChalNa` — 실제 사진 라이브러리 사용(`AppMode.real`).
  - `ChalNa Dev` — `CHALNA_APP_MODE=devMock` 환경변수를 주입해 **번들 고정 fixture 미디어**(`BundledDevMediaSource`)로 동작. 사진 권한 없이 전체 플로우를 돌릴 때 사용 (DEBUG 빌드 한정).
  - `ChalNa Studio` — `CHALNA_STUDIO_LOCAL=1` 과 로컬 StoreKit 설정(`ChalNa/StudioTests/StudioTest.storekit`)으로 찰나 스튜디오 구입 흐름을 Debug 실행하고, test 액션은 앱 호스트 유닛 테스트 `ChalNaStudioTests` 만 돌린다.
- 단일 모듈만 빌드/포커스: `tuist generate <Module>` (예: `tuist generate DesignSystem`) — 나머지 타겟은 가능하면 바이너리로 링크된다. Tuist 4(현재 환경 4.209.0)에 `tuist focus` 서브커맨드는 없다. **Xcode 27 에선 Tuist 4.197.1 이상이 필요하다** — 그 전 버전은 서드파티 패키지 타깃을 선언값(GoogleUtilities iOS 12.0 등) 그대로 생성해 Xcode 27 하한(iOS 15.0 · macOS 12.0) 미달 에러로 빌드가 막힌다(tuist/tuist#11169). 같은 이유로 SPM 핀도 Xcode 27 수정이 들어간 버전으로 올렸다 — TCA 1.26.1 · swift-sharing 2.9.1 · xctest-dynamic-overlay 1.11.0(1.9.0 은 Swift 6.4 의 Swift Testing 레이아웃 변경 때문에 `TestStore` 테스트가 전부 크래시). TCA 1.26.2 · swift-sharing 2.10.x 부터는 IssueReporting 을 개명 패키지 `swift-issue-reporting` 2.x 로 옮겼으니, 그 이상으로 올릴 땐 나머지 pointfree 패키지까지 한꺼번에 맞추고 유닛 테스트로 확인한다.
- 의존성 그래프: `tuist graph`. `.gitignore` 가 `docs/*` 를 무시하지만 계획 문서는 강제로 추가돼 **추적되고 있다**(`docs/plans/*.md` 24개 등 28개 파일). 새 문서를 `docs/` 에 두려면 `git add -f` 가 필요하고, 안 하면 조용히 빠진다. 이 문서는 여전히 설계 문서 링크 대신 **코드를 근거로 인용한다**.
- iOS 빌드/시뮬레이터 실행은 위 `xcodebuild` 명령으로 직접 한다 (매번 fresh build → 설치/실행으로 시각 검증). 전용 `ios-build-run` **서브에이전트**는 없고, 사용자 계정에 같은 이름의 Claude **스킬**(`ios-build-run`)이 있다.
- **유닛 테스트 타겟은 10개** (`Project.swift`의 `Module.unitTests(for:)` 10회 호출): `AppCoreTests` · `FilmDetailFeatureTests` · `FilmStillFeatureTests` · `ExportFeatureTests` · `CompositionServiceTests` · `PhotosServiceTests` · `TimelineFeatureTests` · `MediaPickerFeatureTests` · `SettingsFeatureTests` · `DesignSystemTests`. 이와 별도로 StoreKit 로컬 상점이 앱 호스트를 필요로 해서 `.target` 으로 직접 선언한 앱 호스트 유닛 테스트 `ChalNaStudioTests`(`ChalNa/StudioTests`, `ChalNa Studio` 스킴)가 있다. Preview 보조용 고정 데이터 `SampleData` 는 현재 TimelineFeature 테스트 2곳(`TimelinePlaybackTests`·`TimelineReorderTests`)만 쓴다 — 재사용할 수 있으면 쓰고, 나머지 타겟은 자체 픽스처를 만든다.
- **Tuist 는 테스트 타겟을 위한 별도 스킴을 만들지 않는다.** `<Module>Tests` 타겟은 베이스 모듈(`<Module>`) 이 자동 생성하는 스킴에 Test 액션으로 붙는다. 즉 `-scheme DesignSystemTests` 는 존재하지 않고, `-scheme DesignSystem` · `-scheme SettingsFeature` · `-scheme TimelineFeature` 처럼 **베이스 모듈명**으로 실행해야 한다 (`-only-testing:` 의 대상은 타겟명 `<모듈>Tests` 그대로 맞다).
- **UI 테스트**는 별도로 `ChalNaUITests` 타겟(`ChalNa` 앱 타겟에 의존, `-scheme ChalNa`로 실행, 소스 `ChalNa/UITests/`)에 여덟 파일이 있다 — `SplashUITests`(부팅 화면의 이름이 앱 언어의 이름으로 바뀌고 홈에 닿는지) · `CropAdjustUITests` · `ExportRecoveryUITests` · `HomeLibraryCoverUITests`(export → 라이브러리 저장 → 홈 노출의 유일한 엔드투엔드 검증이자 표지 스크린샷 소스) · `LabelEditorUITests`(4케이스 — 2스텝 플로우 컨트롤·키보드 도달성 1 · `testLabelEditor_DynamicTypeAccessibility5_CapsAtAccessibility1`("크기" 캡션 렌더 높이를 실측하는 Dynamic Type 상한 가드) 1 · 키보드 하강만으로 스타일 스텝에 도달하는지 1 · 두 손가락 핀치/회전 무크래시 스모크 1) · `PhotoPrintUITests` · `SettingsSplitViewUITests` · `TimelineLayoutUITests`. 여기가 **XCTest 의 유일한 예외 대상**이다(아래 "기술 스택" 참고) — 다만 devMock 픽스처를 쓰는 이유는 사진 권한 없이 화면에 도달하기 위해서일 뿐이고, **시각 검증 채널이 아니다**. `CropAdjustUITests`는 도달성·무크래시 스모크 테스트로만 취급하지만, `HomeLibraryCoverUITests`의 엔드투엔드 단언·`LabelEditorUITests`의 Dynamic Type 케이스·`TimelineLayoutUITests`의 오프스크린 기하 가드(하단 툴바 4개·재생 버튼에 `screen.contains(button.frame)`)는 실제로 값을 재는 가드다 — 근거와 실제 기하·라벨 가드의 위치는 아래 "검증 방법" 절 참고.

## 기술 스택 (엄수)
- **Swift 6.0+, iOS 18+** (`AVAssetExportSession` async API 등으로 deployment 18 고정).
- **SwiftUI 전용** (UIKit 은 불가피한 경우에만 `UIViewControllerRepresentable`/`UIViewRepresentable` 로 래핑 — `PHPickerViewController`, `AVPlayerViewController`, `UIActivityViewController`(공유), `UICollectionView` 기반 FilmStrip(`FilmStripCollectionView`), `AVPlayerLayer` 호스트(`PlayerLayerView`·`PreviewPlayerLayerView`·움직이는 인화의 `MotionPrintPlayer`·라이브 포토카드 칸의 `LiveCellPlayerView`), 핀치/팬 제스처(`PinchPanGesture`)).
- **The Composable Architecture (TCA)** — Feature 는 `@Reducer` + `@ObservableState`, 의존성은 `@Dependency`. SPM `swift-composable-architecture` 1.18+.
- **Firebase Analytics** — `FirebaseAnalytics` (SPM `firebase-ios-sdk` 12.13.0, staticFramework). 모든 Firebase 제품은 `Tuist/Package.swift`의 `PackageSettings`에서 staticFramework 로 강제.
- **Swift Concurrency 전용**: `async/await`, `actor`, `Task`, `AsyncStream`.
  - **GCD(`DispatchQueue`/`DispatchGroup` 등) 금지**. 콜백 API는 `withChecked(Throwing)Continuation`으로 async 래핑.
- **Observation(`@Observable`) + TCA `@ObservableState`** 사용. `ObservableObject`/`@Published` **금지**.
- **Swift Testing** (`import Testing`, `@Test`, `#expect`) 사용. XCTest 금지 (UI 테스트 제외).

## 아키텍처

### 패턴 — TCA + @Observable 하이브리드
- 각 Feature 는 **TCA Reducer**(`XxxFeature.swift`) + **View**(`XxxView.swift`) 한 쌍.
- 루트는 `AppFeature`(TCA `@Reducer`). `RootView`가 `Store(initialState: AppFeature.State()) { AppFeature() }`를 `@State`로 한 번 생성.
- **네비게이션은 TCA `StackState` 기반**. push 는 자식 Feature 의 `delegate` 액션을 `AppFeature`가 path 조작으로 해석, 기본 뒤로 가기와 스와이프는 `NavigationStack`이 바인딩을 통해 처리한다. 작업 완료 후 화면을 닫을 때는 자식 리듀서의 `@Dependency(\.dismiss)`를 사용한다. 화면 간 **편집 상태 공유**는 `EditSession`(`@Observable`, `@Dependency(\.editSession)` 겸용)이 담당한다 (아래 런타임 흐름 참고).
- ViewModel 류 단일 화면 상태는 TCA State 로 두되, 재생 컨트롤러처럼 명령형 상태는 `@Observable` 모델(예: `ClipPlaybackController`, `PreviewPlaybackController`, `KeyboardObserver`)을 따로 둘 수 있다. 구 `TimelineModel` 은 필드·메서드가 전부 `TimelineFeature` 리듀서로 옮겨져 삭제됐다.

### 모듈 그래프 (Tuist 멀티 타겟, 의존 방향 위 → 아래)
앱은 얇은 셸이고 레이어/피처는 모듈로 쪼개져 있다. **`Modules/<Name>/Sources/`** 가 표준 위치, 리소스는 `Modules/<Name>/Resources/`, 테스트는 `Modules/<Name>/Tests/`.

```
앱 셸     ChalNa  ── @main ChalNaApp · ContentView · App/{AppFeature(TCA root)·RootView·AppMode}
            │
Feature   HomeFeature · MediaPickerFeature · TimelineFeature · ExportFeature · FilmDetailFeature · SettingsFeature
(모두 @Reducer)   │  (Feature끼리 직접 import 금지 — 예외는 아래 공용 Feature 하나)
            │
공용 Feature FilmStillFeature  ← HomeFeature · ExportFeature · FilmDetailFeature 가 import
            │
서비스/코어  AppCore(EditSession · FilmLibraryReading · FilmArchiving · FilmRemoving · ExportQuota) · FilmLibrary · PhotosService · CompositionService · AnalyticsService
            │
모델/DS    Models ·····  DesignSystem (dynamic framework, 의존 없음 = 최하단)
            │
저장        FileStorage (FilmStorage)

External(SPM): ComposableArchitecture(TCA) · FirebaseAnalytics
```

핵심 의존 규칙 (`Project.swift`가 단일 출처):
- **DesignSystem / FileStorage** 는 다른 모듈에 의존하지 않는다 (최하단). DesignSystem 은 `isDynamic: true`(동적 프레임워크).
- Models는 프로젝트 내 다른 모듈에 의존하지 않는다. 기존 데이터 호환을 위해 SwiftData의 Film 모델명과 속성은 유지하고, 상대 경로 해석과 파일 관리는 FilmLibrary에서 처리한다.
- **PhotosService / CompositionService → Models, TCA**. **AnalyticsService → TCA, FirebaseAnalytics** (Models 도 모름).
- **AppCore → Models, TCA** (Feature 모름).
- 필름 화면 이동은 자식 리듀서의 delegate와 앱 셸의 StackState가 담당한다. 설정은 앱 셸의 presentation으로 열리고, 언어와 문의·신고 상세는 SettingsFeature의 선택 상태를 사용하는 NavigationSplitView로 표시한다. 홈과 상세는 FilmLibraryReading의 스냅샷을 구독한다. 완성 화면은 FilmComposing, FilmArchiving, FilmPhotoWriting을 사용하고 상세의 삭제는 FilmRemoving을 사용한다. 앱 셸에서 SwiftDataFilmArchive, AVFoundationCompositionService, PhotoLibraryClient를 주입한다. FilmLibrary는 AppCore, Models, FileStorage에 의존한다.
- 앱 타겟은 `OTHER_LDFLAGS = -ObjC` 를 강제한다 (Firebase ObjC 카테고리가 dead-code-strip 되어 `unrecognized selector` 나는 것 방지).
- 새 모듈: `Tuist/ProjectDescriptionHelpers/Module.swift`의 `Module.framework(name:hasResources:isDynamic:dependencies:)` / `Module.unitTests(for:)` 헬퍼 사용 → `Project.swift`에 추가 → `tuist generate`.

### 한 장 만들기

- `FilmStillFeature`는 완성 화면과 필름 상세가 함께 사용하는 사진 편집 모듈이다. 각 화면에서 전체 화면으로 열고, `FilmStillRenderer`는 완성된 파일을 읽어 미리보기와 전달용 JPEG를 만든다.
- `FilmDetailFeature`는 사진 앱에서 읽은 임시 사본만 삭제한다. 보관본과 완성 화면의 영상은 편집기가 삭제하지 않는다.
- 사진 추가 권한은 PhotosService에서 확인한다. 사진을 저장하거나 공유해도 영상 생성 횟수는 변하지 않는다. 영상 합성의 예약은 메모리에만 있고, 성공한 것만 장부에 기록한다.
- 단위 테스트에 `FilmStillFeatureTests`, `FilmDetailFeatureTests`를 포함한다.
- **라이브 포토카드**(구 ‘사진 인화’, 설계: `docs/plans/2026-12-15-photo-layouts.md`)는 홈에서 사진 **3장이나 4장**(`PrintPhotoSet.counts`)으로 여는 같은 편집기이고 결과는 항상 한 장의 합본이다. 탭은 `사진 · 배치 · 색감 · 표지`다. 예전의 한 컷·따로 저장·이어 보기(파노라마)와 사진용 구도 탭(`PrintFraming`)은 없앴다 — 필름 편집기의 `한 컷 · 세 컷 · 세 장 따로`는 그대로다. 사진 줄의 `빼기`는 4장일 때만, `+`는 3장일 때만 보인다.
  - **iOS 사진 선택기 → 사진 확인**(`PrintPhotoPicking` 리듀서 + `PrintPhotoConfirmView`, Figma ‘라이브 포토카드 / 사진 고르기와 영상 확인’). 2026-12-16 사용자 결정 ‘사진 선택은 iOS 자체 선택기로’에 따라 앱 화면 안에 넣었던 선택기(`PrintPhotoLibraryPicker`, 위쪽 4칸·`다음` 버튼)를 없앴다. 홈의 `라이브 포토카드`를 누르면 전체 화면에 iOS 선택기(`PrintPhotoPicker(library: true)` — `PHPickerConfiguration(photoLibrary: .shared())`, `.ordered`, 상한 4)가 흐름의 첫 화면으로 뜨고, `추가`하면 확인 화면, `취소`하면 홈이다. 사진 앱 식별자(`PickedPrintPhoto.assetID`)만 받으므로 **읽기 권한을 묻지 않는다**(보관함을 지정한 선택기는 처음 한 번 ‘사진에 비공개 접근’ 안내를 띄울 수 있다 — 권한 요청 아님, UI 테스트가 닫는다). 선택기 상태는 `State.picker`(`.all` 처음 고르기·다시 고르기 / `.replace(id)` / `.add(limit:)`) 하나이고 결과는 모두 `pickerFinished`로 받는다(빈 목록 = 취소).
  - 받는 즉시 사진(`printPhotoLoader`)과 Live Photo의 쌍 영상(`printMotionLoader`, 흐름 폴더 `tmp/ChalNaMotion/pick-<uuid>/`)을 뒤에서 읽는다. 식별자 키라 다시 고르기가 목록 전체를 보내도 새 사진만 읽는다. 확인 화면은 2열 격자에서 Live Photo를 소리 없이 반복 재생하고(`MotionPlayerView`, 동작 줄이기에서는 누를 때만), 일반 사진은 ‘사진 · 멈춰 있어요’로 보인다. 여기서 고친다: `바꾸기`는 그 자리만 한 장짜리 선택기로 바꾸고, 3장보다 적으면 실선 `사진 추가` 칸이 모자란 장수까지 더 고르게 하며(만들기 버튼은 `N장 더 골라 주세요`로 잠긴다), 3장이면 점선 `한 장 더`가 4번째를 더한다(이미 고른 사진은 무시). `다시 고르기`는 지금 고른 사진을 미리 고른(`preselectedAssetIdentifiers`) iOS 선택기를 열어 빼거나 더한다. 닫기(✕)는 홈이다. `이 사진으로 만들기`는 읽은 사진과 쌍 영상을 `FilmStillFeature.State(photos:clips:)`로 넘긴다 — 일반 사진은 `nil` 항목, 못 받은 Live Photo는 항목이 없어 편집기를 열 때 다시 읽는다. 흐름 폴더는 전체 화면을 닫을 때(`disappeared`) 지운다 — 흐름 뷰는 `Group`이 아니라 `ZStack` 한 겹에 `onDisappear`를 붙인다(`Group`의 수정자는 안의 뷰마다 붙어 확인 → 편집 전환에서 불릴 수 있다).
  - **완성 알림**(`PhotocardDoneAlert`): 라이브 포토카드를 사진 앱에 저장하거나 공유 화면에서 보내면(`State.isPhotocardDone` = 사진 입력 ∧ (`saveStatus == .saved` ∨ `shared`)) 편집기 위에 직접 그린 알림이 뜬다 — 만든 카드(영상 카드는 만든 영상을 소리 없이 반복, 동작 줄이기에서는 대표 장면), `완성되었습니다`, 저장·공유 안내, `홈으로` 하나. 공유는 보냈는지 알아야 해서 `ShareLink` 대신 시스템 공유 화면(`PhotocardShareSheet`, `completionWithItemsHandler`)을 띄우고, 보내지 않고 닫으면 편집기에 남는다(2026-12-17 사용자 결정 ‘공유해도 알림이 뜨게’). 공유 화면은 SwiftUI `.sheet` 에 넣지 않고 공유 버튼 뒤의 `UIViewController` 가 `present` 한다 — 공유 화면은 스스로 닫히는데, 시트 안에 두면 SwiftUI 표시 상태와 어긋나 두 번째 공유에서 라이브 포토카드 전체 화면까지 닫혔다(UI 테스트 실측). iOS 26 에서는 공유 버튼에서 펼쳐지는 팝오버라 닫기 버튼이 없고 바깥을 눌러 닫으며, `비디오 저장` 같은 동작은 버튼이 아니라 셀(`actionGroupCell`)이다. `홈으로`가 흐름 전체를 닫아 홈으로 돌아간다. 시스템 알림은 사진을 넣을 수 없어 직접 그렸고, 바탕(`scrim`)이 편집기를 가리며 `isModal`이다. 2026-12-16 사용자 결정 ‘만들어지면 완성되었습니다라는 사진과 함께 홈으로’. 필름의 사진·영상 저장은 그대로 편집기에 남는다.
  - **홈의 포토카드 줄**: 사진 앱에 저장했거나 공유한 라이브 포토카드는 앱 보관함에도 한 부 남는다(`FilmStillFeature.archivePhotocard` → `@Dependency(\.photocardArchive)`). 내보낸 것과 같은 파일이다 — 영상이면 만든 MP4, 사진이면 정지 인화 JPEG. 저장은 `FilmLibrary.SwiftDataPhotocardArchive`(SwiftData `Photocard`, 필름과 같은 `ModelContainer`, 파일은 `Documents/photocards/<id>.jpg|mp4` — `FileStorage.PhotocardStorage`)이고, 편집기를 닫으면 임시 영상이 지워지므로 복사·기록은 분리된 작업으로 끝까지 한다. 홈은 `photocardReader`를 구독해 `라이브 포토카드 N장` 가로 줄을 보이고(필름이 없어도 보인다), 누르면 `PhotocardViewer`(전체 화면, 영상은 소리 없이 반복, 공유·앱 보관본 삭제)가 열린다. 사진 앱의 사본은 지우지 않는다. 홈의 스크롤 막대는 모두 숨긴다(`scrollIndicators(.hidden)`).
  - 사진별 상태(칸 구도 `cellFramings`, 사진별 색감 `gradeOverrides`, Live Photo 쌍 영상 `motion.clips`, 반복 구간 `motion.trims`)는 **순서가 아니라 `PrintPhotoSet.Photo.id`를 키로 둔다** — 순서 바꾸기·교체·빼기·추가에도 상태가 사진을 따라간다. 렌더러에 넘기는 합본은 `State.renderStrip`이 그때그때 조립한다.
  - 묶음을 바꾸면 `revision`이 오르고 효과마다 `source.update(photos)`로 렌더러 묶음을 먼저 바꾼다(`FilmStillRenderer.update(photos:)`는 같은 묶음의 더 새 판만 받는다). 교체·추가는 편집기 안에서 `PrintPhotoPicker`를 다시 띄우고 `printPhotoLoader`로 읽는다. 사진은 모두 긴 변 1920px(`PrintPhotoInput.maxSide`)로 읽는다.
  - 배치는 `PrintLayoutGeometry` 순수 함수 하나다(3장 6가지·4장 8가지 모양, 채우기/전체 보기, 칸 사이 14px, 점수 = 넓이 × 균형^0.25, 넓이 40% 미만 후보는 숨김). 정지 렌더·움직이는 인화·미리보기 칸 터치 영역·배치 후보 썸네일이 모두 이 함수를 쓴다. 칸 구도는 `PrintCellFraming`(확대 1~4배, 두 축)이고 기본값은 예전 합본의 가운데 맞춤과 같다. 같은 비율 사진의 `세 줄` 채우기는 예전 합본과 같은 이미지다(`PrintLayoutRendererTests`).
  - **사진 위치는 필름의 `화면 조정`과 같은 전체 화면 `위치 조정`(`PrintPhotoAdjustView`)에서만 바꾼다.** 미리보기 칸을 누르거나 사진 탭의 `위치 조정`으로 연다. 한 손가락으로 밀고 두 손가락으로 벌리며, 3분할 격자·칸 가운데 붙기·두 번 탭 초기화가 있고 `적용`할 때만 `photoAdjusted(id:_:)`를 한 번 보낸다. 칸은 항상 꽉 찬다(1배 미만·넘친 양 밖으로 밀기 없음). 화면의 사각형(`PrintPhotoAdjust.photoRect`)이 렌더러 변환과 같은지는 `PhotoAdjustTests`가 잠근다. 예전처럼 미리보기 칸에서 바로 끌면 세로 스크롤과 다투고 손가락마다 JPEG를 다시 만들어 늦게 따라왔다.
  - **표지**(`PrintCover`, 표지 탭 `PrintCoverControls`): 라이브 포토카드는 `먹지 · 백지 · 팔레트 · 색 고르기`(`PrintPaper.photocard`)이고 **먹지로 시작한다**. `없음`은 흰 종이와 같아서 없앴다(2026-12-17 사용자 결정 ‘표지 색상 커스텀, 기본 먹지, 없음 삭제’). 그래서 라이브 포토카드에는 칸 사이 인화지 색 칩(`PrintPaperChips`)이 나오지 않고, 표지 없는 ‘내 사진 스타일’은 그 인화지 색의 표지(흰색 → 백지, 검정 → 먹지)로 적용한다. 필름은 `없음`(장면을 가장자리까지 채움)이 남아 `PrintPaper.film`이고 기본값도 그대로 `없음`이다. `색 고르기`(`custom`)는 iOS 색 선택기(`UIColorPickerViewController` — 격자·스펙트럼·슬라이더·16진수·스포이트·저장한 색)를 아래 절반 시트로 띄우고, 고르는 동안 색이 카드에 바로 칠해진다(`coverColorChanged`, 100ms 묶어 렌더). 선택기는 `.sheet`가 아니라 버튼 뒤의 `UIViewController`(`PrintPaperColorPicker.Anchor`)가 누른 순간 `present` 한다 — 표시 요청을 화면 갱신에 맡기면 표지를 바꾸며 다시 그려질 때 요청이 사라졌고, 팝오버가 시트로 바뀐 경우에는 카드가 어두워져 아이폰은 처음부터 `pageSheet`다(UI 테스트 실측). 처음 색은 강조색 #913A2C이고, 다른 종이로 바꿔도 고른 색(`PrintCover.color`, sRGB로 바꿔 범위 밖은 자름)은 남아 다시 `색 고르기`를 누르면 이어서 쓴다. 제목·구분선 색은 종이와 WCAG 대비가 큰 쪽(`PrintCover.ink(on:)`)이다. ‘내 사진 스타일’에는 `custom`일 때만 `RRGGBB`(`coverColor`)로 저장한다.
  - 색감 탭의 범위(`gradeScope`)를 사진 하나로 고르면 그 사진만 바뀐다. ‘내 사진 스타일’은 모든 사진의 색감만 저장하고, 적용하면 사진별 색감을 지운다.
  - **길이 조절**(`LivePhotoTrimView`): Live Photo 칸을 고르면 사진 탭에 `길이 조절`이 생기고, 필름의 `동영상 자르기`(`ClipTrimView`)와 같은 `ChalNaTrimStrip`으로 쌍 영상의 반복 구간을 고른다. 쌍 영상이 아직 없으면 `trimPending`으로 먼저 읽고(`printMotionLoader`), 못 읽으면 `trimFailed` 문구를 보인다. 최소 길이는 `LivePhotoTrimRange.minimum` = 1.4초(최소 주기 30 + 겹침 12 프레임)이고, 전체와 한 프레임 이내면 `nil`(전체)로 저장한다. `완료`하면 그 구간으로 영상을 다시 만든다. 화면의 길이 표시는 고른 구간을 가장 가까운 0.5초로 맞춘, 실제로 반복할 주기다(`LivePhotoTrimRange.loopSeconds`). 구간은 사진 id 키라 순서를 바꿔도 따라가고, 교체·빼기하면 지워지며 ‘내 사진 스타일’에는 넣지 않는다. 렌더러는 `MotionRequest.trims`를 `MotionClip.frames(trim:frameCount:)`로 프레임 범위로 바꿔 칸의 반복 범위로 쓴다(대표 순간이 구간 밖이면 구간 안으로 당겨진다).
  - 사진 줄(`PhotoTray`)의 순서 바꾸기는 **시스템 끌어 놓기**(`onDrag`·`onDrop` + `DropDelegate`)다. `LongPressGesture().sequenced(before: DragGesture())`는 편집기 세로 `ScrollView` 안에서 끌기 쪽 값이 한 번도 오지 않고 취소됐고, 끄는 도중 `scrollDisabled`를 바꾸는 것도 제스처를 취소했다(실측). UI 테스트에서 놓기는 놓기 전에 1.5초 머물러야 전달된다.
- **움직이는 인화**(설계: `docs/plans/2026-12-14-moving-print.md`, 저장소에 강제 추가된 유일한 `docs/` 파일)는 인화지·글자는 멈추고 사진 칸 안 장면만 반복하는 MP4를 만든다. 필름은 미리보기 좌상단 칩(기본 꺼짐, ‘내 사진 스타일’에 저장하지 않음)으로 켠다. **라이브 포토카드는 칩이 없고 늘 켜져 있다**(2026-12-16 사용자 결정 ‘라이브 포토카드에서 동영상은 항상 재생되어야 한다’) — `State(photos:)`가 `motion.isOn`을 켠 채 시작하고 `motionToggled`는 필름에서만 받는다. 편집기를 열면 정지 미리보기와 동시에 못 받은 쌍 영상을 받는다(`needsMotionClips`). **라이브 포토카드는 편집하는 동안 완성 영상을 미리 만들지 않는다**(2026-12-17 사용자 결정) — 미리보기는 정지 인화의 칸마다 그 Live Photo 영상을 `AVPlayerLooper`로 소리 없이 반복 재생하고(`PrintLiveCells`, 칸·구도·색감은 정지 렌더와 같은 `PrintLayoutGeometry.rects`·`PrintPhotoAdjust.photoRect`·`FilmGrade.apply`, `길이 조절` 구간만 반복. 색감은 `LiveCellPlayerView.gradedComposition`이 프레임마다 읽고, 쌍 영상의 회전은 AVFoundation 이 먼저 적용한다 — `LiveCellCompositionTests`가 90° 돌려 기록한 영상으로 잠근다), 영상은 저장·공유를 누른 순간 `motion.pending`(`.save`/`.share`)을 두고 만든 뒤 이어서 저장하거나 공유 화면을 띄운다. 만드는 동안은 편집을 잠그고(`canEdit`) 닫기만 된다. 만든 영상은 편집하기 전까지 다시 쓴다. 상태 줄의 `· N초 영상`은 만들기 전에 쌍 영상 프레임 수(`motion.frames`, `FilmStillSource.clipFrames`)로 렌더러와 같은 규칙으로 계산한다(`State.plannedMotionSeconds`). 필름은 그대로 편집할 때마다 영상을 만들어 `MotionPrintPlayer`로 재생한다. 동작 줄이기에서는 두 미리보기 모두 재생 버튼을 눌러야 돈다.
  - 정지 인화와 영상은 같은 배치 `PrintComposition`(필름 한 컷 `fullFrameComposition`, 합본 `stripComposition`)을 쓴다. 정지 JPEG는 대표 프레임으로 `composition.image` 한 번, 영상은 프레임마다 같은 함수다 — WYSIWYG가 구조로 보장된다.
  - 반복 계산은 `MotionLoop`(30fps · 최대 90 · 최소 30 · **0.5초(15프레임) 단위** · 겹침 6~12), 필름의 장면 전환 찾기는 `MotionRangeFinder` 순수 함수다. 필름 장면의 주기는 쓸 수 있는 길이 안에서 가장 긴 0.5초 배수이고, 다음 단계에 닿도록 겹침을 12에서 6까지 줄인다. **Live Photo 칸의 주기는 그 영상(또는 `길이 조절` 구간)의 길이를 가장 가까운 0.5초로 맞춘 값이다**(`MotionLoop.livePeriod`, 1~3초) — 2026-12-16 사용자 결정 ‘영상 길이는 영상들 길이의 5초 이상 최소공배수(1.5초와 3초면 6초)’. 예전에는 겹칠 프레임을 떼고 내려서 3초 Live Photo가 2.5초로 돌았고 영상이 늘 5초였다. 주기 뒤에 6프레임 이상 남지 않으면 주기를 줄이지 않고 머무름 이음매(`MotionLoopPlan.Seam.hold`, 끝 프레임이 처음 0.4초 동안 흐려지며 넘어가고, 반올림으로 늘어난 몫은 끝 프레임에 머문다)로 잇는다(`MotionLoop.livePlan`). **칸마다 자기 주기로 돌고 영상 한 바퀴는 주기들의 최소공배수다**(`MotionLoop.timing`). 0.5초 단위라 최소공배수는 최대 30초(900프레임 = lcm(30, 45, 60, 75, 90))이고 **어느 칸도 줄이지 않는다** — 인스타그램 스토리가 영상 길이만큼 보이므로 Live Photo가 한 바퀴 내내 끊기지 않고 돈다. 파일은 **5초 이상**(`MotionLoop.minimumLength` = 150)이 되도록 한 바퀴를 이어 붙인다(`repeats` = ⌈150 / 한 바퀴⌉). 상태 줄은 `· N초 영상`(파일 길이, `MotionPrintOutput.Page.frames`)이고 검사 도구는 `5초 이상`을 확인한다. 한 바퀴가 칸 주기보다 길면 `MotionCellStream`이 주기마다 읽기를 다시 연다(읽기는 앞으로만 진행한다).
  - **영상이 있는 칸만 움직인다.** 반복할 영상이 없는 칸(Live Photo가 아닌 사진, 쌍 영상을 못 받은 Live Photo, 1.4초 미만 필름 장면)은 정지 인화 그대로 멈춰 있다. 2026-12-16 사용자 결정으로 예전의 확대·축소(`MotionDrift`)를 없앴다 — 실기기에서 ‘Live Photo 영상 대신 칸이 커졌다 작아졌다만 한다’로 보였다. 라이브 포토카드는 결과에 Live Photo가 없으면 사진(JPEG)으로 만들고(`canMove`), 멈춘 칸의 번호는 `stillPhotoNumbers` 안내 문구로 알린다. 받은 Live Photo 영상이 하나도 없으면(사진 확인 화면에서 넘어온 일반 사진의 빈 항목은 받은 것으로 치지 않는다) `motion.loadFailed`로 정지 인화를 내보내고 상태 줄의 `다시 시도`(`retryTapped`)로 다시 받는다. 받은 것으로 기록하지 않으므로 사진을 바꾸거나 `길이 조절`을 열 때도 다시 받는다. 움직이는 칸이 없는 장(짧은 필름 장면뿐)은 3초 한 바퀴의 멈춘 영상이다. 쓰기는 `FilmStillRenderer+Motion`이 한 바퀴를 H.264로 인코딩한 뒤 필요하면 패스스루로 이어 붙인다.
  - **색**: 출력에 BT.709 태그를 붙이고 `CVImageBufferCreateColorSpaceFromAttachments`로 만든 색 공간으로 렌더한다. `CGColorSpace.itur_709`나 sRGB 수치 그대로는 재생 화면이 정지 JPEG보다 밝아진다. 겹침은 sRGB 부호화 값에서 섞는다(선형광에서 섞으면 겹침 끝에서 밝기가 한 번에 떨어진다).
  - 영상은 정지 렌더가 끝난 뒤에만 만들고(`renderMotion`, 라이브 포토카드는 `motion.pending`이 있을 때만), 편집하면 `stopMotion`으로 취소·폐기한다. 버튼 문구·상태 줄·저장 경로는 `State.isMotionOutput` 하나로 고른다.
  - 라이브 포토카드는 **전체 화면**(`fullScreenCover`, `PhotoPrintPresentation`) 안에서 iOS 선택기 → 사진 확인 → 편집 → 완성 알림으로 넘어가고, 처음 선택기의 취소·확인 화면의 닫기·완성 알림의 `홈으로`로 홈에 돌아간다. 편집기 안의 교체·추가도 iOS 선택기(`PrintPhotoPicker`, 보관함 미지정)를 전체 화면으로 띄운다.
  - 사진 입력의 Live Photo는 `PrintPhotoSet.livePhotos`(`PickedPrintPhoto` — `NSItemProvider` 를 감싼 `@unchecked Sendable`)로 기억하고, 사진 확인 화면에서 받지 못한 것은 편집기를 열 때 `printMotionLoader`(앱 셸이 `PhotosService.PrintLivePhotoMotion` 주입, 읽기 권한 없이 `PHLivePhoto` 전송)로 쌍 영상을 꺼낸다. 대표 순간은 쌍 영상의 `still-image-time` 메타데이터다.
  - 저장은 `videoWriter`(한 장)·`videosWriter`(필름의 세 장 따로, `VideoBatchWriter`가 먼저 모두 검사)다. 임시 파일은 `tmp/ChalNaMotion/<편집기>/<요청>/`이고 렌더러 해제와 앱 시작(`MotionPrintFiles.removeAll`)에서 지운다.
  - **영상은 눈으로 볼 수 없으므로 `scripts/motion-print-inspect.swift`로 검사한다**(DEBUG 빌드는 MP4 옆에 `layout.json`·`poster.jpg`를 남긴다). `MotionPrintRendererTests`는 `TEST_RUNNER_MOTION_INSPECT_DIR`를 주면 결과를 복사해 두므로 그 폴더에 검사 도구를 `--layout ... --strict`로 돌린다.

### 촬영 안내 (Live Photo 찍는 법)

- 설계는 `docs/plans/2026-12-15-live-photo-guide.md`다. 홈 내비게이션 바 오른쪽의 전구 버튼(`home.livePhotoGuide`, 설정 왼쪽)이 `HomeFeature`의 `.livePhotoGuideRequested` delegate를 내고, `AppFeature`가 `Path.livePhotoGuide`를 스택에 올려 `LivePhotoGuideView`를 **푸시**한다(시트 아님, 닫기는 시스템 뒤로 가기). `LivePhotoGuideFeature`는 상태·동작이 없는 스택 칸이다. 뷰와 리듀서는 `FilmStillFeature`에 있어 편집기에도 같은 안내를 붙일 수 있다.
- 카메라 그림은 Apple의 화면 그림을 쓰지 않고 SwiftUI로 직접 그린다(`LivePhotoGuideCamera.swift`). 그림은 글자 크기 설정에 따라 커지지 않고, 노란색은 그림 전용 토큰 `ChalNaColor.liveIndicator` 하나다.
- iOS 26부터 카메라의 Live Photo 버튼 자리와 색이 달라서 `LivePhotoGuide.CameraStyle`이 그림과 2단계 도움말을 고른다. ‘잘 찍는 법’ 그림의 시간표는 순수 타입 `LivePhotoGuide.CaptureLoop`이고 `FilmStillFeatureTests/LivePhotoGuideTests`가 숫자로 검사한다. 동작 줄이기에서는 `LIVE` 표시가 떠 있는 `stillTime`의 멈춘 그림을 보인다.
- 문구는 스펙의 출처 표에서 확인한 사실만 쓴다. `ChalNaUITests/LivePhotoGuideUITests`는 홈의 전구 버튼 → 안내 화면 → 뒤로 가기의 도달성, 가장 큰 글자에서 뒤로 가기와 첫 그림이 화면 안에 있는지, 영어·일본어 제목을 확인한다.
- **홈의 필름 목록은 `ScrollView` 바로 아래의 `LazyVStack` 하나다**(대표 필름 · 이전 필름 줄이 모두 그 직계 자식, 구역 간격은 줄의 위쪽 여백). `VStack` 안에 `LazyVStack`을 따로 두면 그 높이가 어림값으로 남아, 필름 12편에서 목록 아래에 둔 줄이 마지막 필름 자리에 놓였다가 화면이 다시 그려질 때 아래로 밀려났다(안내가 목록 끝의 줄이던 때 실측). 목록 아래에 줄을 더할 때는 같은 스택에 넣는다.

### 런타임 흐름 (반드시 숙지)
1. `ChalNaApp`(`@main`) `init` 에서 **Firebase 설정 + TCA dependency override + 저장 언어 적용(`AppLanguageStore` 초기화) + 구 설정 키 정리(`RemovedSettingsCleanup.run()`)**:
   - `GoogleService-Info.plist`(번들: `ChalNa/Resources/`)가 있으면 `FirebaseApp.configure()` 후 `FirebaseAnalyticsTracker`, 없으면 `NoopAnalyticsTracker` 로 `prepareDependencies { $0.analyticsTracker = ... }`.
   - 하나의 `ModelContainer(for: Film.self)`를 생성해 FilmLibrary와 SwiftUI에 전달한다. 열기 실패 시 보관함 열기 오류를 표시한다.
2. `ContentView` → `RootView`. `RootView`는 TCA `Store`(AppFeature)를 `@State`로 만들고, `EditSession` 은 `@Dependency(\.editSession)`(liveValue 싱글턴)에서 얻어 environment 로도 주입한다 — **Reducer 와 View 가 같은 인스턴스를 공유**.
3. **네비게이션**: `NavigationStack(path: $store.scope(state: \.path, action: \.path))`. `AppFeature`의 `Path` enum(`mediaPicker`/`timeline`/`export`/`filmDetail`/`clipAdjust`)이 스택 케이스. 설정(`settings`)은 스택이 아니라 `RootView` 의 `fullScreenCover` 로 뜬다. 루트는 `home`(Scope).
4. **전환 트리거(delegate 패턴)**: 자식 Feature 는 `Action.Delegate` enum 으로 네비게이션 인텐트를 선언하고(예: MediaPicker 의 `.selectionConfirmed(clips:title:)`), 리듀서가 비즈니스 로직 결과로 `.send(.delegate(...))` 를 방출 → `AppFeature`가 `case .path(.element(id:action:.mediaPicker(.delegate(...))))` 매칭으로 `state.path.append/removeAll` 수행. 화면 전환을 수반하는 기능 액션은 리듀서에서 처리한다.
5. **편집 상태 전달**: 선택한 `[Clip]`·제목·회전(`rotations`)·박스 자막(`labels`)·크롭 변환(`transforms`)은 Route payload 나 TCA State 가 아니라 **`EditSession`에 실어** MediaPicker → Timeline → Export 로 흘려보낸다. View 는 `@Environment(EditSession.self)`, Reducer 는 `@Dependency(\.editSession)` 로 접근 (예: AppFeature 가 `selectionConfirmed` delegate 를 받으면 `editSession.replace(clips:title:)` 후 Timeline push).
6. **AppMode / devMock**: `App/AppMode.swift`의 `AppMode.current` 가 DEBUG + `CHALNA_APP_MODE=devMock` 일 때 `.devMock`. `AppFeature`가 MediaPicker push 시 소스를 `.photoLibrary` ↔ `.devFixtures(BundledDevMediaSource())`로 분기.
7. Push 화면은 `NavigationStack`의 기본 뒤로 가기를 사용한다. 탐색 액션은 제목과 시스템 심볼을 갖춘 `ToolbarItem`으로 제공해 iPhone Duo의 시스템 세로 바에도 배치될 수 있게 한다.

### 부팅 화면 ‘셔터’

- 런치 화면은 `ChalNa/Resources/LaunchScreen.storyboard`(Info.plist `UILaunchStoryboardName`)이고 **글자 없는 종이색**(`ChalNaColor.bg`)이다. `SplashView`(앱 셸)의 첫 프레임(`progress` 0)이 같은 그림이라 넘어가는 순간이 보이지 않는다. 색이 어긋나지 않게 `ChalNaShutterTests.testLaunchStoryboard_IsPlainPaper` 가 스토리보드 XML 을 읽어 대조한다.
- 순서: ‘찰나’가 나타남(0.25초) → 읽을 틈(0.35초) → 조리개 날개 여섯 장이 돌면서 가운데로 닫힘(0.40초) → 닫힌 채 0.08초, **이 사이에 화면이 먹색으로 뒤집히고 이름이 앱 언어의 이름으로 바뀜** → 날개가 다시 열림(0.52초) → 볼 틈 0.45초 → 홈으로 0.35초 겹침.
- **이름**: 닫히기 전은 어느 언어에서나 ‘찰나’(`Text(verbatim:)`)이고, 다시 열린 뒤는 **앱에서 고른 언어**의 이름이다(문자열 카탈로그의 `부팅 화면의 앱 이름` 항목 — 한국어 `찰나`, 영어 `ChalNa`, 일본어 `ひととき`. 그 나라 App Store 의 이름을 쓰며, 앱 안의 다른 일본어 문구는 그대로 `ChalNa` 다). 고른 적이 없으면 기기 언어를 따른다. `SplashView` 는 `ContentView` 안에서 `RootView` 의 형제라 `\.locale` 환경값을 받지 못한다 — `Text` 에 키를 넘기면 기기 언어를 따라가서, 기기가 한국어이고 앱 언어만 영어일 때 ‘찰나’로 남았다(실측). 그래서 `String(localized:bundle: AppLocalization.bundle)` 로 고른 언어의 번들에서 직접 읽는다.
- **날개는 실제 조리개 모양이다.** 배치는 순수 타입 `ChalNaShutter` — 날개마다 안쪽 모서리가 둥근 초승달이고(반지름 `edgeRadius` 인 원 `edgeCircle` 의 바깥이 날개, 구멍은 그 원들이 겹치는 자리), 여섯 장이 닫히는 동안 52° 돌면서 화면 모퉁이에서 사선으로 감겨 든다. 날개마다 다음 번호 날개 밑으로 들어간다. 시간표는 `ChalNaShutterTimeline`, 그림은 `ChalNaShutterView`(`Animatable`, `Canvas`), 색은 `ChalNaShutterPalette` 다. 날개는 끝에서 뿌리로 어두워지고, 위에 놓인 날개의 그림자를 받고, 모서리에 가는 빛이 걸린다. 날개 모양(`bladePath`)은 사각형에서 원을 뺀 것이라 **짝홀 채우기**로 그린다. 움직임 값 `progress` 는 `.linear` 로 올리고 굴곡은 시간표가 만든다. 세 타입은 `Components/` 에 파일 하나씩이다.
- **값은 두 번에 나눠 올린다**(`SplashView`): 0 → `ChalNaShutterTimeline.flipProgress`(다 닫힌 한가운데, 화면이 뒤집히는 값), 그 움직임의 `completion` 에서 → 1. 한 번에 올리면 화면이 뒤집히는 것을 가려 주는 틈이 80ms 뿐이라, 프레임이 그보다 길게 밀리면 다 닫힌 그림을 건너뛰고 열린 구멍 안에서 바탕이 바뀐다. 나눠 올리면 첫 움직임의 끝값(다 닫힌 그림)이 반드시 한 번 그려진다.
- `ChalNaShutterTests` 가 날개가 화면을 다 덮는지, 닫히는 동안 가려진 자리가 다시 드러나지 않는지, 모서리가 둥근지, 돌면서 닫히는지, 화면이 다 닫힌 사이에만 뒤집히는지를 숫자로 잠근다. `ChalNaShutterRenderTests.testShut_BladesHideTheFlip` 은 뒤집히기 직전과 직후의 그림이 픽셀까지 같은지 본다.
- ‘동작 줄이기’에서는 날개 없이 두 화면을 서서히 겹친다(`movesBlades: false`). 이름은 앞 절반에 사라지고 뒤 절반에 나타나 두 이름이 겹쳐 보이지 않는다.
- **그림은 화면 밖에서 렌더해 본다.** `TEST_RUNNER_SHUTTER_INSPECT_DIR=<폴더>` 를 주고 `DesignSystem` 스킴의 테스트를 돌리면 `ChalNaShutterRenderTests` 가 움직이는 순서대로 PNG 를 남긴다. DEBUG 빌드에서 `CHALNA_SPLASH_HOLD=<초>` 는 부팅 화면을 붙잡아 둔다(`ChalNaUITests/SplashUITests` 가 뒤집힌 뒤의 이름과 홈 도달을 확인한다 — 기기 언어와 앱 언어가 다른 경우, 앱 언어를 고른 적이 없는 경우 포함). 날개 수를 바꿔 보려면 `ChalNaShutterView(blades:)` 로 렌더한다(기본은 `ChalNaShutter.bladeCount` 6 이고, 검사 프레임 `four-*.png` 가 네 장짜리다).

### 모델 / 영속화 경계
- **`Clip`** (`Models/Clip.swift`) — 편집 세션의 in-memory **value type(struct)**, SwiftData 아님. 필드: `id·kind·capturedAt·duration·preset·thumbnailData·videoURL·locationNote·displaySize`. `videoURL == nil` 이면 해당 클립 번호를 알리고 합성을 중단한다. `displaySize`는 `preferredTransform` 적용 후 표시 사이즈(출력 캔버스/정렬용).
- **`Film`** (`Models/Film.swift`) — `@Model`(SwiftData) 라이브러리 단위. mp4 는 `Documents/films/<id>.mp4` 로 복사하고 모델엔 **상대 경로(`movieFilename`)**만 둔다(앱 재설치 시 절대 경로가 바뀌므로 — `movieURL` computed 로 복원). 표지 썸네일은 `@Attribute(.externalStorage)` 이고, 내용은 첫 클립 원본이 아니라 **합성 결과 mp4 의 첫 프레임**이다 — FilmLibrary가 FilmCover로 첫 프레임을 추출하고, 기존 필름의 누락되거나 비율이 다른 표지는 지연 복구한다.
- **`FileStorage` 모듈의 `FilmStorage`** 가 파일 IO 담당: `importMovie(from:filmID:)`(temp → `films/<uuid>.mp4`, 상대경로 반환), `deleteMovie(filename:)`, `moviesDirectoryURL`.
- **`ThumbnailPreset`** — 12종 여행 톤 그라디언트 enum(`view()`로 SwiftUI 뷰). `Clip.thumbnailView()`(`Clip+Thumbnail.swift`)는 실사 썸네일이 있으면 그걸, 없으면 preset 그라디언트를 fallback 으로 그린다.
- **`SampleData`** — Preview/Test 용. `jejuTimeline`(8개 Clip), `groupedByDay()` 헬퍼 등.

## 서비스 레이어 & 의존성 주입
- TCA 리듀서는 `@Dependency`로 프로토콜 또는 `@DependencyClient`를 받는다. 앱 셸이 실제 구현을 조립하고 테스트는 대역을 주입한다. 생성 버튼을 누르면 횟수를 한 번 예약하고, 합성 후 앱 보관과 사진 앱 저장을 독립적으로 수행한다.
  - `CompositionClient` (`compositionClient`) — liveValue 가 `AVFoundationCompositionService` actor 를 래핑.
  - `PhotoLibraryClient` (`photoLibraryClient`) — 권한/PHAsset 조회/Live Photo 추출/저장 등 클로저 묶음. live 헬퍼 함수들이 구현.
  - `AnalyticsTrackerKey` (`analyticsTracker`) — 기본 live/test/preview 모두 `NoopAnalyticsTracker`, 실제 Firebase 주입은 `ChalNaApp.init`의 `prepareDependencies`에서.
  - `ExportQuotaClient` (`exportQuotaClient`, AppCore) — `reserveExport`/`redeem`. liveValue 가 UserDefaults 기반 `ExportQuotaUserDefaults` 를 래핑. `ExportFeature` 가 소비.
  - `SupportMailDraft` (SettingsFeature)는 문의 제목과 원문, 기본 메일 앱으로 넘길 URL을 준비한다. 발송은 사용자가 직접 결정한다.
- 무거운 구현은 **`actor`** (`AVFoundationCompositionService: CompositionServicing`, `BundledDevMediaSource: DevMediaSourcing`). 프로토콜로 추상화한다. `MockPhotoLibraryService`(+`PhotoLibraryServicing`)는 PhotoKit 통합 전 스텁으로 현재 참조가 0건인 죽은 코드다 — 새 코드가 여기 기대지 않게 한다.
- 진행률/스트리밍은 **`AsyncStream`** 으로 래핑 (예: `CompositionService`의 `export()`가 `AsyncStream<ExportEvent>` 반환 — `.progress/.completed/.failed`).
- 완성 리듀서는 `@Dependency(\.filmComposer)`를 통해 합성 진행 이벤트를 구독한다.

### Analytics
- `AnalyticsTracker` 프로토콜: `log(_:)`, `setUserProperty(_:forName:)`. 구현은 `FirebaseAnalyticsTracker` / `NoopAnalyticsTracker`.
- 이벤트는 `AnalyticsEvent` enum 으로 타입 안전하게 정의 (`name`=Firebase snake_case, `parameters`=dict). 추가 이벤트는 여기 case 로.
- Feature 에서 `@Dependency(\.analyticsTracker)` 로 받아 `analytics.log(.exportStarted(clipCount:))` 형태로 호출.

## Photos 프레임워크 원칙
- 시스템 선택기에는 PHPickerViewController를 사용하고 미디어 원본과 권한은 PhotosService에서 처리한다.
- **`PickedMediaLoader`** — PHPicker 결과(`NSItemProvider`/`PHPickerResult`)에서 직접 추출: Live Photo 는 `PHLivePhoto` → paired video, 일반 비디오는 `loadFileRepresentation` → temp 복사. 썸네일·촬영일·길이·displaySize 메타도 로드.
- `PHAsset` 재조회가 필요하면 `PHAsset.fetchAssets(withLocalIdentifiers:)`. Live Photo 비디오는 `PHAssetResource`의 `.pairedVideo`/`.fullSizePairedVideo` 우선.
- **`DevMediaSourcing`** (`BundledDevMediaSource` actor, `PhotosService/Sources/DevMediaSource.swift`) — devMock 전용. 번들 `DevFixtures` mp4 4개를 고정 ID(`dev-jeju-sea` 등, 파일명이 곧 asset ID)로 제공. 실패는 `DevMediaError`(LocalizedError).

## 비디오 합성 원칙
- **출력은 30fps, 비율은 스토리 9:16 또는 피드 4:5**(`FilmOutputAspect`). 타임라인 기준 좌표는 9:16 으로 고정하고 최종 프레임 비율만 고른다(피드는 폭 × 5/4 높이). 설정에서 해상도 4K(폭 2160), Full HD(폭 1080), HD(폭 720)를 고르며(스토리 기준 2160×3840 · 1080×1920 · 720×1280) 기본값은 Full HD다. 기본 프레이밍은 aspectFill 센터 크롭(`ClipTransform.fill`)이지만 **사용자 확대·축소·이동에 제약이 없다** — scale < 1 로 줄이거나 캔버스 밖으로 밀어낼 수 있고, 드러나는 여백은 **검정**이다(합성은 `ChalNaVideoCompositor` 의 불투명 검정 베이스, 프리뷰는 `ChalNaColor.canvas`). `ClipTransform.minScale`/`maxScale`(0.1 / 10)은 UX 한계가 아니라 **산술 안전 가드**이며 적용 지점은 `ClipTransform.sanitized` 하나다 — 프리뷰(`ClipFraming.resolvedRect`)와 export(`AVFoundationCompositionService.transform`)가 둘 다 이걸 경유한다(예전엔 export 만 clamp 하는 비대칭이 있었다). 과거의 `ClipFraming.clampedOffset`/`maxOffsetFraction` 은 삭제됐다 — identity 로 남기지 않은 이유는 아무것도 안 하는 clamp 가 호출부 독자에게 제약이 아직 있다고 잘못 알리기 때문이다. 배치 기하 SSOT 는 여전히 `ClipFraming`(Models)이고 프리뷰·조정 화면·export 가 공유한다(WYSIWYG). 사용자 크롭 조정은 `EditSession.transforms`.
- `AVMutableComposition` + `AVMutableVideoComposition`. 모든 트랙 조작은 **`CompositionService` actor 내부에서만**.
- 익스포트는 `AVAssetExportSession` + `AsyncStream<ExportEvent>`로 진행률 폴링/래핑.
- 출력 영상의 자동 시간/날짜 라벨은 `CATextLayer`로 합성하며 **시스템 기본 폰트 bold** 를 쓴다. 번들 커스텀 폰트는 없다(구 KERISKEDU 는 제거됨 — `UIAppFonts` 키 자체가 사라졌다).
- **자동 시각/날짜 라벨에는 사용자 설정이 없다.** 항상 표시되고, 위치·크기·불투명도 전부 `LabelLayout`(Models)이 갖는 고정값이다 — 합성과 프리뷰(`AutoLabelsOverlay`)가 이 하나를 공유해 WYSIWYG 를 맞춘다.
  - 위치: **우측 하단 고정**. 시각(`timeFontFraction 0.045`, 1080 기준 ≈49px)이 위, 날짜(`dateFontFraction 0.030`, ≈32px)가 아래로 쌓이고 둘 다 우측 정렬(`stackGapFraction 0.010`, 여백 `paddingFraction 0.04`).
  - 불투명도: `LabelLayout.opacity` = **0.75** 로 시각·날짜 공통.
  - 9구역 위치 체계(`LabelPosition`)·`LabelSettings`/`LabelKind` 모델·[설정 → 라벨] 화면 전체가 삭제됐다. 그래서 `CompositionServicing.export` 에는 `labelSettings` 파라미터가 없다 — 라벨을 끌 방법이 없으므로, 합성 픽셀 테스트는 샘플 지점이 라벨 박스를 피하는 것으로 격리한다. **그 회피는 주석의 손계산이 아니라 `LabelText.stampRect` 계산으로 검증한다**(`expectClearOfAutoLabelStamp`) — 예전엔 세 파일에 좌표를 손으로 적어둬서, 라벨 기하를 바꾸면 "컴포지터가 틀렸다"는 엉뚱한 메시지로 실패했다.
  - 설정 항목은 **영상 저장 위치 · 언어 · 문의·신고 · 영상 해상도**이고, 찰나 스튜디오 진입 행이 따로 있다.
- **사용자 박스 자막(`ClipLabel`)의 스타일은 `hasBackground` 로 갈린다** — `true`(기본) = 흰 배경 + 검정 글씨 + 검정 테두리, `false` = 배경·테두리 없는 흰 글씨(장식 없음). **패딩은 ON/OFF 항상 동일하게 유지한다.** 근거는 두 개다. ① **합성**(`customLabelOrigin`)은 `textSize`(패딩 제외)만으로 중심을 정하고 `makeCustomLabelLayers` 가 패딩을 대칭으로 더하므로, 패딩과 무관하게 박스 중심 = 텍스트 중심이 항상 성립한다(`CustomLabelLayoutTests.customLabelLayers_ToggleKeepsTextFrame` 이 `textLayer.frame` 동일성으로 잠근다). ② **자동 축소의 판정 대상이 패딩 포함 박스 폭**이라, 패딩이 갈리면 ON/OFF 에서 축소 결과 폰트가 갈린다. **에디터 쪽 근거는 사라졌다** — 예전엔 좌상단 `anchorCorner` 가 `@State` 단일 출처여서 "코너가 고정된 채 패딩이 달라지면 중심이 옮겨간다"가 실제 위험이었지만, 지금 `LabelEditorView` 는 **정규화 중심 `anchorCenter`** 를 배치 단일 출처로 쓰므로 패딩이 달라져도 라벨이 움직이지 않는다(저장 좌표계와 같아 커밋 역산도 없다).
  - **문구가 길면 폰트가 자동 축소된다.** 라벨 박스(패딩 포함)의 좌우가 캔버스 폭의 **92%**(양쪽 각각 4%, `LabelLayout.paddingFraction` 재사용) 안에 머물도록 줄인다. 하한은 **8px**이고, 거기서도 넘치면 넘침을 허용한다(초장문 방어). **`ClipLabel.sizeFraction` 은 사용자 의도로 그대로 저장하고 덮어쓰지 않는다** — 실제 렌더 폰트는 `renderedSizeFraction`/`fontPx(canvasHeight:)` 로 파생되므로, 문구를 짧게 고치면 원래 크기로 복귀한다. 세로 맞춤은 없다(자막은 1줄).
  - **폰트·실측·축소 SSOT 는 `Models.ClipLabelMetrics` 하나다.** 판정은 출력과 같은 기준 캔버스(1080×1920)에서 하고 **비율**을 돌려주므로 프리뷰(작은 박스)와 합성이 근사치가 아니라 **정확히 같은 비율**을 쓴다. 예전엔 같은 실측 코드가 `LabelAnchorMath.textSize`·`ClipLabelText.measuredSize`·`CompositionService.measureCustomText` **3곳에 복제**돼 있어 한쪽만 고쳐도 컴파일·테스트가 조용히 통과했다.
  - **기울기(`ClipLabel.rotationRadians`)는 출력 영상에 반영된다** — 시계방향 +, −180°…180° 자유 회전, 0° 스냅 ±3°(`rotationSnapRadians`). 부호 규약은 `previewRotation`(SwiftUI)·`layerRotationTransform`(CALayer) **두 파생값에만** 둔다: 오버레이 부모 레이어가 `isGeometryFlipped = true` 라 호출처마다 부호를 손으로 맞추면 두 경로가 조용히 어긋난다. 실측 결과 `CGAffineTransform(rotationAngle: +θ)` 가 시계방향으로 보여 SwiftUI 와 부호가 일치했다(반전 불필요) — 이 방향은 `ClipLabelRotationTests` 가 오버레이 비트맵 픽셀 **차분**으로 잠근다(절대 기울기를 재면 우측 하단 자동 라벨이 편향을 만든다). **자동 축소는 회전 전(unrotated) 박스 폭 기준**이고, `ClipLabelMetrics.fittedSizeFraction` 이 회전을 인자로 받지 않아 구조적으로 그렇다 — 회전된 바운딩이 캔버스를 넘는 것은 허용한다(회전할 때마다 폰트가 흔들리는 것이 더 나쁘다).
  - 합성에서 회전은 **컨테이너 레이어 없이** 배경·텍스트 두 레이어에 **같은 아핀**을 건다. `bgLayer` 중심 = `origin + textSize/2` = `textLayer` 중심 이 항등식으로 성립하고 CALayer 변환이 자기 `anchorPoint`(기본 중심) 기준이라 컨테이너와 결과가 같기 때문이다(`ClipLabelRotationTests.rotatedBackgroundAndTextShareCenter` 가 잠근다). **`frame` 을 모두 세팅한 뒤 마지막에** transform 을 건다 — 비항등 transform 이 걸린 레이어에 `frame` 을 대입하는 것은 동작이 정의되지 않는다.
  - 라벨 편집은 **`[문구 입력] → [위치·배경·크기]` 2스텝**이다(`LabelEditorView` 의 `Step.text`/`.style`) — 진입은 기존 라벨 재편집이어도 항상 문구 스텝부터이고, 문구를 비운 채 저장하는 것이 라벨을 지우는 유일한 경로다. 문구 스텝의 `[다음]` 은 상단바가 아니라 **키보드 바로 위**에 있고, `[다음]` 을 누르지 않고 **키보드를 내려도** 자동으로 스타일 스텝으로 넘어간다(트리거는 "키보드 높이가 0" 하나뿐 — 이중 발화·종료 중 전환·초기 프레임 세 가지를 가드한다). `ToolbarItemGroup(placement: .keyboard)` 는 이 화면(`NavigationStack` 없는 `fullScreenCover` 콘텐츠)에서 **아무것도 렌더하지 않는다**(커버 루트·포커스 TextField 양쪽에 붙여 실측: XCUITest 요소 덤프가 `toolbars=0`) — 그래서 `KeyboardObserver.height` 로 직접 올리는 SwiftUI 바를 쓴다. UIKit `inputAccessoryView` 로 내려가지 않은 덕에 바 스타일도 토큰으로 잡힌다.
  - 크기 조절(슬라이더·두 손가락 핀치)과 회전은 **라벨 중심을 고정**한다. 예전 명세는 "좌상단 코너 고정 · 우하 확장"이었는데, 핀치 도입과 함께 중심 고정으로 통일했다 — 배치 단일 출처가 정규화 중심이라 이 성질이 계산이 아니라 구조로 보장된다. 크기 슬라이더와 핀치는 같은 `sizeFraction` 을 공유해 서로 동기화된다.
- **라벨 오버레이 비트맵은 캔버스 전체가 아니라 라벨이 덮는 사각형만** 렌더한다(`stampBounds`). 1080×1920 RGBA 는 장당 ≈8MB 인데 `videoComposition.instructions` 가 클립별 오버레이를 **전부 선반영**해 export 내내 붙들고 있어서, 캔버스 전체로 만들면 30클립 vlog 가 ≈240MB 를 동시 유지한다. 코너 스탬프만 있으면 이 박스는 ≈200×121(≈97KB)다. 같은 "시각+날짜+자막" 조합은 `OverlayKey` 캐시로 그림 하나를 공유한다.
  - **서브렉트를 만들 땐 컨텍스트를 translate 하지 말 것.** `isGeometryFlipped` 의 뒤집기 기준이 그리기 컨텍스트를 따라가면서 결과가 완전히 빈 이미지가 된다(실측). 대신 레이어를 서브렉트 기준으로 평행이동한다 — **`frame` 대입이 아니라 `position` 이동**이다(회전이 걸린 레이어에 `frame` 대입은 동작이 정의되지 않는다. `position` 이동은 transform 과 무관하게 정의돼 있고 항등 변환에서는 `frame` 평행이동과 결과가 같다).
  - **크롭 박스는 `layer.frame` 을 읽지 않고 y-up 사각형 배열을 받는다**(`stampBounds(yUpRects:renderSize:)`). 박스 자막은 회전이 걸릴 수 있고, 비항등 transform 이 걸린 레이어의 `frame` 이 바운딩을 어떻게 반영하는지에 의존하면 **회전된 라벨 모서리가 잘린다** — 그래서 `customLabelStampRect` 가 회전 바운딩을 직접 계산한다. 잘림 없음은 `CompositorLabelTests.testCompositor_RotatedLabel_AreaPreserved_NotClipped` 가 실제 export 프레임의 흰 픽셀 **면적 보존**으로 확인한다(45° 회전은 축 정렬 영역을 벗어나므로 좁은 사각형으로 재면 잘림이 없어도 수가 줄어든다).
- 프리뷰와 합성이 **같은 폰트·같은 문자열**이어야 WYSIWYG 가 맞는다. 그래서 로케일 해석·시각/날짜 포매터·폰트·실측이 전부 **`LabelText`(Models)** 한 곳에 있고, 합성(`CompositionService`)과 프리뷰(`AutoLabelsOverlay`)가 같은 함수를 부른다. 예전엔 이 넷이 두 모듈에 바이트 단위로 복제돼 있었고 동기화 수단이 주석뿐이라, 한쪽만 고쳐도 컴파일·테스트가 조용히 통과했다. DesignSystem 은 최하단 모듈이라 CompositionService 가 볼 수 없으므로 **Models 가 유일하게 가능한 공유 지점**이다(`LabelLayout` 기하가 이미 거기 있는 것과 같은 이유).

## 에러 처리
- `throws` 사용, `Result` 타입은 지양(Swift 6).
- 도메인 에러는 **`LocalizedError` 채택 enum** (예: `ExportError`, `DevMediaError`). 사용자 표시 메시지는 `errorDescription`으로 분리.

## 코드 컨벤션
- 타입 추론이 명확하면 타입 생략, 공개 API 는 명시. `self.` 는 클로저/이니셜라이저 외 생략.
- 간격과 패딩은 뷰에서 정한다. 사진집 주요 화면은 좌우 24pt를 기준으로 가용 폭에 맞춘다.
- 한국어 주석 OK, 식별자는 영어. 한 파일 = 한 타입 (긴밀히 결합된 small helper 는 예외).

## 디자인 시스템

사진을 가장 크게 배치하고 각 화면의 주요 행동을 하단 또는 펼친 화면의 작업 패널에 둔다. 색·글자·반경은 공용 토큰을 사용한다.

### 파일 레이아웃
```
DesignSystem/Sources/
├─ BundleAccessor.swift  (`Bundle.module` 접근자 — 디렉터리 없이 루트에 있고 소비자 0건)
├─ Tokens/      ChalNaColor · ChalNaTypography · ChalNaRadius · ChalNaShadow · ChalNaMotion · ChalNaLayout
│               ChalNaShutterPalette (부팅 화면 날개 색)
├─ Components/  ChalNaButton · ChalNaBottomBar · ChalNaCanvas · ChalNaCard · ChalNaListRow(+Divider)
│               ChalNaNavBar · ChalNaNavAction · ChalNaTag · MediaThumb · ChalNaTextField
│               ChalNaTextArea · ChalNaSlider · ChalNaEmptyState · ChalNaNotice
│               ChalNaProgressBar · ChalNaToast · ChalNaBlockingOverlay · ChalNaTrimStrip · ChalNaShutter  (19개)
├─ Modifiers/   View+ChalNaScreen · +ChalNaScrollHairline
│               +ChalNaHitTarget · +ScrollProgress
├─ Icons/       ChalNaIcon (SF Symbols 24종 — 구 Lucide 커스텀 패스는 Task 5 에서 제거)
└─ Showcase/    DesignSystemShowcaseView
```

### 색상과 서체

종이 배경은 `bg` (#F8F6F0), 주요 글자와 기본 버튼 면은 `textPrimary` (#211F1C), 선택과 강조는 `accent` (#913A2C)다. 본문 보조색은 `textSecondary` (#655F58)다. 출력 영상의 검은 여백과 흰색 시각 표시는 `canvas`와 `onMedia`를 사용한다. 정확한 역할별 값은 `ChalNaColor.swift`, 대비 검사는 `ChalNaColorContrastTests`에서 관리한다.

`ChalNaTypography`는 iOS 내장 Apple SD Gothic Neo를 사용한다. 기본 크기는 display 36, screenTitle 28, title 22, headline 16, body 16, label 14, caption 12pt이며 UI에서 Dynamic Type에 맞춰 조절한다. 합성물의 시각과 자막은 Models의 픽셀 단위 지표를 미리보기와 공유한다.

### 모서리와 화면 배치

`ChalNaRadius`의 xxs·xs·sm·md·lg는 2·4·6·12·20pt다. 주요 버튼은 모서리 6pt, 최소 높이 48pt다. 가용 너비 700pt 이상의 가로 화면에서 `ChalNaLayout.isSplit`을 사용해 두 열로 배치한다. 타임라인은 펼친 세로 화면에서 클립을 두 열로 보여 준다.

### Motion — `ChalNaMotion`
`.fast`(easeOut 0.15s — 선택·눌림·표시/숨김 같은 상태 토글) · `.standard`(easeInOut 0.24s — 레이아웃 이동·페이드) · `.spring`(response 0.35 / damping 0.85 — 크롭 리셋(`ClipAdjustView.resetToCenterCrop`)의 센터 크롭 스냅백, 오버슛 없는 기존 검증값 유지. 러버밴드는 이 브랜치에서 삭제됐고 현재 유일한 소비자다).

### Shadow — `ChalNaShadow` + `View.chalNaShadow(_:)`
플로팅 요소의 그림자는 `ChalNaShadow.floating`을 사용한다. 일반 화면은 종이 배경과 표면 색, 구분선으로 영역을 구분한다.

### Core Components
| 컴포넌트 | 사용 예 |
|---|---|
| 버튼 | `Button{}.buttonStyle(.chalNa(.primary, size: .lg, fillWidth: true, destructive: false))` — variant `primary/secondary/ghost`, size `lg(48)/md(44)/sm(36)`, `destructive: Bool` 하나로 파괴적 색(danger)까지 컴포넌트가 결정. 축약 `.chalNaPrimary/.chalNaSecondary/.chalNaGhost` |
| 탐색 헤더 | 화면 제목은 `navigationTitle`로 지정한다. 주요 탐색 액션에는 `ToolbarItem`과 `Button(_:systemImage:action:)`을 사용한다. |
| 캔버스 | `ChalNaCanvas(aspect: 9/16) { box in ... } overlay: { box in ... }` — Timeline 프리뷰(`PreviewPanel`)·ClipAdjust·LabelEditor·Export 커버(`ExportView`) 네 곳이 공유하는 WYSIWYG aspect-fit 박스(기하 SSOT `ChalNaCanvasGeometry.fittedBox`). **내부에서 이미 fit 하므로 바깥에서 `.aspectRatio` 로 다시 감싸지 않는다**(무한 높이 컨테이너에서 오동작) |
| 카드 / 리스트 | `ChalNaCard(padding:showsBorder:) { ... }` · `ChalNaListRow.navigate/.toggle/.slider/.check(...)`(팩토리로만 생성, `private init`) + `ChalNaListDivider()`. `.toggleVerbatim` 은 유일 소비자였던 라벨 설정 화면과 함께 삭제됐다 — `.check(verbatimTitle:)` 만 verbatim 변형으로 남는다 |
| 태그 / 썸네일 | `ChalNaTag("LIVE", variant: .live, icon: .film)`(구 `ChalNaChip` 대체) · `MediaThumb(state:size:aspect:) { ... }`(구 `ClipThumbCard`/`LiveBadge` 대체, 6개 상태) |
| 상태 표시 | `ChalNaEmptyState(icon:title:message:actionTitle:action:)` · `ChalNaNotice(icon:title:message:)` · `ChalNaProgressBar(progress:tint:height:)` · `view.chalNaToast(message:onDismiss:)`(모디파이어 — 화면은 내부 `ChalNaToast` 를 직접 쓰지 않는다. 유일한 직접 호출은 Showcase 견본) · `ChalNaBlockingOverlay(...)` — 뒤 세 개는 `ChalNaShadow.floating` 을 공유 |
| 입력 | `ChalNaTextField(...)` · `ChalNaTextArea(placeholder:minHeight:text:)` · `ChalNaSlider(...)` |
| 하단바 / 화면 | `ChalNaBottomBar { ... }`(`safeAreaInset(edge: .bottom)` 에 넣어 쓴다) · `someView.chalNaScreen()`(배경 `ChalNaColor.bg` 풀블리드) · `.chalNaScrollHairline(progress:)`(구 `chalNaHeaderBar`·`+ChalNaTopBar` 대체 — 헤더 hairline 만 남고 배경 페이드는 제거됨) |
| 아이콘 | `ChalNaIcon(.play, size: 20, weight: .semibold)` — 24종, 내부 구현이 **SF Symbols 로 통일**(Task 5, 구 Lucide 커스텀 패스 제거). `@ScaledMetric(relativeTo: .body)` 로 `size` 를 스케일해서 옆 텍스트·Dynamic Type 을 그대로 따라간다 |

**Task 26 에서 삭제된 컴포넌트/토큰**(문서·코드 어디서도 새로 참조하지 않는다): `ChalNaChip` · `ClipThumbCard`/`ClipThumbState` · `ChalNaNavigationBar` · `ChalNaHeaderActionButtonStyle` · `View+ChalNaTopBar`. `ChalNaBottomSheet` 는 그보다 앞선 Task 12 에서 이미 삭제됐다.

### 금지 사항 — `scripts/design-lint.sh` 가 6개 규칙으로 정적 검사한다
- `Color(hex:)`/`Color(red:green:blue:)` **직접 호출 금지** — `ChalNaColor.*` 사용 (hex 이니셜라이저는 토큰 정의 내부 전용).
- `.font(.system(...))` 직접 호출 금지 — `ChalNaTypography.*` 경유. (예외는 세 파일 — 글리프 크기를 지정하는 `ChalNaIcon.swift`, 합성 픽셀과 맞춰야 하는 라벨 박스 `ClipLabelText.swift`·`LabelEditorView.swift`. 아래 "디자인 토큰 적용 예외" 참고.)
- `.cornerRadius(15)` 같은 리터럴 금지(콜론형·UIKit 대입형·베어 모디파이어 전부 포함) — `ChalNaRadius.*`.
- `Color.white`/`.white` 하드코딩 금지 — `ChalNaColor.textPrimary` 또는 `.onAccent` 사용.
- `Color.black`/`.black` 하드코딩 금지 — `ChalNaColor.canvas`/`.scrim`/`.onMediaDark` 등 역할 토큰 사용. 흰색 규칙의 대칭 규칙: 값이 검정인 토큰(`canvas` 등)을 역할과 무관하게 범용 검정으로 갖다 쓰는 것도 이 규칙을 우회하진 못한다 — grep 은 토큰 이름이 아니라 최종 리터럴 값을 보지 않으므로, 하드코딩 자체가 없어야 규칙을 통과한다.
- `UIColor(named:)` 금지 — 번들 조회가 조용히 실패한다(과거에 검은 띠 버그를 만들었다). UIKit 에서 색이 필요하면 `UIColor(ChalNaColor.bg)` 처럼 SwiftUI `Color` 를 감싼다.
- `UIFont` 직접 참조 금지 — 자동 시각/날짜 라벨은 `Models.LabelText.uiFont(px:)`, **박스 자막**은 `Models.ClipLabelMetrics.uiFont(px:)`(시스템 light) 경유다. 둘 다 합성·프리뷰가 공유하는 SSOT 이고, 이 통합으로 `CompositionService` 의 `UIFont` 직접 참조(구 `overlayCustomUIFont`)는 사라졌다 — 이제 예외가 없다. 이 규칙은 프로즈일 뿐 `design-lint.sh` 의 6개 규칙에는 들어 있지 않다.
- **`scripts/design-lint.sh` 가 위 6종을 정적 검사한다. 커밋 전에 실행한다.**

**6개 규칙 전부 현재 0건**이지만 전부가 순수 코드 정리의 결과는 아니다 — 규칙 1(`.font(.system(`)의 0 은 코드 정리 + 아래 "디자인 토큰 적용 예외"의 **정당한 파일 예외 2건**(`ClipLabelText.swift`·`LabelEditorView.swift`) 덕분이고, 나머지 규칙의 0 은 대부분 코드 정리만의 결과다. 스크립트는 주석 인식(comment-aware)이라 주석 전용 줄은 제외하지만 코드 뒤 trailing 주석은 계속 검사한다 — 반대로 위반 줄 전체를 주석으로 감싸면(그 시점엔 죽은 코드) 스킵되는 건 알려진 한계다. 예외 목록의 근거는 문서가 아니라 스크립트 자체(`scripts/design-lint.sh`)를 단일 출처로 본다. **파일 단위 예외는 그 파일에 실제 매치가 있을 때만 등록한다** — 매치가 없는 예외(죽은 예외)는 그 파일에 새로 들어오는 진짜 위반을 영구히 가리는 눈가림용 구멍이 된다(과거 `LabelEditorView.swift`·`ClipLabel.swift`·`ThumbnailPreset.swift`가 흰색 규칙에 죽은 예외로 남아 있다가 제거된 사례). 다만 현재 스크립트에도 죽은 예외가 3개 남아 있다 — 규칙 1 의 `DesignSystem/Sources/Tokens/`, 규칙 2 의 `Models/Sources/ColorHex.swift`, 규칙 3 의 `ChalNaIcon.swift`(규칙 3 은 저장소 전체 매치가 0). 이 규칙들을 손댈 때 같이 정리한다.

### 디자인 토큰 적용 예외 (근거 있는 리터럴)
`design-lint.sh` 의 하드코딩 관련 규칙들(`Color(hex:)`·흰색/검정 하드코딩, 라벨 박스 파일 2건은 `.font(.system(` 도)이 파일 단위로 예외 처리하는 대상이다:
- **라벨 박스 픽셀 일치** — `ClipLabelText.swift`(TimelineFeature). 화면 라벨이 합성(`CATextLayer`)의 `UIFont` 측정값·색과 픽셀 단위로 일치해야 해서, Dynamic Type 에 따라 스케일되는 역할 토큰을 쓸 수 없다. **박스 자막의 색 리터럴은 이 파일의 `ClipLabelBoxPalette` 한곳에만 둔다** — `LabelEditorView.swift` 는 이 헬퍼를 호출하므로 색 리터럴이 없고, 그래서 규칙 5(검정) 예외에서 **제거됐다**(폰트 규칙 1 예외는 `.font(.system(size: fontPx, ...))` 때문에 유지된다). 매치 없는 예외는 그 파일에 새로 들어오는 진짜 위반을 영구히 가린다.
- **콘텐츠 그라디언트** — `ThumbnailPreset.swift`(12종 여행 톤 그라디언트, `Color(hex:` 40건). Models 이고 UI 크롬이 아니라 콘텐츠이므로 인터페이스 팔레트 규율 밖이라 `Color(hex:)` 규칙의 예외다. 같은 규칙에 등록된 `ColorHex.swift`(그 hex 헬퍼)는 이니셜라이저 *정의* 만 있어 매치 0건인 죽은 예외다 — 정리 대상.

`MediaThumb.swift` 는 과거 흰색 규칙에 예외로 있었으나, 실제 매치는 프로덕션 코드(고스트 슬롯 그라디언트)가 아니라 `#Preview` 데코 샘플 색이었다 — 문서 근거 자체가 틀렸던 죽은 예외라 Preview 색을 바꿔 매치를 없애고 예외를 뗐다.

### 접근성 — Dynamic Type 상한
`RootView` 의 전역 상한(`.dynamicTypeSize(...DynamicTypeSize.accessibility1)`)은 **`.sheet`/`.fullScreenCover` 경계를 넘어 전달되지 않는다** — SwiftUI 환경값이 프레젠테이션 경계에서 다시 시작되기 때문이다(Task 25 실측: 기본 16.0pt에서 상한 미적용 시 AX1 27.5pt를 지나 AX5 53.0pt까지 커짐, 상한 적용 후 34pt 미만). 개발 언어·기본 텍스트 크기로 테스트하면 이 누락은 전혀 보이지 않는다.

**그래서 `.sheet`/`.fullScreenCover` 로 뜨는 화면마다 그 안에서 상한을 다시 걸어야 한다.** 프레젠테이션 지점은 2026-12-14 기준 10개 파일 20곳이라 목록을 여기 적지 않는다 — `grep -rnE '\.sheet\(|\.fullScreenCover\(' Modules ChalNa/Sources --include='*.swift'` 로 찾고, 상한은 호출부 클로저나 표시되는 뷰 본문(`StudioView`·`FilmStillView` 처럼) 중 한 곳에 있으면 된다. **새 `.sheet`/`.fullScreenCover` 를 추가할 때마다 반드시 같은 상한을 붙인다** — 잊으면 조용히 새는 버그가 된다.

> **상한은 프레젠테이션 *콘텐츠* 에 걸어야 한다 — 띄우는 쪽 뷰에 걸면 안 된다.** 즉
> `.sheet { Foo().dynamicTypeSize(...) }` 이지 `.sheet { Foo() }.dynamicTypeSize(...)` 가 아니다.
> 후자는 컴파일도 되고 경고도 없지만 경계를 넘지 못하므로 아무 효과가 없다 — 이 규칙에서
> 실수하기 가장 쉬운 지점이고, 기본 텍스트 크기 테스트로는 구별되지 않는다.
>
> `UIActivityViewController`·`PHPickerViewController`·`ShareLink` 처럼 프로세스 밖에서 뜨는
> 시스템 UI 는 상한 대상이 아니다(걸어도 무효). `.alert`·`.confirmationDialog` 도 제외 —
> 상한을 걸 수 없고 시스템이 자체 스크롤을 제공한다.

## 테스트
- 서비스/모델은 **Swift Testing**(`@Test`/`#expect`)으로 작성, `SampleData` 활용. actor/Client 는 프로토콜 + `testValue` 로 격리.
- 모델·서비스를 직접(예: `ClipFraming.resolvedRect`, `AVFoundationCompositionService().export(clips:)`) 테스트하거나, 필요 시 TCA `TestStore` 사용 가능(현재 5개 테스트 파일이 쓴다).
- UI 는 스냅샷 대신 `#Preview` 적극 활용 (각 뷰 상태별).
- 2026-12-14 기준 유닛 테스트 타겟 10개의 `@Test` 선언 수(소스 정적 집계, 총 **529**): `FilmStillFeature` 119 · `CompositionService` 96 · `AppCore` 83 · `TimelineFeature` 76 · `PhotosService` 51 · `ExportFeature` 29 · `MediaPickerFeature` 26 · `DesignSystem` 21 · `SettingsFeature` 20 · `FilmDetailFeature` 8. 별도로 `ChalNaStudioTests` 2 · UI 테스트(`ChalNaUITests`) `func test` 45. 파라미터화 테스트는 실행 시 케이스가 늘어나므로 실행 출력과 다를 수 있다 — 기준선을 옮겨 적을 때는 `ChalNa-Workspace` 실행 출력을 세어 맞춘다. 예전 기재값(8개 스위트·187 케이스, 2026-08-25)은 FilmStillFeature·FilmDetailFeature 타겟 추가 전 수치다.

## 검증 방법 (시뮬레이터 / UI 테스트 노하우)
다크 리디자인 사이클에서 실제로 시간을 잡아먹은 함정들이다. 다음 사람이 또 반복하지 않도록 적어둔다.

- **`simctl` 은 탭·타이핑을 못 한다.** 화면 조작이 필요한 검증은 XCUITest 로만 가능하다(합성 터치·키보드 둘 다 있음). 버튼 없이 특정 화면을 스크린샷하려면 `ContentView` 의 `AppMode.isShowcase` 분기를 그 화면에 맞춰 임시로 바꾸고 `SIMCTL_CHILD_CHALNA_APP_MODE=showcase xcrun simctl launch <device> ios.inho.ChalNa` 로 실행한 뒤 되돌린다.
- **`simctl launch` 에 환경변수를 넘길 땐 `SIMCTL_CHILD_` 접두사가 필요하다.** `--CHALNA_APP_MODE devMock` 같은 인자는 조용히 무시된다(`AppMode` 가 `ProcessInfo.processInfo.environment` 를 읽으므로). XCUITest 에선 `app.launchEnvironment["CHALNA_APP_MODE"] = "devMock"` 을 쓴다.
- **`xcrun simctl ui <device> content-size` 는 이 앱엔 적용되지 않는다** — 강제한 xxxLarge 스크린샷이 기본값과 바이트 단위로 동일하게 나온 적이 있다(재부팅 후에도). 코드에서 `.environment(\.dynamicTypeSize, ...)` 로 강제해야 한다.
- **`print()` 는 UI 테스트 중 `xcodebuild` stdout 도 unified log 도 타지 않는다** — 매 렌더링마다 찍는 무조건 print 로 확인해도 매치 0건이었다. 대신 앱 컨테이너에 파일로 쓰고 호스트에서 `xcrun simctl get_app_container <device> ios.inho.ChalNa data` 로 읽는다. (Task 25 는 이 채널의 침묵을 "증거 없음"으로 잘못 해석해 결론을 철회한 적이 있다 — 침묵을 증거로 쓰지 않는다.)
- **`LocalizedStringKey` 에 카탈로그 항목이 없으면 한국어 키를 그대로 렌더링한다** — 개발 언어(한국어)로 테스트하면 안 보인다. `-AppleLanguages "(en)"` 로 한 번은 꼭 실행한다.
- **Xcode `#Preview` 캔버스에서 점(pt) 측정을 하지 않는다**(~0.583 pt/px 스케일 차이 관측) — 시뮬레이터에 설치 후 스크린샷하고, 표시 좌표 → 원본 좌표 환산을 거쳐서 계산한다.
- **`.aspectRatio(.fit)` 는 높이 제안이 무한(예: `ScrollView` 내부)이면 무한 높이로부터 너비를 유도해 오동작한다** — 높이가 유한한 컨테이너에선 상한으로만 작동해 무해하다. `ChalNaCanvas` 는 내부에서 이미 fit 하므로 바깥에서 다시 `aspectRatio` 로 감쌀 필요가 없다 — 유일한 예외는 `ExportView` 의 커버로, 높이 예산이 이미 유한한 자리에서 폭 상한(`.frame(maxWidth: 300)` + `.aspectRatio(9/16, .fit)`)을 걸기 위해 의도적으로 겹쳐 쓴 것이고 근거가 그 파일 주석에 있다. 높이 무제약 컨텍스트(`ScrollView` 등)로 이 조합을 복사하지 말 것.
- **devMock(`BundledDevMediaSource`) fixture 는 시각 검증 채널로 쓰지 않는다** — 실제 미디어(사진 라이브러리)와 차이가 커서, 여기서 관찰한 결과로 시각·기하 결론을 내리면 안 된다(사용자 지시). dev fixture 4개(`Modules/PhotosService/Resources/DevFixtures/*.mp4`)는 전부 `mdls`/`AVAssetTrack.naturalSize` 로 교차 확인한 **360×640 세로(9:16)** 라 1080×1920 캔버스와 **종횡비가 정확히 일치**한다(`fillScale = max(1080/360, 1920/640) = 3.0`) — 종횡비가 다양하게 섞이는 실제 사진 라이브러리와 여기가 가장 크게 갈리는 지점이다. 한때 이 불릿에는 `CropAdjustUITests` 스크린샷 체크포인트가 두 번의 독립 실행 모두 바이트 단위로 동일했다는 실측과 그 인과(옛 `maxOffsetFraction` 이 양축 모두 0 · 옛 핀치 클램프 `min(max(scale, 1.0), 4.0)`)가 적혀 있었지만, **그 두 제약은 자유 크롭 전환으로 삭제됐으므로 지금 코드에서는 재현되지 않는다** — 축소와 캔버스 밖 이동이 실제로 화면에 나타난다. 당시 기록은 `ChalNaUITests/CropAdjustUITests` 클래스 doc 에 과거형으로 남겨뒀다. 그래도 결론은 그대로다 — **devMock 은 시각 검증 채널이 아니므로**(위 사용자 지시), 이 UI 테스트는 도달성(reachability)·무크래시 스모크 테스트로만 취급한다. 실제 크롭·라벨 기하 가드는 유닛 테스트가 담당한다: `CompositionServiceTests/ClipFramingTests`(offset 이 clamp 없이 반영되는지, 축소가 전경을 캔버스보다 작게 만드는지), `CompositionServiceTests/CompositorRenderTests.testCompositor_ScaleBelowFill_LeavesBlackMargin`(실제 export 프레임을 픽셀 샘플링해 축소 여백이 검정인지 확인), `CompositionServiceTests/CustomLabelLayoutTests` + `CompositorLabelTests`(라벨 배경 ON/OFF 분기). 이 때문에 유닛 테스트 실행 명령에는 `-skip-testing:ChalNaUITests` 가 필요하다 — `ChalNa-Workspace` 스킴의 test 액션은 이를 지정하지 않으면 이 devMock UI 테스트까지 함께 돌린다.
- **이 저장소의 interactive shell(zsh)에서 `grep` 은 oh-my-zsh alias(`grep --color=auto --exclude-dir={.bzr,CVS,.git,.hg,.svn,.idea,.tox,.venv,venv}`)로 감싸져 있다** — 실체는 `/usr/bin/grep`(BSD grep, GNU 호환)이라 `-E` 확장 정규식은 정상 동작한다(`ugrep` 은 설치돼 있지 않다 — 한때 이 불릿이 `ugrep -G` 재정의라고 적었으나 `whence -v grep`·`which ugrep` 실측으로 틀렸음이 확인됐다). 실제 함정은 zsh 가 인용하지 않은 `--include=*.swift` 를 글로브로 해석해 `no matches found` 로 명령 전체를 중단시키는 것이니, 글로브를 닮은 인자는 반드시 인용한다. alias 의 `--exclude-dir`(`.git` 등)·`--color` 를 배제해야 할 때만 `command grep` 을 쓴다.

## 커밋 / PR
- 단계가 끝나면 커밋, 메시지 한국어 OK. Claude 가 커밋할 땐 변경 파일 요약을 한국어로.

> **참고**: 루트의 `AGENTS.md` 는 커밋 `062e8bb`(dark-redesign 사이클 시작 전, 2026-07-09)에서 "agent skill·임시 문서 등 불필요 파일 제거"의 일부로 **삭제됐다** — 이 브랜치에는 존재하지 않는다. 과거엔 이 문서의 미러본(앞부분 Codex workflow 노트만 추가)이었다. `main` 브랜치는 그 삭제 커밋을 포함하지 않는 별도 이력이라 아직 파일이 남아 있다.

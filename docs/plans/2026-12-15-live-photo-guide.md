# Live Photo 찍는 법 — 촬영 안내

> **상태: 구현 완료(2026-12-15).** 스펙 → Figma → 구현 순서로 진행했다.
>
> Figma: [촬영 안내 / Live Photo 찍는 법](https://www.figma.com/design/3tHbSyWi4pNhvurAPoyJGm/?node-id=318-2891) — 화면별 노드는 아래 "Figma"에 있다.

찰나의 움직이는 사진은 Live Photo의 3초를 쓴다. 그런데 Live Photo가 꺼진 채로 찍었거나, 셔터를 누르자마자 카메라를 내려서 뒷부분이 흔들린 사진이 많다. 홈에 **Live Photo 찍는 법** 안내를 두어 두 가지를 알려 준다.

1. **찍는 법** — 카메라 화면 위쪽의 Live Photo 버튼이 켜져 있는지 확인한다.
2. **잘 찍는 법** — 셔터를 누른 뒤 화면 위에 노란 **LIVE** 표시가 떠 있는 동안은 카메라가 아직 녹화 중이다. 표시가 사라질 때까지 그대로 든다.

## 목적

- 일반 사진만 찍던 사람이 Live Photo를 켜고 찍게 한다.
- 이미 Live Photo를 쓰는 사람이 앞뒤 1.5초까지 흔들림 없이 담게 한다. 그 3초가 그대로 움직이는 사진의 재료다.
- 카메라는 찰나 밖(시스템 카메라 앱)에 있으므로, 읽고 바로 따라 할 수 있게 짧게 쓴다. 한 화면을 한 번 훑어 끝나는 분량이다.
- 기기 안에서만 동작한다. 권한을 묻지 않고, 네트워크를 쓰지 않는다.

## 조사한 사실과 출처

안내 문구는 아래 사실만 쓴다. 출처에서 확인하지 못한 내용(야간 모드에서 Live Photo가 꺼지는지 등)은 넣지 않는다.

| 사실 | 출처 |
| --- | --- |
| Live Photo는 사진을 찍는 순간의 **1.5초 전후**를 함께 기록한다 | Apple 지원 [Live Photo 사진 촬영 및 편집하기](https://support.apple.com/ko-kr/104966) |
| 소리도 함께 기록한다(“전후 상황을 오디오와 함께 포착”) | Apple [iPhone 사용 설명서 — Live Photo 찍기](https://support.apple.com/ko-kr/guide/iphone/iph17471d6de/ios) |
| 찍는 순서: 카메라 → 사진 모드 → Live Photo 켜짐 확인 → 기기를 움직이지 않고 → 셔터 | Apple 지원 104966 |
| 꺼져 있으면 Live Photo 버튼에 **슬래시(빗금)** 가 있다. 기본값은 켜짐 | Apple 지원 104966 |
| **iOS 18**: Live Photo가 켜져 있으면 카메라 화면 **상단**에 버튼이 보인다. 버튼을 탭하면 꺼지고 빗금이 생긴다 | 사용 설명서 iOS 18판 |
| **iOS 26·27**: 버튼이 화면에 없을 수 있다. 카메라 제어 버튼을 탭하거나 **사진 모드를 위로 쓸어올려** `Live`에서 자동·켬·끔을 고른다. `설정 > 카메라 > 표시기 > Live Photo`를 켜면 화면에 항상 보인다 | 사용 설명서 iOS 26·27판 |
| iOS 27 화면: 표시는 화면 **위쪽 가운데**에 있고 켜지면 **노란색**이다 | Apple 지원 104966의 화면 그림 |
| 셔터를 누르면 노란 **LIVE** 표시가 뜨고, 누른 뒤 1.5초가 지나 녹화가 끝날 때까지 남아 있다 | [MacRumors](https://www.macrumors.com/how-to/live-photos-iphone-ipad), [iMore](https://www.imore.com/live-photos), 사용자 확인(2026-12-15) |
| 누르기 직전에도 손을 고정해야 한다. 찍자마자 기기를 내리지 않는다 | MacRumors, [iPhone Photography School](https://iphonephotographyschool.com/live-photos/) |
| 움직이는 피사체가 있는 장면에 잘 맞는다 | iPhone Photography School |
| `ProRAW`나 `HEIF 최대`가 켜져 있으면 Live Photo를 쓸 수 없다 | 사용 설명서(전 버전 공통 참고) |
| `설정 > 카메라 > 설정 유지 > Live Photo`가 켜져 있으면 마지막 켬·끔 상태가 유지된다. 꺼져 있으면 카메라가 Live Photo를 자동으로 다시 켠다 | Apple 지원 104966 |
| 사진 모드에서 셔터를 **길게** 누르면 동영상(QuickTake) 촬영이 시작된다 | Apple 사용 설명서 — QuickTake |

**그림은 직접 그린다.** Apple의 화면 그림은 저작물이라 앱에 넣지 않는다. 카메라 화면을 단순화한 그림을 SwiftUI로 그리고, Live Photo 버튼은 SF Symbols의 `livephoto`·`livephoto.slash`를 쓴다(이 기호는 Live Photo 기능을 가리킬 때만 쓸 수 있고, 여기 쓰임이 그렇다).

## 이름

| 언어 | 이름 |
| --- | --- |
| 한국어 | Live Photo 찍는 법 |
| English | How to shoot Live Photos |
| 日本語 | Live Photosの撮り方 |

‘Live Photo’는 Apple 표기를 그대로 쓴다(한국어·영어 `Live Photo`, 일본어 `Live Photos` — 기존 카탈로그와 같다).

## 사용 흐름

1. 홈의 **촬영 안내 줄**을 누른다. 빈 보관함에서는 안내 문구 바로 아래에, 필름이 있으면 목록 맨 아래에 있다.
2. 안내가 시트로 올라온다. 맨 위에 한 줄 요약, 이어서 **찍는 법**(그림 + 3단계), **잘 찍는 법**(움직이는 그림 + 4가지), **Live Photo가 켜지지 않을 때**(2가지) 순서다.
3. 아래로 훑어 읽고 **확인** 또는 닫기를 누르면 홈으로 돌아간다.

## 필수 기능

| 상황 | 기대 동작 |
| --- | --- |
| 진입 — 빈 보관함 | `ChalNaEmptyState` 아래에 촬영 안내 줄을 둔다. 영어·일본어의 ‘찰나’ 뜻 설명보다 위다 |
| 진입 — 필름이 있을 때 | 스크롤 내용의 맨 아래(이전 필름 목록 뒤)에 둔다. 펼친 화면(두 열)에서는 오른쪽 열의 맨 아래다 |
| 진입 — 불러오는 중·실패 | 줄을 보이지 않는다(보관함 상태가 먼저다) |
| 안내 줄 | `surface` 바탕의 모서리 6pt 카드. 왼쪽 Live Photo 기호, 제목 `Live Photo 찍는 법`, 설명 `셔터 앞뒤 1.5초까지 담는 요령`, 오른쪽 `>` . 줄 전체가 버튼이고 높이 64pt 이상 |
| 표시 | `.sheet`(큰 높이), 안에 `NavigationStack`. 제목은 `navigationTitle`(inline), 닫기는 다른 시트와 같은 `ToolbarItem(placement: .cancellationAction)`(`닫기`, `xmark`). 아래 고정 영역에 `확인`(primary, lg, 전체 폭) |
| 요약 | `Live Photo는 셔터를 누르기 1.5초 전부터 누른 뒤 1.5초까지, 3초를 소리와 함께 담아요.` |
| 찍는 법 그림 | 카메라 화면 그림. 위쪽 Live Photo 버튼을 흰 고리로 표시하고, 아래에 `켜짐`·`꺼짐` 두 상태를 나란히 보인다 |
| iOS 버전 | 실행 중인 iOS가 26 이상이면 버튼을 **위쪽 가운데·노란색**으로 그리고, 2단계 아래에 “버튼이 보이지 않으면…” 도움말을 붙인다. iOS 18이면 **오른쪽 위·흰색**으로 그리고 도움말을 붙이지 않는다 |
| 잘 찍는 법 그림 | 셔터를 누르면 노란 `LIVE` 표시가 떠서 1.5초 뒤 사라지는 모습을 반복한다. 그림 아래 띠는 `누르기 전 1.5초 · 셔터 · 누른 뒤 1.5초`이고 지금 위치가 움직인다. 뒤 절반은 노란색이다 |
| 동작 줄이기 | `accessibilityReduceMotion`이면 그림을 움직이지 않는다. `LIVE` 표시가 떠 있는 순간(누른 뒤 0.75초)에 멈춘 그림을 보인다 |
| 첫 번째 요령 강조 | `LIVE 표시가 사라질 때까지 그대로`는 네 요령 중 맨 위이고, 제목을 강조색으로 쓴다 |
| 큰 글자 | 시트 내용에 `...accessibility1` 상한을 건다(프레젠테이션 경계에서 상한이 끊긴다). 그림은 글자 크기에 따라 커지지 않고, 글은 줄바꿈된다 |
| 접근성 | 그림은 하나의 요소로 읽고 설명을 붙인다. 구역 제목은 머리말 특성이다. 단계는 `1단계, …`처럼 번호와 함께 읽는다. 안내 줄은 제목과 설명을 한 번에 읽는 버튼이다 |
| 언어 | 한국어·영어·일본어. 그림 안의 `LIVE`는 카메라 화면 글자 그대로라 번역하지 않는다 |
| 분석 | 안내를 열 때 `live_photo_guide_opened`(`source`: `home_empty` / `home`)를 남긴다 |
| 넓은 화면 | 글은 520pt, 그림은 420pt까지만 넓어지고 가운데에 놓인다 |

## 문구

### 찍는 법

| # | 한국어 |
| --- | --- |
| 1 | **카메라를 열고 사진 모드로 맞춰요.** |
| 2 | **화면 위쪽의 Live Photo 버튼을 확인해요.** 버튼에 빗금이 있으면 꺼진 상태예요. 눌러서 켜 주세요. |
| 2 도움말(iOS 26 이상) | 버튼이 보이지 않으면 사진 모드 글자를 위로 쓸어올려 Live를 켜세요. 설정 > 카메라 > 표시기에서 Live Photo를 켜 두면 버튼이 항상 보여요. |
| 3 | **셔터를 짧게 한 번 눌러요.** 길게 누르면 동영상 촬영이 시작돼요. |

### 잘 찍는 법

| 제목 | 설명 |
| --- | --- |
| LIVE 표시가 사라질 때까지 그대로 | 셔터를 누르면 화면 위에 노란 LIVE 표시가 떠요. 표시가 떠 있는 동안은 아직 녹화 중이에요. 사라질 때까지 카메라를 내리지 마세요. |
| 누르기 전에도 잠깐 멈추기 | 누르기 전 1.5초도 함께 담겨요. 구도를 잡고 하나, 둘 센 뒤 눌러 보세요. |
| 움직임이 있는 순간 고르기 | 파도, 바람에 날리는 머리카락, 웃는 얼굴처럼 움직이는 장면이 잘 어울려요. 이 3초가 찰나의 움직이는 사진이 돼요. |
| 소리도 함께 담겨요 | 셔터 앞뒤의 소리가 같이 녹음돼요. |

### Live Photo가 켜지지 않을 때

- ProRAW나 HEIF 최대가 켜져 있으면 Live Photo를 찍을 수 없어요.
- 꺼 둔 Live Photo가 계속 꺼져 있다면 설정 > 카메라 > 설정 유지에서 Live Photo를 확인해 보세요.

맨 아래 한 줄: `찍은 사진은 사진 앱에서 길게 누르면 움직임을 볼 수 있어요.`

영어·일본어는 `Localizable.xcstrings`에 같은 뜻으로 둔다. 설정 경로 이름은 Apple의 현지화 이름을 따른다(en `Settings > Camera > Indicators` / `Preserve Settings`, ja `設定 > カメラ > インジケータ` / `設定を保持`).

## 그림의 시간표

상수와 계산은 순수 타입 `LivePhotoGuide.CaptureLoop` 한곳에 둔다. 화면을 보지 않고 숫자로 검사할 수 있다.

| 이름 | 값 | 뜻 |
| --- | --- | --- |
| `lead` | 1.5초 | 셔터를 누르기 전 구간(실제 Live Photo와 같다) |
| `tail` | 1.5초 | 누른 뒤 구간. 이 동안 `LIVE` 표시가 떠 있다 |
| `rest` | 1.2초 | 표시가 사라진 뒤 다음 반복까지 쉬는 시간 |
| `period` | 4.2초 | `lead + tail + rest` |
| `stillTime` | 2.25초 | 동작 줄이기에서 멈춰 보이는 순간(누른 뒤 0.75초) |

`moment(at:)`는 경과 시간을 받아 `progress`(띠 위의 위치 0~1, 쉬는 동안 1), `isRecordingTail`(= `LIVE` 표시 여부), `shutterPressed`(누른 직후 0.2초)를 돌려준다. 음수와 `period`를 넘는 시간은 한 주기로 접는다. 그림은 초당 30번 이 값을 읽어 다시 그린다(`TimelineView`).

## 구조

- 안내는 `FilmStillFeature`에 둔다. 홈이 이미 이 모듈의 사진 시작 버튼을 쓰고 있고, 나중에 편집기 안에서도 같은 안내를 열 수 있다(기능 모듈끼리 서로 import하지 않는 규칙을 지킨다).
  - `LivePhotoGuide.swift` — 카메라 화면 종류(`CameraStyle`), 그림의 시간표(`CaptureLoop`). UI 없음
  - `LivePhotoGuideView.swift` — 안내 화면, `LivePhotoGuideRow`(홈의 줄), `LivePhotoGuidePresentation`(시트와 큰 글자 상한)
  - `LivePhotoGuideCamera.swift` — 카메라 화면 그림 두 가지
- `HomeFeature`는 `showsLivePhotoGuide` 상태와 `livePhotoGuideTapped` / `livePhotoGuidePresented(Bool)` 액션을 갖는다. 분석 이벤트는 리듀서가 남긴다.
- 카메라의 `LIVE` 노란색은 `ChalNaColor.liveIndicator`(#FFD60A) 한 곳에 둔다. 그림 전용이고 UI 강조색으로 쓰지 않는다.

## 정해 두지 않은 것

- **편집기 안의 진입.** 움직이는 사진을 켰는데 Live Photo가 아닌 칸이 있을 때(`…Live Photo 움직임이 없어 천천히 확대·축소돼요`) 옆에 같은 안내로 가는 링크를 두면 가장 필요한 순간에 닿는다. 편집기는 지금 라이브 포토카드 개편(`2026-12-15-photo-layouts.md`)으로 바뀌는 중이라 이번에는 넣지 않았다. 개편이 끝난 뒤 `LivePhotoGuidePresentation`을 그대로 붙이면 된다.
- **설정의 진입.** 홈에서 닿으므로 넣지 않았다.
- **카메라 바로 열기.** 시스템 카메라를 여는 공개된 방법이 없어 넣지 않았다.
- **홈 버튼 이름 변경**(사진 인화 → 라이브 포토카드)은 `2026-12-15-photo-layouts.md`의 범위다. 이 안내의 문구는 기능 이름 대신 ‘움직이는 사진’을 써서 이름이 바뀌어도 고칠 필요가 없다.

## 검증

- `FilmStillFeatureTests/LivePhotoGuideTests` — iOS 버전별 카메라 화면 종류, 시간표의 경계(셔터 직전·직후, 끝, 쉬는 구간, 접힘), 동작 줄이기 순간에 `LIVE` 표시가 떠 있는지.
- `ChalNaUITests/LivePhotoGuideUITests` — 빈 보관함에서 안내 줄 → 시트 → `확인`으로 닫히는지(도달성).
- 같은 UI 테스트의 `testGuideRowStaysPutAfterClosingGuideInLongLibrary` — 필름이 화면보다 길게 쌓인 보관함에서 안내를 닫은 뒤에도 안내 줄이 그 자리에 있는지. 홈 목록이 `VStack` 안의 `LazyVStack`이던 때에는 필름 12편에서 안내 줄이 마지막 필름 자리에 놓였다가 닫을 때 밀려났다. 목록을 `ScrollView` 바로 아래의 `LazyVStack` 하나로 펴서 고쳤다(보관함이 짧은 기기에서는 건너뜀).
- 시뮬레이터에서 한국어·영어·일본어, 기본 글자와 가장 큰 글자, iOS 18과 최신 iOS를 눈으로 확인한다.
- `scripts/design-lint.sh` 0건.

## Figma

파일 [찰나 iPhone 필름 제작](https://www.figma.com/design/3tHbSyWi4pNhvurAPoyJGm/?node-id=318-2891)의 `전면 개편 / 필름 제작` 페이지, 섹션 **촬영 안내 / Live Photo 찍는 법**(`318:2891`).

| 노드 | 내용 |
| --- | --- |
| `319:3066` | 빈 보관함 / 촬영 안내 줄 |
| `319:3091` | 홈 / 목록 아래 촬영 안내 줄 |
| `320:3049` | 촬영 안내 / 첫 화면 · iOS 26 이상 |
| `320:2922` | 촬영 안내 / 전체 내용(스크롤 펼침) |
| `320:3178` | 촬영 안내 / 찍는 법 · iOS 18 |
| `320:3310` | 그림 / 잘 찍는 법이 반복하는 네 순간 |
| `320:3435` | 디자인 메모(진입 · 그림 · iOS 버전 · 접근성) |
| `318:3067` | 구성 요소 — 안내 줄 |
| `319:3065` | 구성 요소 — 카메라 그림(장면 6가지: 버튼 확인 iOS 26 이상 / iOS 18, 누르기 전, 셔터를 누른 순간, LIVE 표시, 끝) |

색 변수 `live`(#FFD60A)를 `찰나 2 / 색과 간격` 모음에 더했다. 코드의 `ChalNaColor.liveIndicator`와 같은 값이다.

Figma에는 Apple SD Gothic Neo가 없어 기존 화면처럼 Noto Sans KR로 그렸다. 그림 속 `LIVE`는 Inter Bold로 그렸고 앱에서는 Apple SD Gothic Neo Bold 고정 크기다. 닫기 버튼은 Figma에서 44pt 원으로 그렸지만 앱에서는 다른 시트와 같은 시스템 도구 막대 버튼이다(iOS 버전에 따라 모양이 달라진다).

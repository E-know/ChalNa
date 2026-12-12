# 목표

찰나의 타임라인에서 LRCLIB의 시간 정보가 있는 곡을 선택하면, 사용자가 지정한 곡의 시작 초부터 편집 영상 길이에 맞춰 가사를 하단에 표시한다. 타임라인 미리보기와 저장·공유할 MP4의 같은 지점에서 같은 가사가 보여야 한다.

## 컨텍스트

- [LRCLIB 공식 API](https://lrclib.net/docs.txt)의 안정 버전 검색 API를 사용한다. SwiftUI, TCA, Swift Concurrency, iOS 18 이상을 대상으로 한다.
- `Modules/TimelineFeature/Sources/TimelineView.swift`, `TimelineFeature.swift`, `Components/PreviewPanel.swift`에서 편집 진입과 미리보기를 연결한다. `playheadSeconds`와 `totalDuration`은 트림을 반영한 필름 전체 기준이다.
- `Modules/Models/Sources`에 가사 시간 계산과 배치를 공유하고 `Modules/AppCore/Sources/EditSession.swift`에 필름 단위 선택을 둔다. `Modules/ExportFeature`에서 `FilmComposing`을 거쳐 `Modules/CompositionService`의 AVFoundation 합성기에 전달한다.

## 요구사항

1. 기존 클립별 자막과 구분되는 가사 편집 화면을 타임라인에서 연다. 곡명이나 가수로 명시적으로 검색할 때만 `GET https://lrclib.net/api/search?q=…`를 호출한다. 쿼리 인코딩, 앱 이름·버전·프로젝트 URL이 담긴 User-Agent, 요청 간격, 429·503의 Retry-After를 지킨다. HTTP 상태와 응답 형식을 검사한다.
2. 연주곡과 사용할 수 있는 `syncedLyrics`가 없는 결과는 제외한다. 찾은 곡의 제목, 가수, 앨범과 길이를 구분해 표시한다. 로딩, 결과 없음, 통신 실패를 구분하고 이전 요청이 뒤늦게 선택을 바꾸지 않게 한다. 적용, 재편집, 취소, 제거를 지원하며 새 필름에서는 초기화한다.
3. 곡 시작 초는 기본 0이다. 시작 지점은 초 단위 숫자 직접 입력만 지원한다. 음수, 숫자가 아닌 값, 곡 길이 이상인 입력은 적용하지 않는다. 필름이 0초일 때 지정한 곡 시점에 이미 시작된 줄도 표시한다. 그 뒤에는 곡의 시작 초에 필름의 누적 경과 시간을 더해 현재 줄을 결정한다. 예를 들어 곡 30초부터 12초짜리 영상이라면 곡의 [30, 42)초를 사용한다. 클립 자르기, 순서 변경, 추가, 삭제 시 편집 길이에 자동으로 맞춘다.
4. LRC의 소수 초, 복수 타임스탬프, 빈 줄과 잘못된 행을 처리한다. 첫 가사 이전과 빈 타임스탬프 구간에는 가사를 숨긴다. 영상보다 곡이 먼저 끝나면 가사를 숨기고 영상은 계속 재생한다. 가사를 반복하지 않는다.
5. 하단 촬영 시각·날짜 영역 바로 위 중앙에 흰 글씨와 반투명 검정 배경으로 가사를 배치하고 긴 줄은 자동 줄바꿈한다. 기존 클립별 자막과 촬영 시각·날짜를 보존한다. 미리보기와 내보내기는 같은 배치와 시간 로직을 사용하고 합성 시 매 프레임 텍스트를 다시 그리지 않는다. 새 UI 문구는 한국어, 영어, 일본어를 지원한다.

## 범위

음악 파일을 가져오거나 음원을 합성하지 않는다. 기존 영상 소리를 유지한다. 일반 가사에 임의의 시간을 붙이거나 가사 게시 API를 사용하지 않는다. 새 외부 라이브러리, 별도 서버, 영구 저장 형식 변경은 필요 없다. 가사가 없어도 기존 편집과 내보내기가 동작해야 한다.

## 검증

- Swift Testing으로 외부 네트워크 없이 검색 요청·응답, 오류, 가사 시점의 직전·경계·직후, 중간부터 시작하기, 공백과 곡 종료, 트림과 클립 전환, 세션 초기화를 검사한다.
- 실제로 생성한 MP4에서 하단 가사 영역의 프레임을 비교해 표시·교체·숨김을 검증한다. 원본 오디오, 기존 자막, 촬영 시각·날짜 회귀도 확인한다.
- Tuist로 생성한 워크스페이스에서 `xcodebuild -workspace ChalNa.xcworkspace -scheme ChalNa-Workspace -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test -skip-testing:ChalNaUITests`와 관련 UI 테스트, `bash scripts/design-lint.sh`를 실행한다. 실제 검색은 공식 예시로 별도 확인한다. 실행한 검사와 남은 한계를 보고한다.

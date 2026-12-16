# 움직이는 인화

해리 포터의 움직이는 사진처럼, 인화지와 표지 글자는 멈춰 있고 사진 칸 안의 장면만 몇 초씩 끝없이 반복되는 인화를 만든다. 한 장 만들기(FilmStillFeature)에 움직임 켜기 칩을 두고, 켜면 결과를 JPEG 대신 이음매 없이 반복되는 MP4로 저장하고 공유한다.

찰나 Figma에 먼저 설계했다 → [인스타그램 / 움직이는 인화](https://www.figma.com/design/3tHbSyWi4pNhvurAPoyJGm/?node-id=292-2772)

> **구현자에게.** 이 문서의 결정은 확정이다. 문서에 없는 판단이 필요하면 "정해 두지 않은 것"에 있는지 먼저 본다. 거기에도 없으면 기존 인화의 동작을 바꾸지 않는 쪽을 고른다. 영상은 직접 볼 수 없으므로 **`scripts/motion-print-inspect.swift`로 결과 MP4를 숫자와 그림으로 확인한다**(아래 "검증"). 단계마다 이 도구를 통과시킨 뒤 다음 단계로 넘어간다.

## 목적

- 여행의 한 장면을 인스타그램 스토리·피드에 올릴 때 정지 사진보다 그 순간의 공기를 더 많이 담는다.
- 인화지·제목·쪽 번호·합본의 종이는 움직이지 않으므로 "움직이는 사진이 꽂힌 인화"로 읽힌다. 화면 전체가 흔들리는 영상과 구별된다.
- 기존 인화의 편집(장면, 구도, 색감, 표지, 형식, 합본·연작)을 그대로 쓴다. 움직임은 그 위에 켜고 끄는 한 가지 선택이다.
- 기기 안에서만 처리하고, 사진 보관함의 원본을 바꾸지 않는다(`PRODUCT.md`).

## 사용 흐름

1. 완성 화면·필름 상세에서 **한 장 만들기**를 열거나, 홈에서 **사진 인화**로 사진 1~3장을 고른다.
2. 필름은 미리보기 좌상단에 **멈춤** 칩이 보인다(기본은 꺼짐). 움직일 수 있는 장면이 없으면 칩이 없다. **라이브 포토카드는 칩이 없고 늘 움직인다**(2026-12-16 사용자 결정: ‘라이브 포토카드에서 동영상은 항상 재생되어야 한다’). 결과에 Live Photo가 있으면 3단계부터 저절로 진행한다.
3. 칩을 누르면(라이브 포토카드는 편집기를 열자마자) **움직임**으로 바뀐다. 정지 미리보기는 그대로 둔 채 뒤에서 영상을 만든다. 상태 줄에 `영상 만드는 중…`이 보이고 공유·저장은 잠긴다.
4. 영상이 준비되면 미리보기가 저장될 파일 그 자체를 소리 없이 반복 재생한다. 장면 띠에는 움직임에 쓰이는 구간이 반투명 강조색 괄호로 표시된다. 상태 줄은 `1080 × 1920 · 6초 영상`이 된다(저장 파일 길이, 5초 이상).
5. 장면·구도·색감·표지·형식을 바꾸면 기존처럼 정지 미리보기가 먼저 바뀌고, 영상은 마지막 편집 기준으로 다시 만든다.
6. **영상 공유**는 MP4를 공유 시트로 넘긴다. **영상 저장**은 사진 앱에 영상으로 저장하고 `사진 앱에 영상으로 저장했어요`를 표시한다.
7. 필름에서 칩을 다시 누르면 멈춤으로 돌아가고 기존 JPEG 인화와 완전히 같은 결과가 된다. 라이브 포토카드에는 끄는 방법이 없다.

## 필수 기능

| 상황 | 기대 동작 |
| --- | --- |
| 칩 표시 | 필름 입력은 한 컷·합본·연작 모두 미리보기 좌상단에 칩을 표시한다. 사진 입력(라이브 포토카드)에는 칩이 없고, 결과에 Live Photo가 있으면 늘 영상이다. 켜면 영상이 있는 칸만 움직이고 나머지는 멈춰 있다(아래 "움직임이 없는 칸"). 이어 보기(파노라마)에서는 칩을 숨긴다. 칩은 화면에만 있고 출력에 그려지지 않는다. |
| 기본값과 보존 | 필름은 편집기를 열 때마다 꺼짐으로 시작하고, 라이브 포토카드는 켜짐으로 시작해 끌 수 없다. 켠 상태는 편집기를 닫을 때까지 유지한다. 이어 보기로 갔다가 돌아오거나, 칩이 숨는 사진을 골랐다가 돌아와도 켠 상태를 복원한다. ‘내 사진 스타일’에는 저장하지 않는다. |
| 결과 종류 | 칩이 켜져 있으면 결과는 영상이다. 꺼져 있으면 기존 JPEG다. 연작은 모든 장을 영상으로 만든다. |
| 꺼짐 | 출력 바이트·버튼 문구·상태 문구가 이 기능 이전과 같다. 기존 렌더러 테스트를 하나도 고치지 않고 통과해야 한다. |
| 정지 미리보기 먼저 | 켠 뒤와 편집 뒤에는 정지 JPEG를 기존 지연·최신 요청 우선 규칙대로 먼저 보여 준다. 영상은 그 정지 렌더가 끝난 뒤 같은 요청 번호로 만든다. |
| 영상 준비 중 | 상태 줄에 `영상 만드는 중…`과 진행률을 표시한다. 공유·저장 버튼은 비활성이고 문구는 이미 영상 기준(`영상 공유`/`영상 저장`)이다. 새 편집이 들어오면 진행 중인 영상 작업을 취소하고 그 임시 파일을 지운다. |
| 영상 재생 | 저장·공유할 MP4 파일 자체를 `AVQueuePlayer`+`AVPlayerLooper`로 음소거 반복 재생한다. 미리보기 박스와 같은 크기·모서리를 쓴다. 앱이 백그라운드로 가면 멈추고 돌아오면 이어서 재생한다. |
| 동작 줄이기 | `accessibilityReduceMotion`이면 자동 재생하지 않는다. 첫 프레임과 재생 버튼을 보여 주고, 누르면 반복 재생, 다시 누르면 멈춘다. 저장 결과는 같다. |
| 장면 띠 괄호 | 필름 입력에서 장면 띠 위에 움직임 구간을 반투명 강조색 괄호로 표시한다. 합본·연작은 선택한 칸의 구간만 표시한다. 칩이 꺼져 있으면 괄호도 없다. |
| 일반 사진 섞임 | 사진 입력에서 Live Photo가 아닌 칸은 정지 인화 그대로 멈춰 있다. 미리보기 아래에 `2번은 Live Photo 영상이 없어 멈춰 있어요`처럼 번호를 알려 준다(여럿이면 `1·3번은`). 사진 선택 줄의 Live Photo 썸네일에는 작은 Live 표시를 붙인다. |
| 움직임 불러오기 | 사진 입력은 편집기를 열 때 사진 확인 화면에서 받지 못한 Live Photo의 쌍 영상을 정지 미리보기와 함께 불러온다. 그동안 상태 줄에 `움직임을 불러오는 중…`을 표시한다. 한 장을 불러오지 못하면 그 칸은 일반 사진처럼 멈춰 있고 위 안내 문구에 포함한다. 받은 Live Photo 영상이 하나도 없으면(대개 오프라인) 정지 인화로 두고 `영상을 만들지 못했어요. 다시 시도해 주세요.`와 `다시 시도`를 표시한다. 사진을 바꾸거나 `길이 조절`을 열 때도 다시 받는다. Live Photo가 없으면 움직일 칸이 없으므로 사진(JPEG)으로 만든다. |
| 공유 | 한 장은 `ChalNa.mp4`, 연작은 `ChalNa-01.mp4`…로 공유한다. 미리보기 이미지는 첫 프레임 JPEG(포스터)다. |
| 저장 | 사진 앱 추가 권한만 사용한다. 한 장은 영상 하나, 연작은 한 번의 변경 요청으로 영상 2~3개를 순서대로 저장한다. 성공하면 `사진 앱에 영상으로 저장했어요`(연작은 `사진 앱에 영상 3개를 저장했어요`)를 표시한다. 권한 거부·실패 화면은 기존과 같다. 저장·공유는 영상 생성 횟수에 영향이 없다. |
| 영상 생성 실패 | 칩은 켠 채로 두고 상태 줄에 `영상을 만들지 못했어요. 다시 시도해 주세요.`와 기존 ‘다시 시도’ 동작을 둔다. 정지 미리보기는 계속 보인다. |
| 임시 파일 | 영상은 `tmp/ChalNaMotion/<편집기 세션>/<요청 번호>/`에 만든다. 대체된 요청의 폴더는 즉시 지우고, 편집기를 닫으면 세션 폴더를 지운다. 앱 시작 때 남은 `ChalNaMotion` 폴더를 정리한다. |
| 접근성 | 칩은 이름 `움직이는 사진`, 값 `켬`/`끔`을 가진 토글로 읽힌다. 터치 영역은 44pt 이상이다(`chalNaHitTarget`). 큰 글자에서도 칩이 사진의 절반을 덮지 않는다. 세 언어를 모두 지원한다. |

## 고정되는 것과 움직이는 것

움직이는 것은 **사진 칸 안의 장면 픽셀뿐**이다. 나머지는 매 프레임 같은 픽셀이어야 한다(H.264 손실 오차만 허용).

| 요소 | 처리 |
| --- | --- |
| 표지 종이, 제목, 쪽 번호, 합본 칸 사이의 종이 | 고정. 기존 `PrintCover.background(...)` 결과를 한 번 만들어 모든 프레임에 깐다. |
| 팔레트 종이 색(`PrintPalette`) | 고정. **대표 프레임에서 한 번만** 계산한다. 프레임마다 다시 계산하면 종이 색이 깜박인다. |
| ‘전체 보기’의 흐린 여백(`compose()`의 블러) | 고정. 대표 프레임으로 한 번 만든다. 그 위의 맞춘 사진 영역만 움직인다. |
| 사진 칸 안의 장면 | 움직임. 프레임마다 같은 색감(`FilmGrade.apply`)과 같은 구도(`PrintFraming`의 채우기·위치, 필름 피드의 여백 잘라내기)를 적용한다. |
| 필름에 이미 새겨진 시각·날짜·자막 | 필름 프레임의 일부라 장면과 함께 반복된다. 한 클립 안에서는 시각 라벨이 바뀌지 않으므로 고정돼 보인다. |

**대표 프레임**은 사용자가 고른 순간이다. 필름은 장면 띠에서 고른 시각, Live Photo는 사진 앱이 대표 사진으로 쓰는 순간(쌍 영상의 still-image-time)이다. 출력 영상의 0번 프레임은 대표 프레임이다. 공유 미리보기와 동작 줄이기의 첫 화면도 같은 프레임이다.

## 반복 만들기

상수는 한곳(`MotionLoop`)에 둔다.

| 이름 | 값 | 뜻 |
| --- | --- | --- |
| `fps` | 30 | 출력 프레임률 |
| `maxPeriod` | 90프레임(3.0초) | 한 주기의 최대 길이 |
| `minPeriod` | 30프레임(1.0초) | 이보다 짧게만 반복할 수 있는 칸은 멈춘 칸 |
| `step` | 15프레임(0.5초) | 주기의 단위. 주기는 늘 0.5초의 배수다. |
| `crossfade` | 12프레임(0.4초) | 끝과 처음을 겹쳐 잇는 기본 길이 |
| `minCrossfade` | 6프레임(0.2초) | 다음 0.5초 단계에 닿도록 겹침을 이만큼까지 줄인다 |
| `minimumLength` | 150프레임(5.0초) | 저장 파일의 최소 길이. 인스타그램 스토리는 영상 길이만큼 보인다. |
| `maxLength` | 900프레임(30.0초) | 영상 한 바퀴의 최대 길이. 주기가 30·45·60·75·90 중 하나라 최소공배수는 이를 넘지 않는다(계산으로 보장, 줄이지 않는다). |

모든 계산은 30fps 프레임 번호로 한다. 원본이 30fps가 아니면(Live Photo 쌍 영상은 가변 프레임률일 수 있다) 출력 시각 `t`마다 표시 시각이 `t` 이하인 마지막 원본 프레임을 쓴다.

### 칸 하나의 구간 고르기

- 쓸 수 있는 원본 구간: `[a, b)`. 프레임 수는 `N = b - a`.
  - 필름은 대표 시각이 속한 클립의 범위다. 장면 전환을 감지해 구한다(아래 "입력별 움직임").
  - Live Photo는 쌍 영상 전체다.
- 주기(필름): `L`은 `min(maxPeriod, N - minCrossfade)` 이하의 가장 긴 `step`(15) 배수다. `N < minPeriod + crossfade`(42프레임, 1.4초)이면 이 칸은 반복할 영상이 없는 칸이다(아래 "움직임이 없는 칸").
- 주기(Live Photo): `L`은 `N`을 가장 가까운 `step` 배수로 맞춘 값이고 30~90프레임(1~3초)으로 둔다(`MotionLoop.livePeriod(frames:)`). 0.75초(23프레임)보다 짧으면 멈춘 칸이다. 2026-12-16 사용자 결정: "영상의 길이는 영상들 길이의 5 이상의 최소공배수"(예: 1.5초와 3초면 6초). 예전에는 필름과 같이 겹칠 프레임을 떼고 내려서 3초 Live Photo가 2.5초로 돌았고, 거의 모든 Live Photo가 2.5초라 영상이 늘 5초였다.
  - 주기 뒤에 `minCrossfade`(6) 이상 남으면 필름과 같은 겹침으로 잇는다(`X = min(crossfade, N - L)`).
  - 남지 않으면 **머무름 이음매**(`MotionLoopPlan.Seam.hold`)다: 한 주기에 원본 `P = min(N, L)`프레임을 차례로 보이고, 모자란 `L - P`(최대 7프레임)는 끝 프레임 `F[P-1]`에 머문다. 주기의 처음 `X = 12`프레임 동안 끝 프레임이 흐려지며 처음 장면이 나타난다: `C[i] = mix(F[P-1], F[i], t = (i + 1)/(X + 1))`. 겹칠 원본 프레임이 없어도 주기를 줄이지 않는다.
- 겹침: `X = min(crossfade, N - L)`. 0.5초 단위로 끊으면 남는 길이가 12프레임보다 짧을 수 있어, 6프레임까지는 겹침을 줄여 다음 단계에 닿는다(86프레임이면 `L = 75`, `X = 11`). 2026-12-16 사용자 결정으로 주기를 0.5초 단위로 바꿨다. 1프레임 단위 주기는 최소공배수가 수십 초까지 커져 긴 칸을 줄여야 했다.
- 합본은 칸마다 자기 주기 `L_i`로 반복한다. 영상 한 바퀴 `T`는 주기들의 최소공배수다. 모든 칸이 `T`마다 함께 처음 장면으로 돌아오므로 파일을 처음부터 다시 재생해도 이음매가 없다. 2026-12-15 사용자 결정이다(이전에는 가장 짧은 `L`로 모든 칸을 잘랐다). `MotionLoop.timing(longest:)`가 정한다.
  - 어느 칸도 줄이지 않는다. 2026-12-16 사용자 결정이다: 인스타그램 스토리는 영상 길이만큼 보이므로, 영상 길이는 고른 영상 주기들의 최소공배수(5초 이상)이고 Live Photo는 그동안 계속 재생된다. 예전에는 한 바퀴를 10초로 묶고 넘으면 긴 칸을 줄였다.
  - 멈춘 칸은 `T`에 끼지 않는다. 영상으로 반복하는 칸이 없으면 `T = maxPeriod`다.
- 연작은 장마다 따로 정한다.
- 읽을 창은 `W = F[w0 ..< w0 + L + X]`이다(`X`는 이 칸의 겹침, 머무름 이음매는 `F[w0 ..< w0 + P]`). 대표 프레임 `κ`가 겹치지 않는 부분의 가운데에 오도록 정한다.
  - `w0 = clamp(κ - (X + L) / 2, a, b - L - X)` (정수 나눗셈)
  - `k = κ - w0`. `k < X`이면 `k = X`, `k ≥ L`이면 `k = L - 1`로 옮긴다.
  - 대표 시각이 클립 양 끝 0.4초 안이면 대표 프레임이 최대 0.4초 안쪽으로 옮겨진다. 이때 영상의 0번 프레임과 포스터는 옮겨진 프레임이다.

### 한 주기와 출력 순서

창 안의 상대 번호로 한 주기 `C[0 ..< L]`을 만든다.

```
C[i] = F[i]                                    (X ≤ i < L)
C[i] = mix(F[L + i], F[i], t = (i + 1)/(X + 1)) (0 ≤ i < X)   // t 는 F[i] 의 비중
```

- `C[L-1] = F[L-1]` 다음 `C[0]`은 거의 `F[L]`이라 자연스럽게 이어진다.
- `C[X-1]`은 거의 `F[X-1]`이고 다음 `C[X] = F[X]`다.
- 섞기는 색감·구도를 적용하기 **전**의 원본 프레임끼리 한다(Core Image `CIDissolveTransition`).
- 섞기는 sRGB 부호화 값에서 한다(`CILinearToSRGBToneCurve` → 섞기 → `CISRGBToneCurveToLinear`). Core Image 작업 공간(선형광)에서 그대로 섞으면 밝은 장면이 오래 남다가 겹침 끝에서 한 번에 떨어진다. 한 프레임에 1씩 밝아지는 합성 영상에서 마지막 겹침 프레임이 14 단계 뛰어 검사 도구가 장면 전환으로 잡았다.

출력은 대표 프레임에서 시작하도록 돌린다. `O[j] = C[(k + j) mod L]`이고 `j = 0 ..< T × r`이다. `r`은 저장 파일에 한 바퀴를 넣는 횟수로, 파일이 5초 이상이 되는 가장 작은 수다(`r = ⌈150 / T⌉`). 한 바퀴가 3초 이하면 2번 이상, 그보다 길면 가장 긴 주기의 배수라 어느 칸이든 파일 안에서 적어도 두 번 돈다. 인스타그램이 파일을 처음부터 다시 재생해도 이음매가 같다.

### 예시

필름에서 12.40초를 골랐고 그 클립이 10.00~15.20초라고 하자.

- `a = 300`, `b = 456`, `N = 156`
- `L = 90`(`min(90, 150)`의 15 배수), `X = 12`, `κ = 372`
- `w0 = clamp(372 - 51, 300, 354) = 321`
- `k = 51`이다. 창은 원본 321~422번 프레임이다.
- `O[0] = C[51] = F[372]`, 곧 고른 장면이다.
- 출력은 한 바퀴 90프레임을 두 번 넣어 180프레임, 6.0초다.

Live Photo의 쌍 영상이 3.0초(90프레임)이고 대표 사진이 1.5초라면 다음과 같다.

- 90은 이미 15의 배수라 `L = 90`, 3초 주기다. 뒤에 남는 프레임이 없어 머무름 이음매(`P = 90`, `X = 12`)다.
- 출력은 두 바퀴 180프레임, 6.0초다.
- 상태 줄은 `· 6초 영상`이다.

합본에서 첫 칸은 쌍 영상이 92프레임(3.07초 → `L = 90`), 셋째 칸은 45프레임(1.5초 → `L = 45`)이고 가운데는 일반 사진이라고 하자(사용자 예시).

- `T = lcm(90, 45) = 90`프레임, 3초다. 첫 칸은 한 바퀴에 1번, 셋째 칸은 2번 돈다.
- 가운데 칸은 처음부터 끝까지 정지 인화 그대로다.
- 한 바퀴가 5초보다 짧아 두 바퀴 180프레임을 넣는다. 상태 줄은 `· 6초 영상`이다.
- 2.5초(75)와 3초(90) Live Photo라면 `T = 450`프레임, 15초다.

### 메모리

원본 프레임 창 전체를 메모리에 올리지 않는다. 칸마다 다음처럼 두 번 읽는다.

1. `F[k ..< L + X]`를 차례로 읽는다. `C[k ..< L]`은 바로 내보내고 `F[L ..< L + X]`(12프레임)만 보관한다.
2. 이어서 `F[0 ..< k]`를 읽는다. 앞의 12프레임은 보관해 둔 프레임과 섞어 내보내고 나머지는 그대로 내보낸다.

합본은 칸마다 이 두 읽기를 같은 보폭으로 진행해 같은 출력 프레임을 함께 만든다. 보관 프레임은 칸 크기로 줄인 뒤 보관한다. 한 바퀴 `T`가 칸의 주기보다 길면 그 칸은 주기마다 1부터 다시 읽는다(읽기는 앞으로만 진행한다). 보관한 끝 겹침 프레임은 주기마다 같으므로 다시 읽지 않는다.

## 출력 파일

| 항목 | 값 |
| --- | --- |
| 컨테이너 | `.mp4`, 오디오 트랙 없음, `preferredTransform` 항등 |
| 크기 | 형식에 따라 1080×1920(스토리) 또는 1080×1350(피드). `FilmStillFormat`과 같다. |
| 코덱 | H.264(`avc1`), `AVVideoAllowFrameReorderingKey = false`, `AVVideoMaxKeyFrameIntervalKey = T`, 평균 비트레이트 약 12Mbps |
| 색 | 색 원색·전달 함수·YCbCr 행렬 모두 BT.709 태그. 렌더 색 공간은 이 태그에서 `CVImageBufferCreateColorSpaceFromAttachments`로 만든 색 공간이다. 재생기는 태그를 이 색 공간으로 해석하므로 정지 JPEG(sRGB)와 같은 밝기로 보인다. sRGB 수치를 그대로 쓰거나 `CGColorSpace.itur_709`(카메라 쪽 전달 함수)로 렌더하면 재생 화면이 각각 약 7·9 단계 밝아진다(회색 200 기준 실측). 검사 도구도 프레임을 태그대로 색 관리해 sRGB 수치로 읽는다. |
| 길이 | `T × r` 프레임(위 "한 주기와 출력 순서"). 0번 프레임은 대표 프레임 |
| 만드는 법 | 한 바퀴를 인코딩한 뒤 `r > 1`이면 `AVMutableComposition`에 같은 구간을 `r`번 넣고 패스스루로 내보낸다(재인코딩 없음). 패스스루가 실패하면 전체를 다시 렌더해 이어 쓴다. |
| 포스터 | 0번 프레임과 같은 합성으로 만든 JPEG. 공유 미리보기·동작 줄이기 첫 화면에 쓴다. 필름 입력에서는 꺼짐 상태의 JPEG와 같은 합성이다. |

## 입력별 움직임

### 필름(완성 영상 MP4)

- `Film`에는 클립 경계가 없다(`Modules/Models/Sources/Film.swift`). 그래서 대표 시각 주변 ±3.4초(102프레임, 영상 범위 안으로 자름)를 1/8 크기로 읽어 장면 전환을 찾는다. 합성에 전환 효과가 없어 경계는 모두 즉시 바뀌는 컷이다.
- 이웃 프레임 사이에서 RGB 차이가 12를 넘는 픽셀 비율을 `f[i]`로 둔다. `f[i] ≥ 0.3`이고 `f[i] ≥ 6 × median(f)`인 곳을 컷으로 본다.
- `[a, b)`는 대표 시각 직전 컷과 직후 컷 사이다. 같은 지표를 검사 도구가 "중간에 장면이 끊기지 않음"으로 다시 확인한다.
- 문턱값은 실제 필름으로 조정할 수 있다. 바꾸면 이 문서와 테스트를 함께 고친다.
- 피드 필름의 여백 잘라내기(`StillVideo.hasFeedMargins`, `FilmStillRenderer.swift:300`)를 프레임마다 똑같이 적용한다.
- 합본·연작의 각 칸은 `FilmStripSelection.frames[i].seconds`를 대표 시각으로 삼아 칸마다 구간을 따로 찾는다.

### Live Photo

- 사진 입력은 필름 만들기와 같은 시스템 선택기(`PHPickerViewController`, 필터 `.images`, 최대 3장, 고른 순서)를 전체 화면(`fullScreenCover`)으로 띄운다. 2026-12-15 사용자 결정이다(이전에는 SwiftUI `photosPicker` 시트였다). 보관함을 지정하지 않아 사진 앱 읽기 권한을 묻지 않고, 고르면 같은 화면에서 사진 준비 → 편집으로 넘어간다. 취소하면 홈으로 돌아간다. Live Photo도 들어온다.
- `PrintPhotoSet.load`에서 공급자(`NSItemProvider`, `PickedPrintPhoto`로 감싼다)가 `PHLivePhoto`를 실제로 내주는지만 기록한다. 쌍 영상은 내려받지 않는다.
- 사진 확인 화면(못 받았으면 편집기를 열 때) 같은 공급자에서 `PHLivePhoto`를 받고 `PHAssetResource.assetResources(for:)`에서 쌍 영상을 고른다.
  - 고르는 규칙은 `PhotosService`의 `MotionResourceSelection`(`PickedMediaLoader.swift:64`)과 같다. 편집된 쌍 영상(`.fullSizePairedVideo`)을 우선한다.
  - 사진 앱에서 움직임을 끈 사진은 일반 사진으로 취급한다.
- 쌍 영상은 HDR(HLG)일 수 있다. 읽기 출력은 `kCVPixelFormatType_32BGRA`와 `AVVideoColorPropertiesKey`(BT.709)로 요청해 SDR로 바꾼 뒤 합성한다.
- 대표 시각은 쌍 영상의 timed metadata 트랙에서 `com.apple.quicktime.still-image-time` 항목의 표시 시각이다. 없으면 영상 가운데를 쓴다.
- 영상과 정지 사진의 비율이 조금 다를 수 있다. 영상 프레임을 먼저 정지 사진의 extent에 aspect-fill로 맞춘 뒤 정지 사진과 같은 구도 변환에 넣는다. 그러면 채우기·위치 조절이 그대로 적용된다.
- 종이 색(팔레트)과 흐린 여백은 고화질 정지 사진으로 계산한다. 칩을 켜고 꺼도 종이 색이 바뀌지 않는다.
- 사진 칸은 영상 프레임으로 채운다. 0번 프레임도 영상 프레임이다. 고화질 정지 사진과 영상 프레임을 섞으면 첫 프레임에서 선명도가 튄다.

### 움직임이 없는 칸

일반 사진, 쌍 영상을 불러오지 못한 Live Photo, 장면이 1.4초보다 짧은 필름 칸이다. 이 칸은 모든 프레임에서 정지 인화의 칸과 같은 픽셀로 멈춰 있다(`MotionCellStream`이 대표 원본을 그대로 내보낸다).

- 2026-12-16 사용자 결정: Live Photo가 있으면 그 영상을, 없으면 멈춰 있게 한다. 2026-12-15에는 이 칸도 기준점에서 최대 5% 확대했다 돌아오게 했는데(`MotionDrift`), 실기기에서 ‘Live Photo 영상이 재생되는 게 아니라 칸이 커졌다 작아졌다만 반복한다’로 보였다. 영상이 없는데 움직이는 척하지 않는다.
- 사진 입력에서 결과에 Live Photo가 없으면 움직일 칸이 없으므로 사진(JPEG)으로 만든다(`canMove`).
- 움직이는 칸이 하나도 없는 장(예: 짧은 필름 장면만 있는 한 컷)은 `T = maxPeriod`(3초) 한 바퀴의 멈춘 영상이다.

### 모드

| 모드 | 지원 |
| --- | --- |
| 한 컷 | 지원 |
| 합본(두·세 컷) | 지원. 칸마다 자기 주기, 영상 한 바퀴는 최소공배수 |
| 연작(두·세 장 따로) | 지원. 장마다 영상 하나 |
| 이어 보기 | 미지원. 칩 숨김 |

## 문구

`ChalNa/Resources/Localizable.xcstrings`에 세 언어를 모두 넣는다. 기존 문구의 말투를 따른다.

| 한국어(키) | English | 日本語 |
| --- | --- | --- |
| 움직임 | Motion | 動き |
| 멈춤 | Still | 静止 |
| 움직이는 사진 | Moving photo | 動く写真 |
| 켬 / 끔 | On / Off | オン / オフ |
| 영상 공유 | Share video | 動画を共有 |
| 영상 저장 | Save video | 動画を保存 |
| 영상 2개 공유 / 영상 3개 공유 | Share 2 videos / Share 3 videos | 2本の動画を共有 / 3本の動画を共有 |
| 영상 2개 저장 / 영상 3개 저장 | Save 2 videos / Save 3 videos | 2本の動画を保存 / 3本の動画を保存 |
| 사진 앱에 영상으로 저장했어요 | Saved to Photos as a video | 写真アプリに動画として保存しました |
| 사진 앱에 영상 2개를 저장했어요 / 3개를 | Saved 2 videos to Photos / 3 videos | 写真アプリに2本の動画を保存しました / 3本の |
| · %@초 영상 | · %@s video | · %@秒の動画 |
| 영상 만드는 중… | Making video… | 動画を作成中… |
| 움직임을 불러오는 중… | Loading motion… | 動きを読み込み中… |
| %@번은 Live Photo 영상이 없어 멈춰 있어요 | Photo %@ has no Live Photo video, so it stays still. | %@枚目はLive Photoの動画がないため、止まったままです |
| 영상을 만들지 못했어요. 다시 시도해 주세요. | Couldn’t make the video. Please try again. | 動画を作成できませんでした。もう一度お試しください。 |
| 영상을 저장하지 못했어요. 다시 시도해 주세요. | Couldn’t save the video. Please try again. | 動画を保存できませんでした。もう一度お試しください。 |

`%@초`의 숫자는 정수면 `3`, 아니면 소수 첫째 자리(`2.6`)로 쓴다. 번호 목록은 `1·3` 형식이다.

## 구현

### 먼저 읽을 코드

- `Modules/FilmStillFeature/Sources/FilmStillFeature.swift`
  - 상태 `:22`, 렌더 `:519`, 저장 `:556`
  - `FilmStillSource` `:574`와 의존성 키 `:600~629`
  - 요청 번호(`requestID`) 최신 우선, 편집마다 `renderedJPEGs` 비우기, `clock.sleep` 지연
- `Modules/FilmStillFeature/Sources/FilmStillRenderer.swift`
  - 한 컷 `fullFrameJPEG` `:121`
  - 합본 `stripJPEG` `:151`
  - 연작 `seriesJPEGs` `:89`
  - 프레임 디코딩 `frames(at:)` `:228`과 `FrameDecoder` `:345`
  - 흐린 여백 `compose` `:315`
  - 영상 범위·피드 여백 `:290~310`
- `Modules/FilmStillFeature/Sources/FilmStillView.swift`
  - 미리보기 `preview(height:)` `:155`
  - 버튼 `actionButtons` `:341`, 문구 `:325~339`
  - 상태 줄 `status`
  - 공유 `SharedStill` `:418`
- `Modules/FilmStillFeature/Sources/PrintPhotoSet.swift`, `PhotoPrintButton.swift`(`PhotoPrintPresentation`: 전체 화면 사진 선택기)
- `Modules/PhotosService/Sources/PickedMediaLoader.swift`
  - Live Photo 쌍 영상 `:150~245`
  - `MotionResourceSelection` `:64`
- `Modules/PhotosService/Sources/StillPhotoMovie.swift:40~95`: GCD 없이 `AVAssetWriter`에 쓰는 이 저장소의 방식. `isReadyForMoreMediaData` 대기는 `Task.sleep`으로 한다.
- `Modules/PhotosService/Sources/PhotoLibraryClient.swift`
  - `saveVideoToPhotoLibrary` `:175`
  - `PhotoBatchWriter` `:386`(연작 저장 검증의 본보기)
- `ChalNa/Sources/ChalNaApp.swift:55~62`: 앱 셸이 `stillWriter`, `seriesWriter`를 주입하는 자리

### 렌더 구조: 정지와 영상이 같은 함수를 쓴다

WYSIWYG를 구조로 보장한다. 기존 `fullFrameJPEG`·`stripJPEG`·`seriesJPEGs`의 합성을 두 단계로 나눈다.

```swift
/// 한 출력 장의 배치. 대표 프레임으로 한 번 만들고 모든 프레임에 재사용한다.
struct PrintComposition: Sendable {
    let background: CIImage?          // 표지 종이·글자·팔레트·합본 종이 (고정)
    let cells: [Cell]
    struct Cell: Sendable {
        let underlay: CIImage?        // 전체 보기의 흐린 여백 (고정, 대표 프레임에서)
        let movingRect: CGRect        // 출력 픽셀(좌상단 원점) 기준 실제로 움직이는 영역
        let place: @Sendable (CIImage) -> CIImage   // 색감 + 구도/여백 잘라내기 + 칸 위치
    }
    func image(_ frames: [CIImage]) -> CIImage    // 칸 순서대로 받은 원본 프레임 → 한 장
}
```

- 정지 JPEG는 `composition.image(keyFrames)`를 기존 `filmJPEG`로 인코딩한다.
- 영상의 `j`번 프레임은 `composition.image(cellFrames(j))`를 픽셀 버퍼에 렌더한 것이다.
- **리팩터 직후 기존 정지 출력이 바이트 단위로 같아야 한다.** 기존 렌더러 테스트(`FilmStillRendererTests`, `PhotoPrintRendererTests`, `PrintFramingRendererTests`, `PrintPaletteTests` 등)를 고치지 않고 통과시키는 것이 이 단계의 완료 조건이다.

### 새 타입과 위치

| 타입 | 위치 | 역할 |
| --- | --- | --- |
| `MotionLoop` | FilmStillFeature | 위 상수와 순수 계산: `timing(longest:) -> MotionLoopTiming`(칸 주기·한 바퀴·확대 주기·반복 횟수), `plan(range:key:period:) -> MotionLoopPlan?`, `outputFrame(j)`, 섞기 비중. 부수 효과 없음 |
| `MotionRangeFinder` | FilmStillFeature | 이웃 프레임 변화 비율 배열 → `[a, b)`. 순수 함수 + 영상에서 비율을 뽑는 얇은 디코더 |
| `MotionPrintWriter` | FilmStillFeature | `AVAssetReader`(칸별 두 번 읽기) → `PrintComposition` → `AVAssetWriter` 한 바퀴 → 패스스루로 `r`번 이어 붙이기. `FilmStillRenderer` actor 안에서 실행하거나 같은 actor 격리를 쓴다. **구현:** 별도 타입 대신 `FilmStillRenderer+Motion.swift`의 actor 확장(`motionPrint`)이고, 읽기는 `MotionPrint.swift`의 `MotionFrameReader`·`MotionCellStream`이다 |
| `MotionPrintOutput` | FilmStillFeature | 결과 URL(장마다), 포스터 JPEG, 한 바퀴 길이(`Page.period`, 칸 주기들의 최소공배수), 장면 띠 괄호 구간 |
| `FilmStillSource.motion` | FilmStillFeature | `(MotionRequest, progress) async throws -> MotionPrintOutput` 클로저를 추가한다. 테스트는 가짜를 주입한다 |
| `printMotionLoader` 의존성 | 키는 FilmStillFeature, 실제 구현은 PhotosService | `PhotosPickerItem → (videoURL, keySeconds)?`. PhotosService에 공개 함수로 만들고 `ChalNaApp.init`에서 주입한다(`stillWriter`와 같은 방식). FilmStillFeature → PhotosService 의존은 추가하지 않는다. **구현:** `(PickedPrintPhoto, 폴더 URL) → URL?`(`PrintLivePhotoMotion.pairedVideo(from: NSItemProvider, in:)`)이다. 대표 시각은 렌더러가 쌍 영상에서 직접 읽는다(`FilmStillRenderer.stillImageTime`) — 시각을 들고 다니면 파일과 어긋날 수 있다. 폴더는 렌더러 세션 폴더의 `live/`라서 편집기를 닫으면 함께 지워진다 |
| `videoWriter`, `videosWriter` 의존성 | 키는 FilmStillFeature | 앱 셸에서 `photos.saveVideoToPhotoLibrary`와 새 `saveVideosToPhotoLibrary`를 주입한다 |
| `saveVideosToPhotoLibrary` | PhotosService `PhotoLibraryClient` | 2~3개 MP4를 한 번의 `performChanges`로 저장. `PhotoBatchWriter`처럼 먼저 모두 검사한다(1080 폭, 같은 높이 1920/1350, 영상 트랙 하나). 파일 이름은 `ChalNa-0N.mp4` |
| `SharedMotion` | FilmStillView 옆 | `Transferable`, `FileRepresentation(exportedContentType: .mpeg4Movie)` |
| `MotionPrintPlayer` | FilmStillFeature | `AVPlayerLayer`를 담는 `UIViewRepresentable`. CLAUDE.md의 UIKit 허용 목록에 추가한다 |

### 리듀서 상태와 흐름

- `State`에 `motion` 묶음을 추가한다.
  - `isOn`
  - 칸별 가능 여부
  - Live Photo 쌍 영상 URL과 대표 시각
  - `output: MotionPrintOutput?`, `isRenderingMotion`, `progress`, `failed`
- 파생값 `isMotionOutput`은 `isOn && mode != .panorama && 현재 결과에 움직이는 칸 있음`이다. 버튼 문구·상태 줄·저장 경로는 모두 이 값 하나로 고른다.
- 액션: `motionToggled`, `motionLoaded(id, …)`, `motionProgress(id, Double)`, `motionRendered(id, Result)`
- 정지 렌더 완료(`frameRendered` 등)에서 같은 `requestID`이고 `isMotionOutput`이면 영상 렌더를 시작한다. `CancelID.motion`에 `cancelInFlight: true`를 쓰고, 결과는 `requestID`가 같을 때만 받는다.
- 편집 액션은 기존처럼 `renderedJPEGs`를 비울 때 `motion.output`도 비우고 `CancelID.motion`을 취소한다.
- 저장(`save`): `isMotionOutput`이면 `output`이 있어야만 진행한다. 한 장은 `videoWriter`, 연작은 `videosWriter`로 보낸다.
- 칩·영상 상태는 `savedPrintStyle`에 넣지 않는다.

### DEBUG 전용 검사 파일

DEBUG 빌드에서만 각 MP4 옆에 `layout.json`과 `poster.jpg`를 쓴다. 검사 도구가 칸 좌표를 손으로 받지 않게 하기 위해서다.

```json
{ "moving": [[54, 54, 972, 1684]], "cellPeriods": [3.0], "period": 3.0, "still": "poster.jpg",
  "keySeconds": [12.4], "windows": [[10.7, 14.1]] }
```

- `moving`: 출력 픽셀, 좌상단 원점. 영상으로 반복하는 칸의 `movingRect`이다. 멈춘 칸은 넣지 않아 검사 도구가 정지 영역으로 본다.
- `cellPeriods`: `moving`과 같은 순서의 칸 주기(초). 검사 도구가 칸마다 자기 주기로 반복하는지 확인한다.
- `period`: 영상 한 바퀴(초). 칸 주기들의 최소공배수다.
- `windows`: 원본에서 읽은 창(초).

Release 빌드에서는 쓰지 않는다. `scripts/check-release-privacy.sh` 대상에 걸리지 않게 한다.

## 구현 순서

단계마다 커밋한다. `docs:` 다음 `feat:`·`test:` 순서를 따른다. 각 단계 끝에 아래 검사를 통과시킨다.

1. **순수 계산.** `MotionLoop`, `MotionRangeFinder`를 만들고 단위 테스트를 작성한다. 아직 UI·영상 쓰기는 없다.
2. **합성 분리.** `PrintComposition`으로 리팩터한다. 기존 정지 출력이 바이트 단위로 같고, 기존 테스트를 고치지 않고 통과해야 한다.
3. **필름 한 컷 영상.** 렌더러에서 MP4를 만들고 픽셀 테스트를 작성한다.
   - 합성 영상에 프레임 번호를 색으로 새겨 출력 프레임의 원본 번호와 섞기 비중을 확인한다.
   - 검사 도구를 테스트가 만든 MP4에 돌려 전부 PASS인지 확인한다.
4. **리듀서와 화면.** 칩, 영상 재생, 잠금, 문구 세 언어, 동작 줄이기, 장면 띠 괄호를 만든다. TestStore 테스트를 작성한다. 시뮬레이터에서 필름으로 저장한 MP4를 검사 도구로 확인한다.
5. **합본·연작.** 칸별 주기와 최소공배수 한 바퀴, 장별 영상, `saveVideosToPhotoLibrary`, 연작 공유 파일 이름을 만든다.
6. **Live Photo.** `printMotionLoader`, still-image-time 읽기, HDR→SDR, Live 표시, 일반 사진 안내 문구를 만든다. 실제 Live Photo로 검사 도구를 돌린다.
7. **정리.**
   - 임시 폴더를 정리한다.
   - CLAUDE.md "한 장 만들기" 절과 UIKit 허용 목록, 테스트 수 기록을 고친다.
   - `scripts/design-lint.sh`를 돌린다.
   - 전체 유닛 테스트를 돌린다(`ChalNa-Workspace` 스킴, `-skip-testing:ChalNaUITests`).

## 인수 기준

1. 칩을 켜지 않으면 모든 모드의 정지 출력이 이 기능 이전과 바이트 단위로 같다. 기존 렌더러·리듀서 테스트는 수정 없이 통과한다.
2. 필름 한 컷 스토리에서 칩을 켜고 저장한 MP4에 검사 도구를 `--layout`으로 `--strict` 실행하면 모든 항목이 PASS다(종료 코드 0). 형식 항목은 1080×1920, 30fps, 프레임 수 = 주기 × 2(한 칸이라 한 바퀴가 주기다), 오디오 없음, H.264·BT.709이다.
3. 필름 입력에서 영상의 0번 프레임과 꺼짐 상태 정지 JPEG(같은 장면·색감·표지·형식)의 차이가 평균 4 이하, p99 24 이하다.
   - **측정 기록(2026-12-15, 사진 입력):** Live Photo 칸은 이 기준을 통과했다(평균 1.97·2.91, p99 9·20). 촘촘하고 채도가 높은 꽃밭 일반 사진 한 장은 평균 4.77, p99 33으로 넘었다. 원인은 H.264의 4:2:0 색 축소다 — 같은 포스터를 12·20·30 Mbps로 인코딩해도 p99가 35로 같고, 흑백으로 바꾸면 평균 1.08, p99 4다. 밝기·위치는 같고 진한 색 경계만 번진다. 사진 앱·인스타그램도 4:2:0으로 재생하므로 비트레이트를 올리지 않고, 이 기준은 필름 입력에만 적용한다.
4. 표지 종이·제목·쪽 번호·합본 종이·흐린 여백 영역은 모든 프레임에서 p99.9 차이 8 이하다. 팔레트 종이를 쓴 결과도 같다.
5. 클립이 바뀌고 0.2초 뒤의 장면을 골라도 영상에 장면 전환이 없다(검사 도구의 "중간에 장면이 끊기지 않음"). 마지막 프레임에서 첫 프레임으로 넘어갈 때 바뀌는 픽셀 비율은 평소 한 프레임 변화의 p90 대비 2배 이하다.
6. 세 컷 합본에서 칸마다 자기 주기로 반복하고, 영상은 주기들의 최소공배수마다 처음으로 돌아오고, 파일은 5초 이상이다. 검사 도구의 "칸 N이 자기 주기마다 같은 장면"과 "주기마다 같은 장면"(한 바퀴)이 통과한다. 쓸 수 있는 길이가 1.4초 미만인 칸은 멈춰 있다.
7. 사진 세 장(Live Photo, 일반, Live Photo) 합본은 칩 없이 곧바로 1·3번 칸만 Live Photo 영상으로 반복하고 2번 칸은 멈춰 있다(검사 도구의 "인화지·글자가 멈춰 있음"이 2번 칸까지 포함해 통과). 화면에 `2번은 Live Photo 영상이 없어 멈춰 있어요`가 보인다. 일반 사진만 고르면 사진(JPEG)으로 만든다.
8. 이어 보기로 바꾸면 칩이 사라지고 결과는 JPEG다. 다시 한 컷으로 오면 켠 상태와 영상이 돌아온다(영상은 다시 만들어도 된다).
9. 영상을 만드는 중에 색감을 연속으로 바꾸면 마지막 편집의 영상만 남는다. 그 전까지 공유·저장은 잠겨 있다. 편집기를 닫으면 `tmp/ChalNaMotion` 아래 그 세션의 파일이 없다.
10. 동작 줄이기를 켜면 미리보기가 자동 재생되지 않는다. 재생 버튼으로 반복 재생할 수 있다. 저장되는 파일은 같다.
11. 사진 추가 권한을 거부하면 기존 권한 안내가 나온다. 영상 저장·공유는 영상 생성 횟수를 바꾸지 않는다.
12. 영어·일본어 실행(`-AppleLanguages "(en)"`, `"(ja)"`)에서 한국어 키가 그대로 보이지 않는다.
13. 렌더 중 칸마다 보관하는 원본 프레임은 겹침 12장뿐이다. 실기기에서 한 컷 스토리 영상을 만드는 시간과 최대 메모리를 측정해 PR 설명에 기록한다.

## 검증

### 단위·픽셀 테스트(Swift Testing)

`Modules/FilmStillFeature/Tests/`에 다음 파일을 둔다.

- `MotionLoopPlanTests`
  - 예시 숫자(`w0 = 321`, `k = 51`, `L = 90`)
  - 클립 시작 직후의 대표 프레임 이동
  - `N`이 짧아 멈춘 칸이 되는 경계(`N = 41`이면 멈춤, `N = 42`면 `L = 30`)
  - 0.5초 단위 주기와 겹침(6~12), 칸마다 자기 주기, 한 바퀴는 최소공배수(줄이지 않음, 멈춘 칸은 끼지 않음), 5초를 채우는 반복 횟수
  - `outputIndex`가 0번에서 대표 프레임을 가리키는지
  - 섞기 비중의 양 끝(`1/13`, `12/13`)
- `MotionRangeFinderTests`
  - 변화 비율 배열(컷 없음, 컷 하나, 대표 시각 바로 앞의 컷, 작은 자막 변화)
  - 기존 `movie()` 도우미 방식으로 컷이 있는 합성 영상을 만들어 확인
- `MotionPrintRendererTests`
  - 칸의 색으로 원본 프레임 번호를 새긴 합성 영상(예: 회색값 = 40 + 2 × 번호)을 쓴다.
  - 출력 `j`번 프레임의 칸 색이 `C[(k + j) mod L]`의 기대값(섞기 포함)과 맞는지 확인한다.
  - 칸 밖 픽셀이 모든 프레임에서 같은지 확인한다.
  - 0번 프레임이 `jpeg(at:)`와 같은지 확인한다.
  - 형식(크기·프레임 수·오디오·색 태그·주기마다 키프레임)을 확인한다.
- `FilmStillFeatureMotionTests`(TestStore)
  - 칩 표시 규칙(모드·입력)
  - 정지 렌더 뒤 영상 요청
  - 편집 시 취소와 최신 우선
  - 잠금, 저장 경로(한 장/연작)
  - 실패 문구, 이어 보기 왕복 보존

`Modules/PhotosService/Tests/`에는 다음을 둔다.

- still-image-time 읽기: `AVAssetWriterInputMetadataAdaptor`로 메타데이터 트랙을 넣은 합성 mov를 쓴다.
- `saveVideosToPhotoLibrary`의 사전 검사: 크기가 섞이거나 개수가 틀리면 거부한다.

### 영상 검사 도구 — `scripts/motion-print-inspect.swift`

Claude Code는 영상을 재생해 볼 수 없다. 이 도구가 MP4를 프레임으로 풀어 보여 준다.

```bash
swift scripts/motion-print-inspect.swift <output.mp4> --layout <layout.json> --strict
```

- 결과 폴더(`<영상 이름>-inspect/`)
  - `report.json`: 모든 수치
  - `contact-sheet.png`: 고르게 뽑은 8프레임
  - `motion-map.png`: 첫 프레임에서 달라진 곳을 붉은·노란색으로 칠하고 `moving` 사각형을 초록 선으로 겹친 그림. **초록 선 밖에 색이 있으면 고정돼야 할 곳이 움직인 것이다.**
  - `seam.png`: 마지막 프레임 · 첫 프레임 · 4배 증폭한 차이
  - `still-diff.png`: 포스터 · 첫 프레임 · 차이
- 그림은 `Read`로 열어 직접 본다.
- 점검 항목
  - 인화지·글자가 멈춰 있음
  - 사진 칸이 실제로 움직임
  - 끝과 처음이 이어짐
  - 중간에 장면이 끊기지 않음
  - 주기마다 같은 장면, 저장 길이가 주기의 정수 배(주기 = 한 바퀴)
  - 칸 N이 자기 주기마다 같은 장면(`cellPeriods`가 있을 때)
  - 첫 프레임 = 정지 미리보기
  - 출력 크기, 30fps, 프레임 수, 소리 없음, 회전 없음, H.264·BT.709
- `--layout` 없이 `--moving x,y,w,h`, `--still`, `--period`를 직접 줄 수 있다. 아무것도 주지 않아도 `report.json`의 `detectedMotion`이 실제로 움직인 범위를 알려 준다.
- 이 도구 자체는 합성 영상 네 개로 확인했다.
  - 정상 반복: 전부 PASS
  - 칸 밖이 깜박이는 영상: "멈춰 있음" FAIL
  - 반복 없이 한 방향으로만 움직이는 영상: "이어짐"·"주기" FAIL
  - 중간에 컷이 있는 영상: "끊기지 않음"·"이어짐" FAIL
- 판정 기준을 바꾸면 이 네 경우가 여전히 구별되는지 다시 확인한다.

### 시뮬레이터와 실기기

- 시각 검증은 실제 미디어로 한다. devMock 픽스처는 시각 검증 채널이 아니다(CLAUDE.md).
- 필름 입력: Studio 시뮬레이터에서 실제 사진으로 필름을 만든 뒤 한 장 만들기에서 칩을 켜고 저장한다. 그런 다음 앱 컨테이너의 임시 폴더에서 MP4와 `layout.json`을 꺼내 검사 도구를 돌린다.

```bash
xcrun simctl get_app_container booted ios.inho.ChalNa data
```

  위 경로 아래 `tmp/ChalNaMotion/`을 본다.
- Live Photo: 시뮬레이터 보관함에는 Live Photo가 없다. 대표 사진 JPEG와 쌍 MOV를 만들어 넣는 도우미가 필요하다.
  - **확인한 사실(2026-12-15):** 같은 content identifier를 넣은 JPEG·MOV를 `xcrun simctl addmedia <기기> a.JPG a.MOV`로 함께 넣으면 Live Photo가 된다(`PHAsset.mediaSubtypes`에 `.photoLive`). `PHAssetCreationRequest`를 쓰지 않아도 된다.
  - **선택기 함정:** SwiftUI `PhotosPickerItem.supportedContentTypes`는 Live Photo도 `public.jpeg`만 알려 줬다(`matching: .any(of: [.images, .livePhotos])`로 바꿔도 같았다). 지금은 `PHPickerViewController`의 `NSItemProvider`를 쓰지만, 같은 이유로 `canLoadObject(ofClass: PHLivePhoto.self)`만 믿지 않고 `PHLivePhoto`를 실제로 받아 본다. 일반 사진은 곧바로 실패하고 Live Photo는 0.1~0.4초다. 사진을 읽는 동안 함께 확인한다(`PrintPhotoSet.load`).
  - **전체 화면 확인 함정:** 전체 화면 커버 아래에서도 홈 버튼(`home.printPhotos`)은 접근성 트리에 남는다(`exists` 가 계속 true, 2026-12-15 실측). 그래서 UI 테스트(`PhotoPrintUITests.assertPickerCoversTheStatusBar`)는 화면 전체 스크린샷에서 상태 막대 뒤 양 끝 픽셀이 선택기의 흰 바탕(250 이상)인지 본다. 시트면 그 자리에 뒤로 물러난 홈(종이색 #F8F6F0 이하)이 보여 실패한다. 선택기는 다른 프로세스 화면이라 앱 스크린샷이 아니라 `XCUIScreen.main.screenshot()`을 쓴다.
  - 두 파일에 같은 content identifier를 넣는다(JPEG는 Apple MakerNote 17번, MOV는 `com.apple.quicktime.content.identifier`와 still-image-time 메타데이터 트랙).
  - `PHAssetCreationRequest`에 `.photo`와 `.pairedVideo`로 함께 추가한다.
  - 넣은 뒤 `PHAsset.mediaSubtypes`에 `.photoLive`가 있는지 확인한다.
  - 6단계 시작 때 이 도우미를 먼저 만든다. 실패하면 실기기의 실제 Live Photo로 검증한다.
- UI 테스트: `PhotoPrintUITests`(Studio 시뮬레이터 전용)에 한 케이스를 추가한다. 위 Live Photo 픽스처가 있을 때만 실행하고, 없으면 건너뛴다.
  - 사진 고르기
  - 칩 존재
  - 켜기
  - `filmStill.share`가 `영상 공유`로 활성화될 때까지 대기
  - 저장 후 `사진 앱에 영상으로 저장했어요`
- 인스타그램 확인(수동, 실기기): 스토리와 피드에 각각 올려 반복 이음매와 색이 사진 앱 재생과 같은지 본다.

## 하지 말 것

- `requestMediaDataWhenReady(on:)` 같은 `DispatchQueue` 기반 API를 쓰지 않는다. GCD는 금지다. `StillPhotoMovie.swift`처럼 `isReadyForMoreMediaData`를 `Task.sleep`으로 기다린다.
- 프레임마다 팔레트·흐린 여백·표지를 다시 계산하지 않는다(깜박임과 낭비).
- 원본 창 전체(최대 102프레임 × 칸 수)를 메모리에 올리지 않는다.
- 고화질 정지 사진과 영상 프레임을 한 영상 안에 섞지 않는다.
- 꺼짐 상태의 정지 경로를 바꾸지 않는다. 리팩터 뒤에도 기존 테스트를 수정하지 않고 통과해야 한다.
- 칩·괄호·재생 버튼을 출력 파일에 그리지 않는다.
- 색·글자·모서리는 `ChalNaColor`·`ChalNaTypography`·`ChalNaRadius` 토큰만 쓴다(`scripts/design-lint.sh`).
- `print()`로 UI 테스트 중 값을 확인하지 않는다. 앱 컨테이너 파일로 남긴다(CLAUDE.md "검증 방법").

## 정해 두지 않은 것

결정이 필요해지면 구현을 멈추고 사용자에게 묻는다.

- 사진 앱에 영상 대신 Live Photo(대표 사진+쌍 영상)로 저장하는 선택지를 둘지.
- 소리를 넣을지. v1은 소리가 없다. 필름 음악이나 Live Photo 소리는 넣지 않는다.
- 완성 화면에서 연 경우 EditSession의 실제 클립 경계를 쓰고, 보관한 필름에는 경계를 저장할지. v1은 두 경로 모두 장면 전환 감지를 쓴다.
- 루프·바운스 효과를 건 Live Photo. v1은 쌍 영상을 그대로 쓴다.
- 주기 길이를 사용자가 고르게 할지. v1은 최대 3초 고정이다.

## Figma

[인스타그램 / 움직이는 인화](https://www.figma.com/design/3tHbSyWi4pNhvurAPoyJGm/?node-id=292-2772). 섹션 안의 구성은 다음과 같다.

- 한 컷 — 필름 장면이 움직임(`292:2831`)
- 세 컷 — 세 장면이 함께 움직임(`292:2868`)
- 세 장 따로 — Live Photo만 움직임(`292:2917`)
- 저장 완료 — 사진 앱에 영상으로 저장(`292:2997`)
- 디자인 메모: 움직이는 영역과 반복(`292:2773`)
- 컴포넌트: 움직이는 사진 / 토글(`292:2819`), 움직이는 사진 / 썸네일 표시(`292:2820`)

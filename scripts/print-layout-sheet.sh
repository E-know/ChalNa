#!/bin/zsh
# 라이브 포토카드 배치 견본을 다시 만든다.
# 실제 `PrintLayoutGeometry` 로 그리기 위해 단위 테스트 하나를 돌려 결과를 받는다(계산을 복제하지 않는다).
# 사용: scripts/print-layout-sheet.sh [출력 폴더] [시뮬레이터 이름 또는 id]
#   출력 폴더 기본값은 docs/plans 이고, print-layout-sheet.svg 를 2026-12-15-photo-layouts-sheet.svg 로 복사한다.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:-docs/plans}"
DEVICE="${2:-}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
if [[ -z "$DEVICE" ]]; then
  DEVICE="$(xcrun simctl list devices booted -j | python3 -c 'import json,sys; d=[x for v in json.load(sys.stdin)["devices"].values() for x in v]; print(d[0]["udid"] if d else "")')"
fi
[[ -n "$DEVICE" ]] || { echo "부팅된 시뮬레이터가 없습니다. 두 번째 인자로 시뮬레이터를 지정하세요." >&2; exit 1; }
if [[ "$DEVICE" == *-*-*-*-* ]]; then DEST="id=$DEVICE"; else DEST="platform=iOS Simulator,name=$DEVICE"; fi
TEST_RUNNER_LAYOUT_SHEET_DIR="$TMP" xcodebuild -workspace ChalNa.xcworkspace -scheme FilmStillFeature \
  -destination "$DEST" test \
  -only-testing:"FilmStillFeatureTests/PrintLayoutGeometryTests/sheetDrawsEveryExampleWithTheRealGeometry()" \
  >/dev/null
mkdir -p "$OUT"
if [[ "$OUT" == "docs/plans" ]]; then
  cp "$TMP/print-layout-sheet.svg" "$OUT/2026-12-15-photo-layouts-sheet.svg"
else
  cp "$TMP/print-layout-sheet.svg" "$TMP/print-layout-scores.md" "$OUT/"
fi
echo "견본: $OUT"
cat "$TMP/print-layout-scores.md"

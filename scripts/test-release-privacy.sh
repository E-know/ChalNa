#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
export CI_PRIMARY_REPOSITORY_PATH="$PWD" CI_ARCHIVE_PATH="$root/Fixture.xcarchive"
export CI_XCODEBUILD_ACTION=archive CI_XCODEBUILD_EXIT_CODE=0
app="$CI_ARCHIVE_PATH/Products/Applications/ChalNa.app"
mkdir -p "$app"
python3 - "$app" <<'PY'
from pathlib import Path
import sys, plistlib
app = Path(sys.argv[1])
(app / 'Info.plist').write_bytes(plistlib.dumps({'CFBundleExecutable': 'ChalNa'}))
(app / 'ChalNa').write_bytes(b'fixture')
PY
run_check() { ci_scripts/ci_post_xcodebuild.sh; }
must_fail() {
    if run_check >/dev/null 2>&1; then
        echo 'The release check accepted a contaminated bundle' >&2
        exit 1
    fi
}
run_check
mkdir -p "$app/PlugIns/Example.xctest"
must_fail
rmdir "$app/PlugIns/Example.xctest"
touch "$app/Example.storekit"
must_fail
rm "$app/Example.storekit"
echo 'TelegramFeedbackBotToken' >> "$app/ChalNa"
must_fail
CI_XCODEBUILD_ACTION=test run_check
CI_XCODEBUILD_EXIT_CODE=65 run_check
echo 'Release check fixtures passed.'

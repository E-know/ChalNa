#!/bin/sh
# Never print the build environment or the contents of a signed app.
set -eu
[ "${CI_XCODEBUILD_ACTION:-}" = "archive" ] || exit 0
[ "${CI_XCODEBUILD_EXIT_CODE:-0}" = 0 ] || exit 0
cd "${CI_PRIMARY_REPOSITORY_PATH:?}"
scripts/check-release-privacy.sh "${CI_ARCHIVE_PATH:?}/Products/Applications/ChalNa.app"

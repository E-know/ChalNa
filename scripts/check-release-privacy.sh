#!/bin/sh
# Usage: scripts/check-release-privacy.sh path/to/ChalNa.app
# Never print matches or property values in CI logs.
set -eu
app=${1:?Pass a Release .app directory}
test -d "$app"
test -f "$app/Info.plist"
python3 - "$app" <<'PY'
import mmap
import pathlib
import plistlib
import sys

app = pathlib.Path(sys.argv[1])
with (app / "Info.plist").open("rb") as stream:
    info = plistlib.load(stream)
if "TelegramFeedbackBotToken" in info or "TelegramFeedbackChatID" in info:
    raise SystemExit("Found retired feedback configuration keys in Release Info.plist")
if not (app / info["CFBundleExecutable"]).is_file():
    raise SystemExit("Missing Release executable")
markers = (b"api.telegram.org/bot", b"TelegramFeedbackBotToken", b"TelegramFeedbackChatID",
           b"TELEGRAM_FEEDBACK_BOT_TOKEN", b"TELEGRAM_FEEDBACK_CHAT_ID")
for item in app.rglob("*"):
    if item.is_symlink() or not item.is_file():
        continue
    if item.suffix in (".storekit", ".xctest", ".xcconfig"):
        raise SystemExit("Found a development or test configuration in the Release bundle")
    if item.stat().st_size == 0:
        continue
    with item.open("rb") as stream, mmap.mmap(stream.fileno(), 0, access=mmap.ACCESS_READ) as content:
        if any(content.find(marker) != -1 for marker in markers):
            raise SystemExit("Found retired feedback configuration in the Release bundle")
print("Release bundle passed feedback configuration and test file checks.")
PY

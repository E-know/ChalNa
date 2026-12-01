#!/bin/sh
set -eu

cd "${CI_PRIMARY_REPOSITORY_PATH:?}"

if [ -n "${TELEGRAM_FEEDBACK_BOT_TOKEN:-}" ]; then
    (
        umask 077
        printf 'TELEGRAM_FEEDBACK_BOT_TOKEN = %s\nTELEGRAM_FEEDBACK_CHAT_ID = %s\n' \
            "$TELEGRAM_FEEDBACK_BOT_TOKEN" "${TELEGRAM_FEEDBACK_CHAT_ID:-}" \
            > Tuist/Config/TelegramFeedback.local.xcconfig
    )
fi

if ! command -v mise >/dev/null 2>&1; then
    brew install mise
fi

tuist_tool=tuist@4.209.0
mise install "$tuist_tool"
mise exec "$tuist_tool" -- tuist install
mise exec "$tuist_tool" -- tuist generate --no-open

#!/bin/bash
# Capture actual, localized UI for independent App Store creative assets.
set -euo pipefail
if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
    echo "usage: $0 <simulator-udid> [YYYY-MM-DD]" >&2
    exit 2
fi
CAPTURE_UDID="$1"
RUN_DATE="${2:-$(date +%F)}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT/scripts/prepare_marketing_simulator.sh" "$CAPTURE_UDID"
for LOCALE in zh-Hans en; do
    APPLE_LOCALE=zh_CN
    if [ "$LOCALE" = en ]; then APPLE_LOCALE=en_US; fi
    RAW_DIR="$ROOT/marketing/screenshots/$RUN_DATE/creative/$LOCALE/raw"
    mkdir -p "$RAW_DIR"
    for SCENE in dog-home cat-reminders bird-home; do
        ARGS=(-AppleLanguages "($LOCALE)" -AppleLocale "$APPLE_LOCALE" -zojiMarketingDemo -zojiMarketingCreativeAssets)
        if [ "$SCENE" = bird-home ]; then ARGS+=(-zojiMarketingBird); fi
        if [ "$SCENE" = cat-reminders ]; then ARGS+=(-zojiMarketingCat -zojiMarketingRemindersScreenshot); fi
        xcrun simctl launch --terminate-running-process "$CAPTURE_UDID" com.haoqianglyu.zoji "${ARGS[@]}"
        sleep 4
        xcrun simctl io "$CAPTURE_UDID" screenshot "$RAW_DIR/$SCENE.png"
    done
done

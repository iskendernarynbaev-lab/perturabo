#!/bin/sh
# Собирает и запускает приложение. Сборка лежит вне «Документов»: синхронизация iCloud ломает подпись.
# ./run.sh build — только собрать.
set -e
cd "$(dirname "$0")"
OUT="$HOME/Library/Developer/Xcode/DerivedData/AgentBuilder-cli"
LOG="$(mktemp)"
xcodebuild -project AgentBuilder.xcodeproj -scheme AgentBuilder -configuration "${CONFIG:-Debug}" \
  -derivedDataPath "$OUT" build > "$LOG" 2>&1 || { grep -E "error:" "$LOG" || tail -20 "$LOG"; exit 1; }
APP="$OUT/Build/Products/${CONFIG:-Debug}/AgentBuilder.app"
echo "$APP"
[ "$1" = build ] || open "$APP"

#!/bin/sh
# Прогоняет тесты. Отдельная папка сборки, чтобы не мешать run.sh.
cd "$(dirname "$0")"
LOG="$(mktemp)"
xcodebuild -project AgentBuilder.xcodeproj -scheme AgentBuilder \
  -derivedDataPath "$HOME/Library/Developer/Xcode/DerivedData/AgentBuilder-tests" test > "$LOG" 2>&1
STATUS=$?
grep -E "error:|Executed|TEST (SUCCEEDED|FAILED)" "$LOG" | sort -u
exit $STATUS

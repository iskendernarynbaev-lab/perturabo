#!/bin/sh
# Прогоняет тесты. Отдельная папка сборки, чтобы не мешать run.sh.
# Часть тестов разговаривает с настоящим harness: берём его из собранного приложения.
cd "$(dirname "$0")"
LOG="$(mktemp)"
OUT="$HOME/Library/Developer/Xcode/DerivedData/AgentBuilder-tests"
# Приставку TEST_RUNNER_ xcodebuild снимает, а остальное передаёт тестам.
export TEST_RUNNER_HARNESS="$OUT/Build/Products/Debug/AgentBuilder.app/Contents/Helpers/harness"
xcodebuild -project AgentBuilder.xcodeproj -scheme AgentBuilder -derivedDataPath "$OUT" test > "$LOG" 2>&1
STATUS=$?
grep -E "error:|Executed|skipped \(|TEST (SUCCEEDED|FAILED)" "$LOG" | sort -u
exit $STATUS

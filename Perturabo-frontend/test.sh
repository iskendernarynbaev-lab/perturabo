#!/bin/sh
# Прогоняет тесты. Отдельная папка сборки, чтобы не мешать run.sh.
# Если установлен Go, собирает harness: часть тестов разговаривает с настоящим.
cd "$(dirname "$0")"
LOG="$(mktemp)"
OUT="$HOME/Library/Developer/Xcode/DerivedData/AgentBuilder-tests"
if command -v go > /dev/null; then
  (cd ../perturabo-backend && CGO_ENABLED=0 go build -o "$OUT/harness" ./cmd/harness) || exit 1
  # Приставку TEST_RUNNER_ xcodebuild снимает, а остальное передаёт тестам.
  export TEST_RUNNER_HARNESS="$OUT/harness"
else
  echo "Go не установлен: тесты с настоящим harness пропущены"
fi
xcodebuild -project AgentBuilder.xcodeproj -scheme AgentBuilder -derivedDataPath "$OUT" test > "$LOG" 2>&1
STATUS=$?
grep -E "error:|Executed|skipped \(|TEST (SUCCEEDED|FAILED)" "$LOG" | sort -u
exit $STATUS

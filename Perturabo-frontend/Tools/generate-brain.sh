#!/bin/sh
# Пересоздаёт AgentBuilder/Resources/brain.bin. Нужен, только если меняется форма или рисунок дорожек.
set -e
cd "$(dirname "$0")/.."
BIN="$(mktemp -d)/brain-generator"
xcrun swiftc -O -swift-version 5 Tools/BrainGenerator/main.swift -o "$BIN"
"$BIN" AgentBuilder/Resources/brain.bin

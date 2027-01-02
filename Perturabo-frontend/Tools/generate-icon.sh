#!/bin/sh
# Пересоздаёт иконку приложения. Нужен, только если меняется LogoMark.swift или оформление иконки.
set -e
cd "$(dirname "$0")/.."
DIR="$(mktemp -d)"
trap 'rm -rf "$DIR"' EXIT
xcrun swiftc -swift-version 5 Tools/IconGenerator/main.swift AgentBuilder/DesignSystem/LogoMark.swift -o "$DIR/icon-generator"
"$DIR/icon-generator" "${1:-AgentBuilder/Resources/Assets.xcassets/AppIcon.appiconset}"

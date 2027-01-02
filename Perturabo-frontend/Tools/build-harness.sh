#!/bin/sh
# Шаг сборки Xcode: собирает harness из соседней папки, кладёт в приложение и подписывает.
# Само приложение Xcode подписывает позже, вместе с уже готовым harness.
set -e
# Xcode не знает, куда Homebrew и установщик Go кладут программы.
PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:/usr/local/go/bin"
command -v go > /dev/null || { echo "error: для сборки нужен Go: brew install go"; exit 1; }

OUT="$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH/Helpers"
mkdir -p "$OUT" "$DERIVED_FILE_DIR"
cd "$SRCROOT/../perturabo-backend"

set --
for ARCH in $ARCHS; do
  case "$ARCH" in
    arm64) GOARCH=arm64;;
    x86_64) GOARCH=amd64;;
    *) echo "error: неизвестная архитектура $ARCH"; exit 1;;
  esac
  # -trimpath: в программе не остаётся путей с этого компьютера.
  CGO_ENABLED=0 GOOS=darwin GOARCH=$GOARCH go build -trimpath -ldflags "-s -w -X main.version=$MARKETING_VERSION" \
    -o "$DERIVED_FILE_DIR/harness-$ARCH" ./cmd/harness
  set -- "$@" "$DERIVED_FILE_DIR/harness-$ARCH"
done
lipo -create "$@" -output "$OUT/harness"
codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" --identifier "$PRODUCT_BUNDLE_IDENTIFIER.harness" --timestamp=none "$OUT/harness"

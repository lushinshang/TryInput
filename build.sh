#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="TryInput"
BUNDLE_DIR="$PROJECT_DIR/build/${APP_NAME}.app"
CONTENTS_DIR="$BUNDLE_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
INSTALL_DIR="$HOME/Library/Input Methods"
INSTALL_APP="$INSTALL_DIR/${APP_NAME}.app"

echo "==> 1. 編譯 Swift 原始碼..."
rm -rf "$BUNDLE_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

SWIFT_FILES=()
for f in "$PROJECT_DIR"/Sources/*.swift; do
    SWIFT_FILES+=("$f")
done

swiftc \
    -O \
    -module-cache-path "$PROJECT_DIR/build/swift-cache" \
    -target arm64-apple-macosx13.0 \
    -framework Carbon \
    -framework Cocoa \
    -framework InputMethodKit \
    -Xlinker -weak_framework -Xlinker FoundationModels \
    "${SWIFT_FILES[@]}" \
    -o "$MACOS_DIR/$APP_NAME"

echo "==> 2. 組裝 ${APP_NAME}.app..."
cp "$PROJECT_DIR/Info.plist" "$CONTENTS_DIR/Info.plist"
if [ -d "$PROJECT_DIR/Resources" ]; then
    cp -R "$PROJECT_DIR/Resources/"* "$RESOURCES_DIR/"
fi

echo "==> 3. ad-hoc 簽章..."
codesign --force --sign - "$BUNDLE_DIR"

echo "==> 4. 驗證 plist 與簽章..."
plutil -lint "$CONTENTS_DIR/Info.plist"
codesign --verify --strict --verbose=2 "$BUNDLE_DIR"

if [ "${SKIP_INSTALL:-0}" = "1" ]; then
    echo "==> SKIP_INSTALL=1，略過結束舊程序與安裝至 $INSTALL_DIR"
    exit 0
fi

echo "==> 5. 結束舊的 ${APP_NAME} 程序（若有）..."
pkill -x "$APP_NAME" 2>/dev/null || true

echo "==> 6. 安裝至 $INSTALL_APP..."
mkdir -p "$INSTALL_DIR"
rm -rf "$INSTALL_APP"
cp -R "$BUNDLE_DIR" "$INSTALL_APP"

echo "==> 7. 驗證安裝後的簽章..."
codesign --verify --strict "$INSTALL_APP"

echo ""
echo "安裝完成：$INSTALL_APP"
echo "首次使用提醒：請前往「系統設定 → 鍵盤 → 輸入方式」新增 TryInput（若未出現，請登出再登入）。"

#!/bin/bash
# 构建「键盘清洁.app」—— 在 Finder 里双击本文件，或在终端运行：bash build.command
set -euo pipefail
cd "$(dirname "$0")"

APP="键盘清洁.app"
BIN="KeyboardCleaner"
BUNDLE_ID="com.dehors.keyboardcleaner"

if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo "未找到 Swift 编译器。"
  echo "系统会弹出「安装 Xcode 命令行工具」的窗口，安装完成后请重新运行本脚本。"
  xcode-select --install || true
  exit 1
fi

# 先在临时文件夹里组装和签名，最后整体拷回来。
# 桌面、文稿等文件夹开了 iCloud 同步时，系统会给里面的文件加额外属性，直接在里面签名会失败。
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
STAGE="$TMP/$APP"
mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources"
cp Info.plist "$STAGE/Contents/Info.plist"
if [ -f AppIcon.icns ]; then cp AppIcon.icns "$STAGE/Contents/Resources/AppIcon.icns"; fi

# 尽量同时编译 Apple 芯片（arm64）和 Intel（x86_64）两个版本，合并成一个通用 App。
# 较新的编译工具可能不再支持 Intel，这时只生成 Apple 芯片版本。
SLICES=""
for ARCH in arm64 x86_64; do
  echo "▸ 编译 $ARCH 版本中…"
  OUT="$TMP/$BIN-$ARCH"
  if xcrun swiftc -O -parse-as-library \
       -target "$ARCH-apple-macos12.0" \
       Sources/KeyboardCleaner.swift \
       -o "$OUT"; then
    SLICES="$SLICES $OUT"
  else
    echo "⚠️  $ARCH 版本编译失败，已跳过"
  fi
done

if [ -z "$SLICES" ]; then
  echo "❌ 编译失败，请把上面的报错发给我。"
  exit 1
fi
# shellcheck disable=SC2086
lipo -create $SLICES -output "$STAGE/Contents/MacOS/$BIN"
ARCH_INFO="$(lipo -info "$STAGE/Contents/MacOS/$BIN" 2>&1 || true)"
echo "$ARCH_INFO"
case "$ARCH_INFO" in
  *x86_64*) SUPPORT="Apple 芯片和 Intel 的 Mac" ;;
  *)        SUPPORT="Apple 芯片的 Mac（这台电脑的编译工具没能生成 Intel 版本）" ;;
esac

echo "▸ 签名中…"
xattr -cr "$STAGE"
# 优先用固定的“包标识”作为签名要求；不支持时退回普通签名
if ! codesign --force --sign - --identifier "$BUNDLE_ID" \
       --requirements "=designated => identifier \"$BUNDLE_ID\"" "$STAGE"; then
  echo "（改用普通签名）"
  codesign --force --sign - --identifier "$BUNDLE_ID" "$STAGE"
fi
codesign --verify "$STAGE"
echo "▸ 签名完成"

rm -rf "$APP"
ditto "$STAGE" "$APP"

echo ""
echo "✅ 已生成：$(pwd)/$APP"
echo "   可以在 $SUPPORT 上运行，需要 macOS 12 或更新版本。"
echo "   每次重新编译后，系统都会把它当成一个新程序：打开后按提示重新打开一次「辅助功能」开关即可。"
# 本机构建时在 Finder 里显示生成的 App；GitHub Actions 里跳过
if [ -z "${CI:-}" ]; then open -R "$APP"; fi

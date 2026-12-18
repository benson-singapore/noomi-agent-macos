#!/usr/bin/env bash
# 构建 Release 版 Noomi.app（arm64，ad-hoc 签名）并打成 DMG。本地与 CI 共用同一份脚本。
#
#   build-dmg.sh [--out DIR]       # 默认输出到 <repo>/build
#
# 产物：<out>/Noomi-<版本>-arm64.dmg ；最后一行打印其绝对路径。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
OUT="$ROOT/build"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --out) OUT="$(cd "$(dirname "${2:?}")" && pwd)/$(basename "$2")"; shift 2 ;;
    *) echo "未知参数: $1" >&2; exit 2 ;;
  esac
done

cd "$ROOT"
VERSION="$(.claude/skills/noomi-release/scripts/version.sh show | sed -n 's/^MARKETING_VERSION=//p')"
APP_NAME="Noomi"
DERIVED="$OUT/DerivedData"
STAGE="$OUT/dmg-stage"
DMG="$OUT/$APP_NAME-$VERSION-arm64.dmg"

# 预检：项目要求 macOS 27 SDK，SDK 不够时尽早、明确地失败
SDK_VER="$(xcrun --sdk macosx --show-sdk-version 2>/dev/null || echo 0)"
if [[ "${SDK_VER%%.*}" -lt 27 ]]; then
  echo "当前 macOS SDK 是 $SDK_VER，项目需要 27+（Xcode 27）。请 xcode-select 到 Xcode 27。" >&2
  exit 1
fi

rm -rf "$DERIVED" "$STAGE" "$DMG"
mkdir -p "$OUT"

echo "==> 构建 $APP_NAME $VERSION (Release, arm64, ad-hoc)"
xcodebuild \
  -project Noomi.xcodeproj -scheme "$APP_NAME" -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$DERIVED" \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
  build | tail -n 25

APP="$DERIVED/Build/Products/Release/$APP_NAME.app"
[[ -d "$APP" ]] || { echo "没有产出 $APP" >&2; exit 1; }

echo "==> 校验 ad-hoc 签名"
SIG="$(codesign -dv --verbose=4 "$APP" 2>&1)"
echo "$SIG" | grep -E "^(Identifier|Signature|Sealed Resources|CodeDirectory)" || true
echo "$SIG" | grep -q "Signature=adhoc" || { echo "不是 ad-hoc 签名" >&2; exit 1; }
if echo "$SIG" | grep -q "Sealed Resources=none"; then
  echo "仅 linker-signed（Sealed Resources=none），资源未封存" >&2; exit 1
fi
codesign --verify --deep --strict "$APP"

BUNDLE_VER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
[[ "$BUNDLE_VER" == "$VERSION" ]] || { echo "App 内版本 $BUNDLE_VER ≠ 工程版本 $VERSION" >&2; exit 1; }

echo "==> 打包 DMG"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "$APP_NAME $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
rm -rf "$STAGE"
hdiutil verify "$DMG" >/dev/null

echo "$DMG"

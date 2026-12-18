#!/usr/bin/env bash
# 读取 / 同步 Noomi 的版本号。版本的唯一来源是 Noomi.xcodeproj/project.xcproj 里的
#   MARKETING_VERSION（对外版本，X.Y.Z）与 CURRENT_PROJECT_VERSION（构建号，整数）。
#
#   version.sh show                 # 打印 MARKETING_VERSION / CURRENT_PROJECT_VERSION
#   version.sh set 1.1.0            # 设置 MARKETING_VERSION，构建号 +1
#   version.sh set 1.1.0 --keep-build   # 只改版本号，不动构建号（重建同一版本时用）
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
PROJ="$ROOT/Noomi.xcodeproj/project.xcproj"
[[ -f "$PROJ" ]] || { echo "找不到 $PROJ" >&2; exit 1; }

get() { grep -E "^[[:space:]]*\"$1\": \"[^\"]*\"," "$PROJ" | head -n1 | sed -E 's/.*: "([^"]*)".*/\1/'; }

case "${1:-show}" in
  show)
    echo "MARKETING_VERSION=$(get MARKETING_VERSION)"
    echo "CURRENT_PROJECT_VERSION=$(get CURRENT_PROJECT_VERSION)"
    ;;
  set)
    NEW="${2:?用法: version.sh set X.Y.Z [--keep-build]}"
    [[ "$NEW" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "版本号必须是 X.Y.Z: $NEW" >&2; exit 2; }
    BUILD="$(get CURRENT_PROJECT_VERSION)"
    [[ "$BUILD" =~ ^[0-9]+$ ]] || { echo "CURRENT_PROJECT_VERSION 不是整数: $BUILD" >&2; exit 1; }
    [[ "${3:-}" == "--keep-build" ]] || BUILD=$((BUILD + 1))
    sed -i '' -E \
      -e "s/^([[:space:]]*\"MARKETING_VERSION\": )\"[^\"]*\"/\1\"$NEW\"/" \
      -e "s/^([[:space:]]*\"CURRENT_PROJECT_VERSION\": )\"[^\"]*\"/\1\"$BUILD\"/" "$PROJ"
    "$0" show
    ;;
  *) echo "用法: version.sh show | set X.Y.Z [--keep-build]" >&2; exit 2 ;;
esac

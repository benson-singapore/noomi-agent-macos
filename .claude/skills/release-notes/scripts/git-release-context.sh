#!/usr/bin/env bash
# 只读取证脚本：为某个版本的更新日志收集 Git 证据。不创建、不修改任何文件。
#
# 用法：
#   git-release-context.sh                        # 取最新 tag，范围 = 上一个 tag..该 tag
#   git-release-context.sh --tag v0.2.0           # 已存在的 tag
#   git-release-context.sh --target-tag v0.2.0 [--from-tag v0.1.0]
#                                                 # 尚未打 tag 的计划发布：范围 = from-tag..HEAD
#
# 输出 KEY=value 与 [COMMITS] / [STAT] 段，便于直接引用。
set -euo pipefail

TAG="" ; TARGET_TAG="" ; FROM_TAG=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --tag)        TAG="${2:?--tag 需要参数}"; shift 2 ;;
    --target-tag) TARGET_TAG="${2:?--target-tag 需要参数}"; shift 2 ;;
    --from-tag)   FROM_TAG="${2:?--from-tag 需要参数}"; shift 2 ;;
    -h|--help)    sed -n '2,10p' "$0"; exit 0 ;;
    *) echo "未知参数: $1" >&2; exit 2 ;;
  esac
done

git rev-parse --git-dir >/dev/null 2>&1 || { echo "不在 Git 仓库内" >&2; exit 1; }

if [[ -n "$TARGET_TAG" ]]; then
  # 计划发布：目标 tag 还不存在，以 HEAD 代替
  if git rev-parse -q --verify "refs/tags/$TARGET_TAG" >/dev/null; then
    echo "WARNING=目标 tag $TARGET_TAG 已存在，将以该 tag 为终点" >&2
    END_REF="$TARGET_TAG"; PLANNED=false
  else
    END_REF="HEAD"; PLANNED=true
  fi
  NAME="$TARGET_TAG"
  PREV="$FROM_TAG"
else
  if [[ -z "$TAG" ]]; then
    TAG="$(git tag --sort=-v:refname | head -n 1)"
    [[ -n "$TAG" ]] || { echo "仓库没有任何 tag；请用 --target-tag 描述首发" >&2; exit 1; }
  fi
  git rev-parse -q --verify "refs/tags/$TAG" >/dev/null || { echo "tag 不存在: $TAG" >&2; exit 1; }
  END_REF="$TAG"; PLANNED=false; NAME="$TAG"
  # 上一个 tag：按版本倒序，取 TAG 之后的一个
  PREV="$(git tag --sort=-v:refname | awk -v t="$TAG" 'f{print; exit} $0==t{f=1}')"
fi

if [[ -n "$PREV" ]]; then
  git rev-parse -q --verify "refs/tags/$PREV" >/dev/null || { echo "from-tag 不存在: $PREV" >&2; exit 1; }
  RANGE="$PREV..$END_REF"; INITIAL=false
else
  RANGE="$END_REF"; INITIAL=true
fi

echo "TAG=$NAME"
echo "PLANNED_RELEASE=$PLANNED"
echo "TAG_COMMIT=$(git rev-parse --short "$END_REF")"
echo "TAG_DATE=$(git log -1 --format=%aI "$END_REF")"
echo "TAG_SUBJECT=$(git log -1 --format=%s "$END_REF")"
echo "PREVIOUS_TAG=${PREV:-}"
echo "RANGE=$RANGE"
echo "INITIAL_RELEASE=$INITIAL"
echo "COMMIT_COUNT=$(git rev-list --count "$RANGE")"
echo
echo "[COMMITS]"
git log --no-merges --format='%h %aI %s' "$RANGE"
echo
echo "[STAT]"
if [[ "$INITIAL" == true ]]; then
  git diff --stat "$(git hash-object -t tree /dev/null)" "$END_REF" | tail -n 40
else
  git diff --stat "$PREV" "$END_REF" | tail -n 40
fi

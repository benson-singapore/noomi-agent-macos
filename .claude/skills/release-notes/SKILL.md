---
name: release-notes
description: 检查或生成版本更新日志（Release Note）。当用户说“检查更新日志”“添加/更新更新日志”“写个版本日志”“补 release note”，或发布流程需要为某个 tag 写 docs/update/vX.Y.Z.md 时使用。只读取 Git 证据，不编造内容。
---

# release-notes：更新日志生成（通用底座）

只负责“写什么”：用只读脚本从 Git 历史收集证据，写出 `docs/update/<tag>.md`。
“何时发、怎么发”由 `noomi-release` 负责，本 skill 不打 tag、不推送、不构建。

## 取证脚本（只读）

```bash
# 已存在的 tag（省略 --tag 则取版本号最高的 tag）
.claude/skills/release-notes/scripts/git-release-context.sh --tag v1.0.0

# 尚未打 tag 的计划发布：最新 tag → HEAD
.claude/skills/release-notes/scripts/git-release-context.sh \
  --target-tag v1.1.0 \
  --from-tag "$(git tag --sort=-v:refname | head -n 1)"
```

仓库完全没有 tag 时，去掉 `--from-tag`，脚本按**首发**处理（范围 = HEAD 的全部历史），笔记里要说明这是首发。

输出：`TAG` `TAG_COMMIT` `TAG_DATE` `PREVIOUS_TAG` `RANGE` `INITIAL_RELEASE` `COMMIT_COUNT`，以及 `[COMMITS]`（`hash 时间 标题`）和 `[STAT]`（变更统计）。

## 模式

### Check（只审计）
1. `git tag --sort=-v:refname` 与 `ls docs/update/`。
2. 报告：每个 tag 是否有同名笔记、文件名是否**精确等于** tag 名（`v1.0.0.md`）、最新 tag 是否缺笔记。
3. 问用户是否补齐；**未经确认不写任何文件**。

### Generate（写笔记）
1. 运行取证脚本，只依据其输出写作。
2. 写入 `docs/update/<tag>.md`（文件名必须精确等于 tag 名），默认中文。
3. 已存在同名笔记时先读它，做增量更新，不整篇推翻用户手写的部分。

## 笔记结构

```markdown
# Noomi vX.Y.Z

- **版本**：vX.Y.Z
- **发布时间**：YYYY-MM-DD
- **平台**：macOS 27+，Apple Silicon（arm64）

## 概述
一两句话说明这一版的主题。

## 新功能 / 变更
- 来自 `feat` / `refactor` / `perf` 等提交，按用户可感知的功能归并改写，不要照抄 commit。

## 修复
- 来自 `fix` 提交；没有就写“无”。

## 安装与首次打开
（见下文固定段落）

## 构建/发布说明
流水线预期产出：`Noomi-X.Y.Z-arm64.dmg`。

## 来源范围
- 范围：`<RANGE>`（首发则写“仓库全部历史”）
- 提交：`abc1234` 标题 …（保留 hash，保证可审计）
```

分类依据 commit 规范：`feat(scope):` → 新功能，`fix:` → 修复，`docs/chore/test` 只在对用户有意义时提一句。

### 固定段落：安装与首次打开

Noomi 使用 **ad-hoc 签名**，没有 Apple 公证，Gatekeeper 会拦截首次打开。每份笔记都必须包含：

```markdown
## 安装与首次打开

本应用使用 ad-hoc 签名，未经 Apple 公证，首次打开需要手动确认：

1. 打开 DMG，把 `Noomi.app` 拖到“应用程序”；
2. 右键 `Noomi` → **打开** → 再点一次“打开”；
3. 或在终端执行：`xattr -dr com.apple.quarantine /Applications/Noomi.app`
```

用户若反馈“应用已损坏”，先检查该版本构建里的 ad-hoc 签名校验（`codesign -dv` 应为 `Signature=adhoc`），不要建议关闭 Gatekeeper。

## 红线

- **不得编造**历史中没有的功能、修复、测试结果、性能数字。
- 不确定某个提交的用户影响时，如实按提交标题表述，或放进“来源范围”而不是正文夸大。
- 在发布流水线确认成功前，不得写“构建已通过”之类的结论；“构建/发布说明”只写预期产出。

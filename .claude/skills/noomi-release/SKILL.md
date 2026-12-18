---
name: noomi-release
description: 发布 Noomi 新版本：确认版本号 → 生成更新日志 → 同步版本 → 构建 ad-hoc 签名的 DMG → 提交打 tag 推送 → 创建 GitHub Release 并上传安装包。当用户说“打包”“构建”“发布”“发版”“出 DMG”“发到 GitHub Releases”“release”时使用。
---

# noomi-release：发布编排

编排者：决定**何时发、怎么发、发完如何验证**。“写什么”交给 `release-notes`（`.claude/skills/release-notes/SKILL.md`）。
本 skill 只存在于本项目 `.claude/skills/`，不是全局 skill。

## 项目事实

| 项 | 值 |
|---|---|
| 应用 / 产物 | `Noomi.app`（`LSUIElement` 菜单栏应用），`build/Noomi-X.Y.Z-arm64.dmg` |
| 版本来源（唯一） | `Noomi.xcodeproj/project.xcproj` 的 `MARKETING_VERSION`（X.Y.Z）与 `CURRENT_PROJECT_VERSION`（构建号，整数） |
| 默认分支 / 远程 | `main` / `origin` = `benson-singapore/noomi-agent-macos` |
| tag / Release 名 | `vX.Y.Z` |
| 平台 | macOS 27+，Xcode 27，arm64 |
| 签名 | **ad-hoc**（`CODE_SIGN_IDENTITY=-`），无 Apple 开发者账号，未公证 |
| 更新日志 | `docs/update/vX.Y.Z.md`，同时作为 Release 正文 |

脚本（都在 `.claude/skills/noomi-release/scripts/`）：

- `version.sh show | set X.Y.Z [--keep-build]`：读取/同步版本号，`set` 默认构建号 +1。
- `build-dmg.sh [--out DIR]`：Release 构建 → 校验 ad-hoc 签名与 App 内版本 → 打 DMG，最后一行输出 DMG 路径。本地与 CI 共用。

## 两种发布方式

- **本地构建（默认）**：在这台 Mac 上跑 `build-dmg.sh`，再用 `gh release create` 上传。项目要求 macOS 27 / Xcode 27，GitHub 托管 runner 不一定有，所以这是最可靠的路径。
- **CI 构建**：仓库里存在 `.github/workflows/release.yml` 时，推 tag 触发 Actions 构建并发布。模板在 `assets/release.yml`；只有确认 runner 提供 Xcode 27 才启用，否则其 “Select Xcode 27” 步骤会失败。启用前要先问用户，不要擅自复制。

没有 `.github/workflows/release.yml` → 走本地构建。存在 → 走 CI 构建。

---

## Step 0 — 先确认版本（硬性规则）

改任何文件、commit、tag、push 之前：

1. 运行 `scripts/version.sh show` 与 `git tag --sort=-v:refname | head -n 3`，把当前版本和最新 tag 摆给用户。
2. 让用户选（用 AskUserQuestion）：
   - **新版本 X.Y.Z**：用户指定。可建议 patch +1（当前 `1.0` 且无 tag 时建议首发 `1.0.0`），但只是建议，必须用户确认。绝不静默自增。
   - **重建当前版本**：同一 tag 指向新 commit 并替换 Release 资产。这会移动**已发布**的 tag，属于外部突变，必须再单独获得用户明确确认。
3. `git status --short`：有与发布无关的未提交改动时，要求用户先 commit 或 stash。
4. `git branch --show-current` 必须是 `main`；`git fetch origin` 后本地不应落后于 `origin/main`。
5. `gh auth status` 通过；本地构建还需 `xcodebuild -version` 为 Xcode 27。

## Step 1 — 先写更新日志（Release-note-first）

先读 `.claude/skills/release-notes/SKILL.md`，再取证：

```bash
.claude/skills/release-notes/scripts/git-release-context.sh \
  --target-tag "vX.Y.Z" --from-tag "$(git tag --sort=-v:refname | head -n 1)"
```

没有任何 tag 时去掉 `--from-tag`，按首发处理并在笔记里说明。写入 `docs/update/vX.Y.Z.md`（中文，含“安装与首次打开”固定段落）。

措辞约束：在构建和发布实际成功之前，不得声称“构建已通过”；“构建/发布说明”只写预期产出。
把笔记正文给用户过目，用户认可后再继续。

## Step 2 — 同步版本并本地构建验证

```bash
.claude/skills/noomi-release/scripts/version.sh set X.Y.Z            # 构建号 +1
# 重建当前版本时：  version.sh set X.Y.Z --keep-build
.claude/skills/noomi-release/scripts/build-dmg.sh                    # 输出 build/Noomi-X.Y.Z-arm64.dmg
```

两种发布方式都先在本地构建一次，提前暴露编译 / 签名问题，避免打了 tag 才发现失败。`build/` 已在 `.gitignore`，不会入库。构建失败就停下来报告错误，不要打 tag。

## Step 3 — 提交与推送

单次 commit 包含：版本号变更 + `docs/update/vX.Y.Z.md`（+ 若启用 CI 则含新增的 workflow）。只 `git add` 这几个文件，不要 `git add -A`。

```bash
git commit -m "chore(release): vX.Y.Z"      # 按用户提交约定，附加会话要求的署名行
git push origin main
git tag vX.Y.Z
git push origin vX.Y.Z
```

重建场景：先确认远端 tag 的现状，再在用户已明确同意的前提下 `git push origin :refs/tags/vX.Y.Z`、重新打 tag 并推送。

## Step 4 — 发布

**本地构建方式**（默认）：

```bash
DMG="build/Noomi-X.Y.Z-arm64.dmg"
if gh release view vX.Y.Z >/dev/null 2>&1; then
  gh release edit vX.Y.Z --title "Noomi vX.Y.Z" --notes-file docs/update/vX.Y.Z.md
  gh release upload vX.Y.Z "$DMG" --clobber
else
  gh release create vX.Y.Z "$DMG" --title "Noomi vX.Y.Z" --notes-file docs/update/vX.Y.Z.md
fi
```

不要加 `--draft`，除非用户要求。

**CI 构建方式**：推送 tag 即触发，监控：

```bash
gh run list --limit 3
gh run watch <run-id> --exit-status
```

工作流使用仓库自带的 `github.token`，不要配置 `GH_TOKEN` secret。

## Step 5 — 验证后才宣告成功

逐项核对，全部通过才说“发布完成”：

- [ ] （CI 方式）该 tag 对应的 workflow run 已结束且成功
- [ ] `gh release view vX.Y.Z` 存在，且不是 draft
- [ ] Release 正文与 `docs/update/vX.Y.Z.md` 一致
- [ ] Release 资产含 `Noomi-X.Y.Z-arm64.dmg`，大小与本地文件一致（`gh release view vX.Y.Z --json assets`）
- [ ] DMG 内 App 的 `codesign -dv` 为 `Signature=adhoc`（`build-dmg.sh` 已校验）
- [ ] 本地 `main` 与 `origin/main` 同步，`git ls-remote --tags origin vX.Y.Z` 指向预期 commit

最后把 Release 链接发给用户。

## 失败处理

- 构建失败：看 `build-dmg.sh` 输出；CI 用 `gh run view <run-id> --log-failed`。修复后提交，用**新 patch 版本**重发；或在用户明确确认后重建同一 tag。
- 推送 tag 后发布失败：不要删 tag 了事，先报告现状，让用户决定重试发布还是重建。
- 用户反馈“应用已损坏”：先查该版本 `codesign -dv` 是否 `Signature=adhoc`、是否 `Sealed Resources=none`，并引导按更新日志里的方式首次打开；不要建议关闭 Gatekeeper。

## 设计原则

- **先确认再动手**：版本号永远来自用户；重建（移动已发布 tag）单独确认。
- **证据驱动**：日志只来自取证脚本输出，不编造。
- **Release-note-first**：日志先入库，Release 正文直接用它，多端一致。
- **先本地验证再打 tag**：不让 tag 指向一个构不出来的 commit。
- **不自证**：构建/发布成功必须看到实际结果并核对清单后才宣称。
- **幂等发布**：Release 已存在则 edit + `--clobber`，不存在则 create，重试安全。

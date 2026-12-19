<div align="center">

<img src="docs/images/logo.png" width="104" alt="Noomi 应用图标">

# Noomi

**住在 Mac 桌面的 AI 小伙伴**

点一下头像，聊两句、发张截图，或者听她把回复念给你。<br>
准备开工时，发一句「专注 25 分钟写周报」，她就在灵动岛上替你守着时间。

**[下载 Mac 版](https://github.com/benson-singapore/noomi-agent-macos/releases)** · **[观看 51 秒有声宣传片](./Noomi-宣传片.mp4?raw=true)** · **[快速开始](#快速开始)**

适用于 Apple Silicon Mac · macOS 27 及以上

<a href="./Noomi-宣传片.mp4?raw=true">
  <img src="docs/images/noomi-preview.gif" width="672" alt="Noomi 实机演示：桌面聊天、语音回复、灵动岛番茄钟和快速换装">
</a>

</div>

## 点开头像就能聊

Noomi 平时待在桌面角落。点头像打开输入条，或按 `⌃Space` 在鼠标旁打开聊天卡片。可以直接粘贴或拖入截图，也可以用 macOS 听写来输入。展开会话就能回看刚才聊过的内容。

回复实时出现在气泡里，也可以边生成边朗读。可选 macOS 系统语音、OpenAI 兼容 TTS 或本地语音服务，音色、语速和聊天人设都能自定义。

<p align="center">
  <img src="website/media/card.png" width="520" alt="在桌面呼出的 Noomi 聊天卡片，包含图片附件、听写和发送按钮">
</p>

## 用灵动岛陪你专注

在聊天里输入「专注 25 分钟写周报」或 `/focus 25 写周报`，倒计时就会显示在屏幕顶部的灵动岛和头像外圈。可以在灵动岛暂停或继续，到点会收到语音提醒和系统通知，准备好后再进入休息或下一轮。设置页可以查看最近 7 天的专注记录。

番茄钟指令在 Mac 上执行，无需配置模型。 [查看番茄钟对话截图](website/media/history.png)

## 给 Noomi 换套衣服

她会挥手、比心，也会随着聊天和心情换动作。当前源码内置**西服、奶黄色毛衣、绿色针织衫**三套动态形象，每套有六段动作，打开应用就能试。

在「换装」里可以导入自己的图片、GIF 或视频，给待机、说话和不同场景指定素材，也可以收藏喜欢的形象。想每天换一套，还可以接入每日形象服务。

<p align="center">
  <img src="docs/images/wardrobe.png" width="478" alt="Noomi 每日形象库，可选接入，可切换形象并查看动作视频">
  <br><sub>每日形象库 · 可选接入</sub>
</p>

## 主动消息与网页面板

- **主动打招呼**。一段时间没聊天，Noomi 会在灵动岛递来一句话，点一下就能听她念出来。可以设置免打扰时段，她也会在你专注时安静下来。
- **常用网页随手打开**。把日记、待办或自己的朋友圈加到网页面板，为每个页面设一个快捷键。面板从头像旁弹出，并记住你调整过的大小。

## 快速开始

1. 从 [GitHub Releases](https://github.com/benson-singapore/noomi-agent-macos/releases) 下载 DMG，将 `Noomi.app` 拖到「应用程序」，按发布说明完成首次打开。
2. 从菜单栏或头像右键菜单打开「设置 → AI 模型」，选择接口类型，填入服务地址和 API Key。当前源码首次配置默认使用 **OpenAI 兼容接口**，已有设置会继续使用保存的类型。
3. OpenAI 兼容接口会自动加载可用模型，也支持手动填写模型 ID。选好模型后点「测试对话」，然后点桌面头像开始聊天。

使用 **Hermes API** 时，地址填到 `/v1` 之前，例如 `http://主机:8642/p/noomi`，API Key 使用 Hermes 的 `API_SERVER_KEY`。**媒体文件地址**仅在 Hermes 模式下使用。

## 使用细节

<details>
<summary><strong>快捷键和斜杠命令</strong></summary>

| 操作 | 当前源码默认快捷键 |
| --- | --- |
| 在鼠标旁打开聊天卡片 | `⌃Space` |
| 打开快速换装 | `⌃B` |
| 切换全屏应用中是否显示头像 | `⌃H` |
| 打开设置 | `⌘,` |

快捷键可在设置里自定义。宣传片里的 `⌃N` 是为朋友圈网页面板设置的快捷键。

输入 `/` 打开命令菜单，可以用 `/focus 25 写周报` 开始专注、`/pause` 暂停、`/resume` 继续、`/next` 进入下一阶段、`/end` 结束。还有 `/new` 新会话、`/stop` 停止回复和朗读、`/history` 查看历史。输入 `/专注`、`/暂停` 等中文别名也可以。

如果 `⌃Space` 被 macOS 的输入法切换占用，可在 Noomi 的「外观与行为」里改一个按键。

</details>

<details>
<summary><strong>接入每日形象或 Hermes 媒体</strong></summary>

**每日形象**。在「设置 → 换装」中切换到「每日形象（接口）」，填入 Telegram 网关地址和 API Key。在对应话题发一条带 `#Noomi穿着` 的说明消息，接着发一组照片和视频。文件名可以标注动作，方便 Noomi 把视频分配到对应场景。

**Hermes 媒体**。当回复返回 `MEDIA:/服务器路径` 时，可在 Hermes 所在服务器运行仓库里的只读媒体服务，并把 `--root` 指向允许提供媒体的目录。

```bash
NOOMI_MEDIA_KEY='你的 API_SERVER_KEY' \
  python3 tools/noomi-media-server.py --root /opt/data --port 8650
```

在「设置 → AI 模型 → 媒体文件地址」填入 `http://服务器地址:8650/{path}`，Noomi 就能在聊天里显示对应的图片、视频和音频。

</details>

### 数据与备份

聊天记录保存在 Mac 上，API Key 和网页面板地址保存在 macOS 钥匙串。对话和第三方语音合成会使用你选择的服务。在「设置 → 外观与行为 → 备份与迁移」可以加密导出配置，并选择是否包含聊天记录。

### 从源码运行

需要 macOS 27 及以上和 Xcode 27。

```bash
git clone https://github.com/benson-singapore/noomi-agent-macos.git
cd noomi-agent-macos
open Noomi.xcodeproj
```

选择 `Noomi` scheme，按 `⌘R` 运行。应用启动后可从桌面头像或菜单栏进入。

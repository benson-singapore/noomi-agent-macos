<div align="center">

<a href="https://noomi.benson.in.net/">
  <img src="docs/images/logo.png" width="104" alt="Noomi 官网">
</a>

# Noomi

**住在 Mac 桌面的 AI 小伙伴**

粘贴一张截图，听 Noomi 把答案念给你。<br>
说一句「专注 25 分钟写周报」，她就会在灵动岛上替你计时。

A native macOS AI companion for screenshot chat, spoken replies, voice calls, background music and Pomodoro sessions.

**[官网](https://noomi.benson.in.net/)** · **[下载 Mac 版](https://github.com/benson-singapore/noomi-agent-macos/releases/latest)** · **[互动体验](https://noomi.benson.in.net/#play)** · **[快速开始](#快速开始)**

<sub>Apple Silicon · macOS 27+ · SwiftUI &amp; AppKit</sub>

<a href="https://noomi.benson.in.net/#film">
  <img src="docs/images/noomi-preview.gif" width="672" alt="Noomi 实机演示，展示截图对话、语音回复、灵动岛计时和快速换装">
</a>
<br>
<sub><a href="https://noomi.benson.in.net/#film">观看 75 秒有声演示</a> · <a href="./docs/videos/Noomi-宣传片.mp4?raw=true">下载原片</a></sub>

</div>

## 快速开始

从 [最新发布页](https://github.com/benson-singapore/noomi-agent-macos/releases/latest) 的 **Assets** 下载文件名以 `-arm64.dmg` 结尾的安装包，打开后把 `Noomi.app` 拖进「应用程序」。当前安装包使用 ad-hoc 签名，未经 Apple 公证。首次打开请按发布页的说明操作。

### 先试一分钟，不需要 API Key

点桌面头像，输入 `/focus 1 写周报`。头像外圈会显示进度，屏幕顶部的灵动岛可以暂停或继续。一分钟后，点「休息」或输入 `/next` 开始休息。想换个形象，按 `⌃B` 就能试穿三套内置服装。

### 接入 AI，聊聊一张截图

1. 在菜单栏点 Noomi 图标，或右键桌面头像，打开「设置 → AI 模型」。
2. 选择接口类型，按下表填写你自己的服务信息。
3. 点「测试对话」。如果选择了支持图片输入的模型，收到回复后就可以按 `⌃Space` 呼出聊天卡片，用 `⌘V` 粘贴截图，问她「这条报错是什么意思？」

| 接口 | 地址和密钥 | 模型 |
| --- | --- | --- |
| **OpenAI 兼容接口**（默认） | 填服务商提供的基础地址和 API Key。地址可以带 `/v1`，不用加 `/chat/completions` | 从自动加载的列表选择，或手动填写模型 ID |
| **Claude Code / Codex**（本机代理） | 复用本机已登录的账号订阅，不需要 API Key。按设置页提示把启用命令复制到终端运行一次即可 | 在设置页选择模型。本机代理模式下不会触发主动聊天 |
| **Hermes API** | 启动 Hermes 网关，地址填到 `/v1` 之前，如 `http://127.0.0.1:8642/p/noomi`。密钥用 `API_SERVER_KEY` | 留空使用服务端默认模型。指定模型时也要填写 `Provider` |

> 如果模型列表为空，先确认服务地址和密钥。部分服务支持对话，但不提供 `/v1/models` 列表，直接填写模型 ID 即可。点「测试对话」会向所选服务发送一条真实请求。

## 桌面上的 Noomi

<p align="center">
  <img src="website/media/card.png" width="440" alt="鼠标旁的聊天卡片，带有添加图片、听写和发送按钮">
</p>

- **聊天和朗读**　点头像打开输入条，或按 `⌃Space` 在鼠标旁展开卡片。可以用 macOS 听写，也可以粘贴、拖放或选择图片，每条消息最多附 4 张。回复可以边生成边朗读，在「语音 TTS」里可选系统语音、OpenAI 兼容 TTS（WebSocket 流式播放，首句等待更短）或本地语音服务，并可调整音量增强倍率。
- **实时语音通话**　输入 `/call` 开始通话，Noomi 会持续听你说话、按停顿断句，回复自动朗读。她说话时你直接开口，或按 `⌃⌥S`，都能打断。通话期间不会触发主动聊天，灵动岛会显示通话状态和挂断按钮。
- **灵动岛番茄钟**　直接输入「专注 25 分钟写周报」就能开始。专注时 Noomi 会暂停主动闲聊，到点提醒你休息，等你确认后再进入下一轮。在「设置 → 番茄钟」查看最近 7 天的记录。[查看计时对话](website/media/history.png)
- **AI 帮你操作 Noomi**　对话中 Noomi 可以直接替你开番茄钟、点歌、搜索或打开 YouTube，回复气泡里会留下快捷按钮，点一下就能再来一次。她也知道你正在听的歌或看的视频，所以可以直接说「这首歌是谁唱的」。不需要时，在 AI 设置里关掉「允许 AI 使用 Noomi 的功能」。
- **网页面板与后台播放**　内置音乐、YouTube、Google 搜索和任意网页，也可以放上自己的日记、待办页面，并设置命令、别名、图标和快捷键。面板可以拖动、吸附回头像旁、四边四角缩放和切换横竖屏。播放中的页面收起后继续在后台运行，头像旁会出现徽标。视频可以进入画中画小窗。Noomi 说话时页面音量会自动降低。`/music`、`/youtube`、`/search` 打开的网址可在设置里换成自己的。
- **Chrome 登录状态导入**　在「设置 → 网页面板」从 Chrome 导入 YouTube、Google 及自有页面的登录状态，也可以随时清除。选过的 Cookies 文件会被记住，之后不需要重复授权。
- **动态换装**　西服、奶黄色毛衣、绿色针织衫各有 6 段动作。也可以导入图片、GIF 或视频，用滑块调整画面的缩放和上下位置，再勾选每段视频适用的场景，或点「重新分配」让 AI 按文件名分配。快速换装卡片可以查看并选择动作视频，窗口能拖动和调整大小。
- **主动聊天**　一段时间没聊天，Noomi 会在灵动岛上打个招呼，点一下就能听她念出来。你可以设置免打扰时段。

## 快捷键与命令

| 默认快捷键 | 操作 |
| --- | --- |
| `⌃Space` | 在鼠标旁打开或收起聊天卡片 |
| `⌃⇧Space` | 直接打开完整聊天卡片 |
| `⌃R` | 重播最近一条文字回复 |
| `⌃⌥S` | 通话中打断 Noomi |
| `⌃W` | 收起或展开后台页面 |
| `⌃,` / `⌃.` | 左右切换后台页面 |
| `Esc` | 网页面板获得焦点时，收起面板；正在播放的内容继续在后台播放 |
| `⌃Q` | 网页面板获得焦点时，关闭当前页面并停止播放（`⌘Q` 仍是退出应用） |
| `⌃B` | 快速换装 |
| `⌃V` | 表情预览，`←` / `→` 切换动作，点动作名从动态画面里选，`↑` / `↓` 移动画面，`⌘+` / `⌘-` 缩放画面，`⌘0` 恢复默认；桌面上的她同步 |
| `⌃H` | 切换全屏应用中是否显示 Noomi |
| `⌘,` | 打开设置 |

如果 `⌃Space` 切换了输入法，在「设置 → 外观与行为」里修改呼出快捷键即可。其余快捷键也能在设置中调整。

在桌面输入框键入 `/`，或点输入框工具区的 `/` 按钮，用 ↑ ↓ 选择、Tab 补全、回车执行。支持 `/专注`、`/暂停` 等中文别名。

| 想做的事 | 输入 |
| --- | --- |
| 开始专注或休息 | `/focus 25 写周报`、`/break 5` |
| 控制计时 | `/pause` 暂停、`/resume` 继续、`/next` 进入下一阶段、`/end` 结束 |
| 查看专注进度 | `/progress` |
| 后台听歌、搜索视频 | `/music 牧马城市`、`/youtube The Earth 4K NASA Johnson`，打开画中画后收起正在播放的视频即可小窗观看 |
| Google 搜索、打开网页 | `/search 番茄工作法`、`/open noomi.benson.in.net` |
| 和 Noomi 语音通话 | `/call` 开始或挂断，通话中开口或按 `⌃⌥S` 可打断回复 |
| 管理对话 | `/new` 新会话、`/history` 查记录、`/stop` 停止回复和朗读 |
| 打开换装、设置或命令列表 | `/wardrobe`、`/settings`、`/help` |

## 可选服务

「设置 → 换装 → 其他形象」里是随应用提供的通用形象，不需要配置。

<details>
<summary><strong>从自己的接口加载每日形象</strong></summary>

每日形象默认关闭。在「设置 → 换装」开启每日形象，再填写 Noomi Moments 的访问 Token 并加载。每日形象的封面、动作视频和分组来自[表情接口](docs/daily-looks-api.md)。

<p align="center">
  <img src="docs/images/wardrobe.png" width="440" alt="接入每日形象服务后，按日期浏览服装和动作视频">
</p>

</details>

<details>
<summary><strong>在聊天里查看 Hermes 返回的图片、视频和音频</strong></summary>

如果 Hermes 返回 `MEDIA:/服务器路径`，可在 Hermes 主机上运行仓库中的[只读媒体服务](tools/noomi-media-server.py)。下面的示例假设环境变量 `API_SERVER_KEY` 已设置，长度至少 16 个字符。请把 `--root` 改成允许访问的媒体目录。

```bash
NOOMI_MEDIA_KEY="$API_SERVER_KEY" \
  python3 tools/noomi-media-server.py --host 127.0.0.1 --root /opt/data/media --port 8650
```

服务与 Noomi 在同一台 Mac 上时，在「设置 → AI 模型 → 媒体文件地址」填写 `http://127.0.0.1:8650/{path}`。远程部署时，可用 HTTPS 反向代理转发到上述本地端口，再填写代理地址并保留 `{path}`。

</details>

## 数据与备份

- **本机存储**　聊天记录和图片附件保存在 Mac 上。API Key 和网页面板地址保存在 macOS 钥匙串。
- **服务请求**　番茄钟指令由本机识别。AI 对话会把近期消息、当前附图发给所选模型服务，也可能包含专注记录。开启第三方朗读后，需要朗读的文字会发给语音服务。
- **换机迁移**　在「设置 → 外观与行为 → 备份与迁移」用密码加密导出 `.noomi` 文件。备份含设置、密钥和网页面板，可选带上聊天记录。图片、音频和视频附件不会随聊天记录导出。

## 从源码运行

需要 macOS 27 及以上和 Xcode 27。

```bash
git clone https://github.com/benson-singapore/noomi-agent-macos.git
cd noomi-agent-macos
open Noomi.xcodeproj
```

在 Xcode 中选择 `Noomi` scheme，按 `⌘R` 运行。应用启动后，可从桌面头像或菜单栏进入设置。

遇到问题可以在「设置 → 关于」复制版本信息，连同复现步骤提交到 [GitHub Issues](https://github.com/benson-singapore/noomi-agent-macos/issues)。提交前请遮盖截图中的密钥和私人对话。

---
name: noomi-sounds
description: 查询、寻找和管理 Noomi 内置音效包：列出日常/成人音效，从可商用素材站搜索下载、核对授权、加工转 AAC 入库，新增、导入、更新、改分级、删除、校验。当用户说“有哪些音效”“成人音效有哪些”“日常音效有哪些”“加个音效”“找个音效”“下载音效”“音效哪里来的”“音效授权”“导入音效包”“更新音效”“删除音效”“音效管理”时使用。
---

# noomi-sounds：音效管理

所有操作都走 `S=.claude/skills/noomi-sounds/scripts/sounds.py`（在仓库根目录运行），不要手改 `sounds.json` 或直接增删音频，否则目录和文件会对不上。

## 存储

| 内容 | 位置 |
|---|---|
| 目录（唯一数据源） | `Noomi/Resources/Sounds/sounds.json` |
| 日常 / 成人音频 | `Noomi/Resources/Sounds/daily/`、`adult/`，文件名 `sfx_<id>.m4a`（AAC 96 kbps） |
| 下载的原始文件 / 加工稿 | `docs/audio/originals/`、`docs/audio/prepared/` |
| 原有素材包 | `docs/audio/<包名>/`（整个 `docs/audio/` 被 git 忽略，只在本机） |
| App 读取 | `Noomi/Models/SoundLibrary.swift` |

`Noomi/` 是文件夹同步，增删音效不用改 Xcode 工程。改动在下次构建后进入 App。

关键字段：
- `rating`：`daily` 日常 / `adult` 成人。App 默认只取日常。
- `kind`：`action` 动作声（短促、一次性）/ `ambience` 环境声（可垫底、循环）。
- `vocal`：是否含人声。通话时麦克风开着，含人声的音效可能误触发打断。
- `scene`：适用场景。
- `start`（可选）：从第几秒开始播，用来跳过开头空白。通话时音效只先响约 0.8 秒，主要声音出现较晚就要设，如 `$S set fried_egg --start 1.8`。换音频后需重新设置。

音效按 `category` 分层提供给大模型：聊天时只带分类目录，模型点名某个分类后，才把该分类的 `name` 和 `scene` 给它挑选，所以名称和场景要一看就懂。新增分类时，在 `SoundLibrary.swift` 的 `hints` 里补一句内容说明。场景底噪由 `SoundLibrary.swift` 的 `sceneLayers` 按 `id` 引用，删除音效前先查这里。含人声的点缀在通话中也可选，含人声的场景底噪不用于通话；`adult` 默认关闭，用户在设置里打开“包含成人音效”并确认年满 18 周岁后可选。

## 查询

```bash
$S list                      # 全部，按日常/成人和分类分组
$S list --rating daily       # 只看日常
$S list --rating adult       # 只看成人
$S list --search 水 --kind ambience
$S list --json               # 完整字段，含作者和来源
```

直接把结果按分类整理给用户。用户只问日常时，不要列出成人音效。

## 寻找并下载新音效

用户只说想要什么声音、没给文件时，按这个流程走。来源站的搜索方法、授权判断和禁用来源见 `references/sources.md`，**搜索前先读它**。

1. **查重**：`$S list --search 关键词`，已有合适的就告诉用户，不重复加。
2. **搜索**：先 BigSoundBank（全站 CC0），再 Freesound（筛 CC0），最后 Wikimedia Commons。用英文关键词，没结果就换同义词。
3. **核对授权**：打开该条素材**自己的来源页**，确认授权、作者和内容描述。只收 CC0 / 公共领域和 CC BY。看不到明确授权就放弃，不凭搜索结果或转载站判断。
4. **让用户选**：列出 1–3 个候选，写明内容、时长、授权、作者、来源页，以及建议的 `id`、名称、分级、分类。你听不到声音，要说明这些是根据页面描述判断的，请用户点来源页试听。用户已指定素材或让你直接加时跳过这步。
5. **下载加工**：

   ```bash
   $S prepare https://bigsoundbank.com/UPLOAD/mp3/0718.mp3 --id toothbrush --from 2 --length 12
   ```

   会校验下载到的确实是音频，再裁剪、转 44.1kHz 立体声、统一到约 -20 LUFS（峰值不超过 -1.5 dB；尖峰多、整体过轻的会自动限幅）、加淡入淡出。需要 ffmpeg（`brew install ffmpeg`）。动作声一般留 2–12 秒，环境声 15–25 秒。提示“开头偏空”时，调大 `--from` 重做。
6. **入库**：对加工稿执行下面的 `add`，这一步转成 AAC 并写入目录。`--source` 一律填来源页，不填下载直链；`--author` 写成 `作者 (网站)`。
7. **收尾**：`$S check`，告诉用户 id、授权和加工稿路径，可用 `afplay` 试听。

批量找多条时，搜索和下载可以并行，但 `add`、`set`、`remove` 必须逐条执行，它们都会改写同一个 `sounds.json`。

## 新增一条

用户自己给的文件也建议先 `prepare`，否则音量会和其他音效不一致。

```bash
$S add docs/audio/prepared/toothbrush.wav --id toothbrush --name 刷牙 --rating daily --category 起床洗漱 \
  --scene 早上刷牙 --kind action --vocal no \
  --license CC0 --author "Joseph Sardin (BigSoundBank)" \
  --source https://bigsoundbank.com/toothbrush-s0718.html
```

- 支持 wav、mp3、m4a、aac、aiff、caf、flac，自动转 AAC。
- `id` 全库唯一，只用小写字母、数字、下划线。分类优先沿用已有的。
- 分级、授权、作者不清楚就问用户，不要猜。含 NC（禁止商用）、ND（禁止改动）或 SA（相同方式共享）的素材会被拒绝。用户自录的，授权填 `自有`，作者填用户给的名字。
- CC BY 必须填 `--source`，“关于”页会自动显示署名。

## 导入或更新整包

包的结构：`LICENSE_MANIFEST.csv` + `sounds/`。CSV 必需列为 `file,name_zh,category,license,author,source_page`，可选 `usage`（或 `moments_scene`）、`kind`、`vocal`。`id` 取自文件名末尾的英文部分。

```bash
$S import docs/audio/新包 --rating daily             # 只加新的，已有 id 跳过
$S import docs/audio/新包 --rating daily --replace   # 同时更新已有 id
```

- 一次导入只有一个分级，混合包要先拆开。
- 导入只转码，不统一响度。包内音频没有处理过时，先逐条 `prepare`。
- 内容完全相同的音频会自动跳过。
- 提示“音频不同”时，先告诉用户哪些 id 冲突，确认是更新再加 `--replace`；若其实是两个声音，用 `add` 换个 id。
- `--replace` 会用 CSV 覆盖名称、场景、作者等信息，手动改过的要重新 `set`。
- 新包没有 `kind`、`vocal` 列时，默认是动作声、无人声，导入后用 `set` 补标。

## 修改

```bash
$S set kiss_single kiss_double --rating adult   # 改分级，文件一起移动
$S set bus_stop --vocal yes --scene 等公交
```

换音频用 `add ... --replace`，需重新填写全部信息。`id` 不能改，只能删除后重新添加。

## 删除

先用 `list --search` 找到准确的 `id`，向用户确认后再执行。原始素材不受影响，下次导入同一个包会重新加回来。

```bash
$S remove toaster page_turning
```

## 收尾

每次改动后运行 `$S check`，再告诉用户改了哪些 id、现在各有多少条。只在用户要求时提交 git。

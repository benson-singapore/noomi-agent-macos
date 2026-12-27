# 音效来源与授权

来源做法核实于 2026-12-27。网站可能改版，命令失效时以来源页的实际内容为准。

## 授权判断

| 授权 | 能否使用 | 要求 |
|---|---|---|
| CC0、Public domain | 可以 | 无需署名，仍要记录作者和来源页 |
| CC BY 3.0 / 4.0 | 可以 | 必须署名；填好 `--author`、`--source`，“关于”页自动显示 |
| CC BY-SA | 不用 | 裁剪、混音后的版本要以相同授权发布 |
| 含 NC、ND，Sampling+ | 不用 | 限制商用或改动 |
| “免版税”“免费使用”但没写明能否再分发 | 不用 | 音频会随开源仓库和安装包分发，等于再分发 |

- 授权以**该条素材自己的来源页**为准，记录准确名称和版本号，如 `CC BY 4.0`。
- “关于”页的授权链接固定指向 CC BY 4.0。加入 3.0 的素材时，要提醒用户那里也需要调整。
- **还要看作者的附加条款**，尤其是人声：来源页、所属素材包页面、作者写的 Terms of Use 链接都要打开看。Noomi 是 AI 应用，凡写明不得用于 AI、AI 绘画项目的一律不用；只限制“AI 训练”的可以用。
- 自己用 CC0 素材编排的，授权写 `CC0 (derived)`，作者里写明原料来源。

## 可用来源（按优先级）

以下关键词以 `toothbrush` 为例。请求里不要带用户的姓名、邮箱或项目名。

### 1. BigSoundBank：日常音效首选，全站 CC0

免账号，可直接下载。每条都有 4 位编号，来源页形如 `/toothbrush-s0718.html`。

```bash
# 搜索，列出来源页
curl -sL -A "Mozilla/5.0" "https://bigsoundbank.com/search?q=toothbrush" | grep -oE '/[a-z0-9-]+-s[0-9]{4}\.html' | sort -u
# 查看描述、时长、作者、授权
curl -sL -A "Mozilla/5.0" "https://bigsoundbank.com/toothbrush-s0718.html" | sed 's/<[^>]*>/ /g' | grep -E "Length|Author|CC0" | head -5
```

- 下载直链：`https://bigsoundbank.com/UPLOAD/mp3/<编号>.mp3`；要无损用 `/UPLOAD/bwf-en/<编号>.wav`。
- 地址写错时不报 404，而是返回网页，所以必须用 `prepare` 下载，它会校验内容。
- 市集、街道、餐厅类多在法国录制，背景人声是法语，入库时标 `--vocal yes`。

### 2. Freesound：种类最多，逐条核对授权

同站内各条授权不同，搜索时就筛掉不能用的：

```bash
# 只看 CC0；要找 CC BY 时把引号内换成 Attribution
curl -sL -A "Mozilla/5.0" "https://freesound.org/search/?q=toothbrush&f=license%3A%22Creative+Commons+0%22" \
  | grep -oE '/people/[^/"]+/sounds/[0-9]+/|data-(title|duration)="[^"]*"' | uniq | head -40
# 在来源页核对授权，并取得高音质预览直链
curl -sL -A "Mozilla/5.0" "https://freesound.org/people/<作者>/sounds/<编号>/" \
  | grep -oE 'https?://cdn[^"]*-hq\.mp3|creativecommons.org/(licenses|publicdomain)/[^"]*' | sort -u
```

- 请求太密会返回 429（页面标题 “Not so fast, cowboy”）。逐个请求，每次间隔 3 秒以上，不要并行。
- 搜索结果默认按素材包折叠，加 `&g=0` 展开。列某位作者的全部素材用 `f=username:"作者名"`。
- 免登录可下载 `-hq.mp3` 预览，垫在人声下够用。原文件需要登录，由用户自己下载后把文件给你，不要索取账号密码。
- 也要读来源页的描述，作者可能写了额外条件，或说明素材取自别处。取自别处的不用。

### 3. Wikimedia Commons：补充

```bash
curl -s -A "Mozilla/5.0" "https://commons.wikimedia.org/w/api.php?action=query&format=json&generator=search&gsrnamespace=6&gsrlimit=10&gsrsearch=toothbrush+filetype:audio&prop=imageinfo&iiprop=url%7Cextmetadata&iiextmetadatafilter=LicenseShortName%7CArtist" \
  | python3 -c "
import json,re,sys
for p in json.load(sys.stdin).get('query',{}).get('pages',{}).values():
    i=p['imageinfo'][0]; m=i['extmetadata']
    print(p['title'], re.sub('<[^>]*>','',m.get('Artist',{}).get('value','?')), m.get('LicenseShortName',{}).get('value','?'), i['descriptionurl'], i['url'], sep=' | ')"
```

- 授权混杂，CC BY-SA 很多，要逐条看。结果里也会混入单词发音，注意标题。
- `.ogg` 可以交给 `prepare` 处理，不能直接 `add`。

### 4. 自录

中文菜场、超市、公交报站等地域感强的声音，素材站很难找到合适的，建议用户用手机录。避免录进可辨认的旁人对话和正在播放的音乐。

## 成人素材

- 只用作者**本人录制或拟音**、来源页写明授权，且明确是成年人表演的素材。
- 不用来源不明或真人实录的内容，因为无法确认当事人是否同意。对年龄或同意有任何疑问就放弃。
- 搜 moan、sex 之类的词，结果大多是来源不明的真人实录，标 CC0 也不用。优先找职业配音演员和拟音。
- 已核实可用的作者（Freesound）：magicalmysticva（配音，CC BY 4.0，只禁 AI 训练）、guinefurrie（CC BY 4.0）、OpenNSFW（官方账号，部分条目是 NC，要逐条看）。
- **不要再用 Jackie Calistahhh 的人声**：素材页标 CC BY 4.0，但她的使用条款禁止用于涉及 AI 绘画的项目和 AI 训练，素材包页面写明不得用于 AI。她的非人声素材（玩具震动，CC0）不受影响。
- 入库一律标 `--rating adult`，含人声标 `--vocal yes`。
- 带英文台词的素材会和中文对话冲突，优先选无台词的。

## 不使用的来源

| 来源 | 原因 |
|---|---|
| Mixkit、Pixabay | 禁止把原始音频单独再分发或打包 |
| Sonniss GameAudioGDC | 禁止转赠或打包声音本身，并禁止用于 AI 训练 |
| BBC Sound Effects | 免费授权仅限个人、教育、研究 |
| sfxfree 等镜像、转载站 | 授权转述不可靠，只能当线索，要追到原始来源页 |

## 不要找的声音

呼吸、轻笑、叹息这类日常人声会像“另一个人”，应由 TTS 用 Noomi 自己的声音生成，不要当作日常音效加入。

## 现有素材来源

- **BigSoundBank**：日常音效的主体，以及少量成人音效，CC0。
- **Freesound**：成人音效的主体，CC0 与 CC BY 4.0 都有。需署名的作者以 `$S list --json` 为准。其中 Jackie Calistahhh 的 12 条人声与她的 AI 条款冲突，用户已于 2026-12-27 知情并决定保留，不要擅自删除；尚未取得作者许可，公开发布前要再提醒一次。
- **Wikimedia Commons**：键盘声 `keyboard_typing`（CC0）和心跳 `heartbeat`（Bob Smaude，CC BY 4.0）。
- **自制**：`rhythm_slow`、`rhythm_medium`、`rhythm_fast`，由 CC0 素材编排。

逐条的作者、授权和来源页用 `$S list --json` 查看，以 `sounds.json` 为准。

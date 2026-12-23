# 每日形象接口对接文档

Noomi 的“每日形象”默认关闭。开启后，Noomi 从**你自己实现的接口**读取形象：一条带标签的说明消息，加上同一组里的几段视频，就是一套形象。

接口的数据模型是“一个消息流”，可以直接包装 Telegram 话题，也可以用数据库或静态数据自己拼出来。

## 1. 在 Noomi 里开启

1. 打开「设置 → 换装」，勾选「开启每日形象（接口）」。
2. 选择「每日形象（接口）」，填写：
   - **接口地址**：消息列表接口的完整 URL，支持 `http` 和 `https`，公网部署请用 `https`。
   - **API Key**：自己定义的密钥，不能为空。保存在 macOS 钥匙串。
3. 点「加载每日形象」。

## 2. 只需要一个接口

```
GET {接口地址}
X-API-Key: <你的 API Key>
```

接口地址里自带的查询参数会保留，Noomi 在后面追加下列参数：

| 参数 | 类型 | 说明 |
| --- | --- | --- |
| `limit` | int | 最多返回几条消息 |
| `offset_id` | int，可选 | 只返回 `id` **小于**它的消息；不传表示从最新开始 |
| `q` | string，可选 | 只返回 `text` 包含该关键字的消息 |

消息一律**按 `id` 从大到小**返回。

Noomi 实际会发三种请求：

| 目的 | 请求 |
| --- | --- |
| 搜索带标签的说明 | `?q=%23Noomi穿着&limit=12`，翻页时加 `offset_id` |
| 读最新消息（搜索有延迟时兜底，仅第一页） | `?limit=60` |
| 读某套形象的整组内容 | `?limit=20&offset_id=<说明消息 id + 11>` |

`#` 和中文会做 URL 编码。

## 3. 返回格式

HTTP 200，JSON。可以带外层包装，也可以直接返回内层对象。

```json
{
  "code": 0,
  "message": "ok",
  "data": {
    "messages": [
      {
        "id": 103,
        "date": 1798000000,
        "grouped_id": "a1",
        "media": {
          "type": "video",
          "file_name": "noomi-wave.mp4",
          "url": "/media/103.mp4"
        }
      },
      {
        "id": 102,
        "date": 1798000000,
        "grouped_id": "a1",
        "media": {
          "type": "video",
          "file_name": "noomi-thinking.mp4",
          "url": "/media/102.mp4"
        }
      },
      {
        "id": 101,
        "date": 1798000000,
        "text": "#Noomi穿着 #12月23日\n今天穿的是红色毛衣",
        "grouped_id": "a1",
        "media": {
          "type": "photo",
          "url": "/media/101.jpg",
          "thumb_url": "/media/101_thumb.jpg"
        }
      }
    ],
    "next_offset_id": 0
  }
}
```

### 字段

| 字段 | 类型 | 必填 | 说明 |
| --- | --- | --- | --- |
| `messages` | array | 是 | 没有内容时返回 `[]` |
| `next_offset_id` | int | 否 | 下一页（更早内容）的 `offset_id`；没有下一页时返回 `0` 或省略。有下一页时必须比本次请求的 `offset_id` 小 |
| `messages[].id` | int | 是 | 唯一，且越新越大 |
| `messages[].date` | number | 是 | Unix 时间戳（秒），不能是字符串 |
| `messages[].text` | string | 否 | 说明文字 |
| `messages[].grouped_id` | string | 否 | 分组标识，同一套形象相同 |
| `messages[].media` | object | 否 | 纯文字消息可省略 |
| `media.type` | string | 有 `media` 时必填 | 视频填 `video`，照片填 `photo` |
| `media.url` | string | 有 `media` 时必填 | 文件地址，绝对地址或相对接口地址 |
| `media.file_name` | string | 否 | 视频文件名，用来判断适用场景 |
| `media.thumb_url` | string | 否 | 缩略图地址 |

类型不对或缺少必填字段时，整次请求都会解析失败。

## 4. 一套形象的组织规则

- **说明消息**：`text` 里包含 `#Noomi穿着`，`media` 是一张照片（用作封面）。
- **视频**：`id` 大于说明消息，且不超过说明消息 `id + 10`，`media.type` 为 `video`。
- 说明消息带 `grouped_id` 时，视频的 `grouped_id` 必须相同。
- 遇到下一条说明消息即结束。
- 至少要有一段视频，否则这套形象会被跳过。

建议每套形象的消息使用连续的 `id`：说明消息在前，视频紧随其后。

### 说明文字

- `#12月23日` 这样的标签会用作日期标题，没有则按 `date` 显示。
- 第一行里的服装描述（如“红色毛衣”）会用作临时名称，之后由你配置的 AI 模型起一个短名称。

### 视频

- 格式用 `mp4`（建议 H.264）。
- 文件名决定初次分配的场景。选择“按场景（AI 匹配）”时，AI 会按文件名重新分配，所以文件名最好能看出动作。

| 场景 | 文件名关键词（任一） |
| --- | --- |
| 开心 | `happy` `cheer` `jump` `laugh` `celebrat` `clap` |
| 思考中 | `think` `ponder` `chin` `wonder` |
| 工作 | `working` `typing` `laptop` `coding` `busy` |
| 伸懒腰 | `wake` `stretch` `yawn` `sleep` |
| 撒娇 | `kiss` `heart` `wink` `pout` `blush` `shy` |
| 展示 | `spin` `twirl` `pose` `wave` `dance` `walk` |
| 听你说 | `listen` `nod` |
| 说话 | `talk` `speak` `chat` |
| 被戳 | `poke` `startle` `surprise` |
| 出错 | `confus` `dizzy` `oops` `sorry` |
| 瞌睡 | `doze` `nap` `drows` |
| 无聊 | `bored` `sigh` |
| 发呆 | `daydream` `stare` |
| 休息 | `coffee` `relax` `rest` `tea` |

匹配不到任何关键词的视频按“待机”处理。

## 5. 文件下载与鉴权

- 与接口地址**协议、主机、端口都相同**的文件地址，请求时带 `X-API-Key`。
- 其他域名的文件地址不会带密钥，需要能直接访问（例如带签名的 URL）。
- 成功返回 2xx；照片必须返回 200。
- 单次请求超时 60 秒。
- 密钥错误时返回 `401`，Noomi 会提示检查 API Key。

## 6. 刷新与缓存

- 没有定时拉取，在换装页或快速换装卡片里点刷新时更新。
- 出现新形象时自动换上最新一套。
- 接口里不再返回的形象，刷新后会从 Noomi 中移除。
- 照片缓存在本机；视频保留最近穿过的 7 套。
- 文件内容有变化时请换一个新的消息 `id` 或文件地址，否则可能继续使用本地缓存。

## 7. 自测

```bash
curl -H "X-API-Key: $KEY" "$URL?q=%23Noomi%E7%A9%BF%E7%9D%80&limit=12"
curl -H "X-API-Key: $KEY" "$URL?limit=20&offset_id=112"
```

第一条应返回说明消息；第二条应返回 `id` 小于 112 的消息（含说明消息 101 和它的视频），并且从大到小排列。

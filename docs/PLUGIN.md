# ArkXtok 数据源插件规范

ArkXtok **不内置任何数据源**。一个插件就是一份声明式 JSON：去哪里取列表、榜单和排序怎么传、返回内容怎么映射成视频。插件不包含代码，引擎也不会执行任何代码。

当前支持 `schemaVersion` 1 和 2。新插件请用 2；v1 插件不用改，照常可用。

示例都在 [`plugins/`](../plugins)，它们不会编译进应用，需要用户自己导入：

| 文件 | 演示内容 |
|---|---|
| [`pektino.json`](../plugins/pektino.json) | JSON 接口 + 页面内嵌 JSON，备用请求，按分类改用接口，随机榜，懒查询原帖 |
| [`twiidol.json`](../plugins/twiidol.json) | 游标分页、随机种子 |
| [`twiclip.json`](../plugins/twiclip.json) | 按偏移分页、由条目 ID 拼出视频地址、多条 ID 规则、跳转式原帖查询 |
| [`sfmcompile.json`](../plugins/sfmcompile.json) | 用正则从 HTML 提取条目 |

## 导入

- **本地文件**、**链接**或**粘贴文本**。外网链接必须是 https，且不能跳转到局域网。
- 导入前会校验并预览名称、作者、榜单和**会访问的全部域名**，确认后才安装。内容有误时会指出具体字段。
- 可以同时启用多个插件，在发现页切换。停用后不再出现在数据源列表，但会保留。
- 同 `id` 再次导入视为更新。通过链接导入的插件可以检查更新。
- 单个插件最大 256 KB，最多安装 30 个。

## v2 结构

```jsonc
{
  "schemaVersion": 2,
  "id": "example",                       // 必填，小写字母、数字、- 和 _，最长 32 位
  "name": "示例",                         // 必填
  "version": "1.0.0",                    // 必填
  "author": "", "description": "", "homepage": "", "termsUrl": "",   // 可选
  "hosts": ["api.example.com"],          // 必填，允许请求的域名
  "mediaHosts": ["cdn.example.com"],     // 必填，允许播放和下载的域名
  "imageHosts": ["img.example.com"],     // 可选，封面额外允许的域名
  "minIntervalMs": 1000,                 // 两次请求的最小间隔，默认 1000
  "cacheMinutes": 15,                    // 列表缓存时间，默认 15；下拉刷新时不用缓存
  "recommend": ["daily", "random"],      // 首页「推荐」混合的榜单，最多 6 个
  "requests": { },
  "channels": [ ],
  "sorts": [ ], "categories": [ ],
  "mapping": { },
  "links": { }                           // 可选，懒查询原帖
}
```

域名按完整名称匹配，不支持通配符，也不能是 IP、本机或局域网地址。请求、视频和封面的每一跳重定向都要落在声明的域名里，否则立即停止。

### requests

最多 8 个，名称自定，由榜单引用。

```jsonc
"list": {
  "url": "https://api.example.com/v1/{board}",   // 必须是 https；变量只能用在路径里
  "firstUrl": "",                                 // 可选，第一页使用的地址
  "query": {
    "page": "{page}",
    "sort": { "value": "{sort}", "omit": [""] }   // 展开后等于 omit 中任一值时不发送
  },
  "headers": { "Referer": "https://example.com/" },
  "defaultSort": "hot",                           // 没有选择排序时 {sort} 的值
  "response": { },
  "pagination": { }
}
```

变量：`{page}` `{perPage}` `{offset}` `{cursor}` `{seed}` `{sort}` `{category}`，以及榜单 `vars` 里自定义的名称。变量会自动编码。`{seed}` 在同一轮浏览中保持不变，翻页时每页派生一个新值。

请求头不能包含 `Authorization`、`Cookie`、`Host`、`Range` 等。

### response

| `type` | 用途 | 字段 |
|---|---|---|
| `json` | JSON 接口 | `itemsPath`：列表路径，空字符串表示根就是数组 |
| `embedded-json` | 页面里内嵌的 JSON 数组 | `arrayKeys`：数组键名；`marker`：流式片段的开头文字；`requireKeys`：首个条目必须满足，每组至少有一个键存在 |
| `html` | 从 HTML 提取 | `itemStart` / `itemEnd`：切块正则；`fields`：每块内的提取规则；`flags` |

`fields` 的每一项是 `{ "names": ["a", "b"], "pattern": "…", "flags": "i" }`，`names` 依次对应各个分组；没有分组时 `names[0]` 是整段。

`emptyStatus`（可选）：翻页时遇到这些状态码视为没有更多，例如 `[404]`。

路径用点分隔，例如 `data.list`，不支持数组下标。

### pagination

| `type` | 说明 |
|---|---|
| `page`（默认） | `start` 首页页码；用 `totalPagesPath`（可配 `currentPagePath`）或 `lastPagePattern` 判断是否还有下一页，都没有时看条目数是否达到 `minItems` |
| `offset` | `{offset}` 为已取得的条目数；可用 `totalPath` 给出总数 |
| `cursor` | `nextCursorPath` 必填，为空表示没有更多 |
| `random` | 每次返回随机一批，只要有新内容就能继续 |
| `none` | 只有一页 |

### channels / sorts / categories

```jsonc
"channels": [
  {
    "id": "daily", "label": "日榜", "request": "list", "vars": { "board": "1d" },
    "sortable": true, "perPage": 30, "defaultSort": "hot",
    "withCategory": { "request": "other", "vars": { } },  // 选了分类时改用
    "fallback": { "request": "backup", "vars": { } }      // 第一页失败且没选分类时改用
  }
],
"sorts": [{ "id": "pv", "label": "播放最多", "value": "views" }]   // value 省略时等于 id
```

`id` 建议沿用 `daily` `weekly` `monthly` `all` `trending` `newest` `random`；首页会把 `daily` 单独显示为一个频道。

### mapping

每个字段可以写一条规则，或最多 10 条规则的数组，按顺序取第一个有效值。只有 `videoUrl` 必填。

字段：`videoUrl` `id` `urlCd` `clipId` `sourceUrl` `author` `authorUrl` `title` `thumbnail` `duration` `playCount` `favoriteCount` `commentCount` `likesEstimated` `publishedAt`。

规则可以是一个路径字符串，也可以是对象：

```jsonc
{
  "from": "caption",            // 路径，或 @videoUrl / @id / @author / @index；与 template 二选一
  "template": "sfmcompile_{slug}", // 任一变量为空时本条规则不生效
  "requires": "@author",        // 该值非空时才生效
  "match": "^x-(\\d+)$",        // 不匹配时本条规则不生效
  "flags": "i",
  "output": "{1}",              // 默认取第 1 个分组，没有分组则取整段；{0} 是整段
  "remove": "^@\\w+\\s*",       // 删除第一处匹配
  "decode": "html",             // html 或 json
  "upgrade": true,              // http:// 换成 https://
  "safe": true                  // 逐个把 [A-Za-z0-9_-] 以外的字符换成 _，截到 100 位
}
```

其他设置：

- `durationUnit`：`auto`（默认，大于 10000 视为毫秒）、`s` 或 `ms`。
- `platform: "x"`：作者与原帖按 X 的规则校验并互相推导。
- `idFromUrl`：没有取到 `id` 时从视频地址生成。没有写 `id` 规则时默认开启。

`id` 决定喜欢、历史、下载和「NAS 已有」能否对上。如果同一站点在 NAS 服务端或 Xtok 里也有，必须生成完全相同的 ID。

### links

列表里没有原帖时，用户点「查询原帖」才会请求。

```jsonc
"links": {
  "type": "redirect",                          // redirect 只读取 Location，不访问目标；html 从页面提取
  "key": "clipId",                             // urlCd 或 clipId
  "url": "https://example.com/post/{clipId}",
  "headers": { },
  "sourceUrl": [{ "from": "@page", "match": "…" }],   // 仅 html
  "author": { "from": "@page", "match": "…" }
}
```

### 正则

插件里的正则由应用自带的引擎执行，耗时只与文本长度成正比，写坏的表达式（如 `(a+)+$`）不会卡住应用。

- 支持：字面量、`.`、字符类、`\d` `\w` `\s` `\b` 及其取反、`^` `$`、分组、`(?:)`、`|`、`*` `+` `?` `{m,n}` 与惰性版本，标志 `i`、`s`。
- 不支持：前后查找、反向引用、命名分组。写了会在导入时提示。
- 单条最长 600 个字符。
- 解析一页时全部正则共用一份步数上限，超出时这一页报错「页面内容异常」，不会一直占用界面。

### 响应大小

- `html` 类型与原帖查询最多读取 2 MB，`json` 与 `embedded-json` 最多 8 MB，超出时报错。
- `embedded-json` 的单个数组最多扫描 400 000 个字符，每轮查找的总扫描量最多为「2 × 页面长度 + 500 000」。用完就停止，返回已经找到的结果。与 NAS 服务端一致。

## v1

v1 只支持单个 JSON 接口，结构如下，规则只能写路径：

```jsonc
{
  "schemaVersion": 1, "id": "example", "name": "示例", "version": "1.0.0", "type": "http-json",
  "request": { "method": "GET", "url": "https://example.com/api/list", "query": { "page": "{page}", "range": "{channel}" } },
  "channels": [{ "id": "daily", "label": "日榜", "value": "timely" }],
  "pagination": { "pageStart": 1, "perPage": 30, "itemsPath": "items", "currentPagePath": "", "totalPagesPath": "" },
  "mapping": { "videoUrl": ["mp4", "url"], "id": "id", "title": "title" }
}
```

v1 没有声明视频域名，所以视频可以来自任意公网域名，安装时会提醒；使用明文 HTTP 的接口也会提醒。

## 引擎如何处理返回内容

- 响应一律视为不可信：限制大小，结构不符合声明时整页报错，单条不合法只丢弃该条。
- 同一站点的请求串行执行并保持最小间隔，失败后逐步延长等待；返回 403 或 429 时暂停 15 分钟。更换代理后重新计算。
- 插件之间互相隔离，也读不到应用的其他数据。

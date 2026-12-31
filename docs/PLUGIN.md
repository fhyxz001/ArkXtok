# ArkXtok 数据源插件规范（schema v1）

ArkXtok 本体只是一个通用短视频播放器，**不内置任何数据源**。所有内容来源都以插件形式注入：一个插件就是一份声明式 JSON 配置，描述「去哪个接口拿列表、频道和排序怎么传、返回字段怎么映射」。App 内置的插件引擎负责执行配置，插件本身不包含、也不能执行任何代码。

完整示例见 [`plugins/pektino.json`](../plugins/pektino.json)。

## 导入方式

- **本地文件**：在 App「插件」页选择 `.json` 文件导入
- **URL**：粘贴插件 JSON 的直链，App 下载后导入（记住来源 URL，后续可手动更新）
- **粘贴文本**：直接粘贴 JSON 全文导入

导入时 App 必须先校验并展示预览（插件名、作者、请求域名、频道列表），用户确认后才启用。可以同时装多个插件，同一时间只有一个处于启用状态，切换插件即切换整个内容源。

## 字段说明

```jsonc
{
  "schemaVersion": 1,          // 必填，当前只支持 1
  "id": "pektino",             // 必填，唯一标识，小写字母/数字/连字符
  "name": "Pektino",           // 必填，显示名
  "version": "1.0.0",          // 必填，插件自身版本
  "author": "fhyxz001",        // 可选
  "description": "…",          // 可选
  "homepage": "https://…",     // 可选
  "type": "http-json",         // 必填，v1 只有这一种
  "request": { … },            // 必填，见下
  "channels": [ … ],           // 可选，频道列表（榜单/分类页签）
  "sorts": [ … ],              // 可选，排序选项
  "categories": [ … ],         // 可选，分类筛选
  "pagination": { … },         // 可选，分页与列表定位
  "mapping": { … }             // 必填，字段映射
}
```

### request

```jsonc
"request": {
  "method": "GET",                       // v1 只支持 GET
  "url": "https://example.com/api/list", // 必填，必须是 https（http 需用户二次确认）
  "query": {                             // 查询参数，值里可用占位符
    "page": "{page}",
    "per_page": "{perPage}",
    "range": "{channel}",
    "sort": "{sort}",
    "category": "{category}"
  },
  "headers": { "Accept": "application/json" }  // 可选，禁止 Authorization / Cookie
}
```

占位符：`{page}` 当前页、`{perPage}` 每页条数、`{channel}` / `{sort}` / `{category}` 当前选中项的 `value`。替换后做 URL 编码。没有对应选项列表时，占位符替换为空字符串，参数照常发送。

### channels / sorts / categories

三者结构相同，都是选项数组，App 按数组渲染 UI，默认选中第一项；数组缺失或为空则不显示对应 UI。

```jsonc
"channels": [
  { "id": "daily", "label": "日榜", "value": "timely" }
]
```

### pagination

```jsonc
"pagination": {
  "pageStart": 1,                  // 第一页的页码，默认 1
  "perPage": 30,                   // 每页条数，默认 30
  "itemsPath": "items",            // 列表数组在响应 JSON 里的路径，默认 "items"
  "currentPagePath": "currentPage",// 可选
  "totalPagesPath": "lastPage"     // 可选，与 currentPagePath 同时存在时判断有无下一页
}
```

路径是点分隔的字段名（如 `data.list`），不支持数组下标和表达式。没有总页数信息时，以「本页条数 >= perPage」推断还有下一页。

### mapping

把接口返回的单条对象映射成 App 内部的 `MediaItem`。值可以是单个路径，也可以是路径数组（按序取第一个有值的，实现字段兜底）：

```jsonc
"mapping": {
  "id": ["id", "url_cd"],            // 缺失时用 videoUrl 的哈希代替
  "videoUrl": ["mp4", "url"],        // 必填，取不到的条目直接丢弃
  "thumbnail": "thumbnail",
  "title": ["title", "anime_title"],
  "duration": ["time", "duration"],  // 秒
  "durationUnit": "auto",            // auto=大于 10000 按毫秒换算；也可写 "s" / "ms"
  "playCount": "pv",
  "favoriteCount": "favorite",
  "commentCount": ["commentCount", "_count.comments"],
  "author": "tweet_account",
  "sourceUrl": "tweet_url",          // 原帖/来源链接
  "publishedAt": "posted_at"
}
```

除 `videoUrl` 外全部可选，缺失的字段 UI 上不显示对应元素即可。数值字段允许接口返回字符串，引擎负责转数字。

## 引擎规则（App 实现方）

1. **纯声明式**：不执行插件里的任何代码，不支持脚本、表达式、正则提取。需要这类能力的站点 v1 接不了，等以后 schema 升级。
2. **校验**：导入时校验 `schemaVersion`、`id`、`name`、`type`、`request.url`、`mapping.videoUrl`，不合法直接拒绝并说明原因；未知字段忽略，保证向前兼容。
3. **安全**：`headers` 里出现 `Authorization` / `Cookie` 直接拒绝导入；非 https 的 `request.url` 弹警告，用户确认才启用；预览页必须明示请求域名。
4. **存储**：插件原文存 App 沙箱，记录来源（文件 / URL / 粘贴）和启用状态；同 `id` 导入视为更新，覆盖前提示版本变化。
5. **隔离**：插件只能影响列表请求和字段映射，拿不到 App 的其他数据；切换或删除插件不影响其他插件。
6. **容错**：单条映射失败只丢该条，不拖垮整页；接口返回非 JSON / 非 200 时走统一的失败重试 UI。

## 写一个新插件的步骤

1. 找目标站点的列表 JSON 接口，确认一条里至少有视频直链
2. 照 `plugins/pektino.json` 的结构改 `request`、`channels`、`pagination`、`mapping`
3. 在 App 里用「粘贴文本」导入自测，频道、分页、播放都通了再分发

# ArkXtok 架构与接口约定

三个线程共用本文件。**公开签名以 `service/*.ets`、`model/*.ets` 的源码为准**，这里只写约定、分工和用法。核心层改动公开签名时会通知另外两个线程。

> 当前版本已用 HarmonyOS 26.0.1 SDK 编译通过（debug 与 release），没有在真机或模拟器上运行过。

## 1. 分层

```
pages/ components/      界面，只读服务的状态、调用服务的方法
service/                全局单例，持有可观察状态，包装系统 Kit
data/                   存储与网络：数据库、偏好、密钥、HTTP、原子文件
plugin/                 数据源插件：校验、请求拼装、响应解析（纯逻辑）
model/                  数据模型与筛选排序（纯逻辑）
common/                 上下文、窗口状态、导航、提示、错误、格式化
```

- 依赖只能从上往下。界面不直接使用 `data/` 和 `plugin/`，也不直接发请求。
- `model/`、`plugin/` 不依赖系统 Kit 和装饰器，用 Node 就能跑测试。

| 目录 | 负责线程 |
|---|---|
| `model` `plugin` `data` `service` `common` `entryability`、`module.json5`、`AppScope`、`plugins/`、`docs/`、测试 | 核心层 |
| `pages/Index.ets` `pages/FeedPage.ets` `pages/player/` `components/player/` `components/motion/` `components/Theme.ets` | 播放与首页 |
| 其余 `pages/` `components/`、`route_map.json` | 功能页面 |

## 2. 状态管理：只用 V2

- 服务是 `@ObservedV2` 单例，字段用 `@Trace`。组件用 `@ComponentV2`，在 `build()` 里直接读服务字段或调用标注「可在 build() 中直接调用」的方法，变化时会自动刷新。不需要 `AppStorage`、`@Link` 或逐层传参。
- 不要混用 V1 装饰器（`@Component`、`@State`、`@Prop`、`@Link`、`@Observed`）。
- **数据对象不可变。** `VideoItem`、`Album`、`DownloadTask` 等是普通接口，改字段不会刷新。服务总是整体替换数组元素；界面也不要就地修改从服务读到的对象。
- 界面不直接给服务字段赋值，改动一律走方法。例外只有三处：`PlayQueue.index` 由播放器写入；`nasHub.pendingPair` 在扫码后由界面赋值，确认或取消后置空；`appNav` 的 `tabBarHidden`、`immersive`、`animate` 由界面写入。`NasLibraryPager` 的 `query` / `sort` / `source` / `author` 可以直接改，改完调用 `refresh()`。
- 列表 key 用 `videoKey(video)`，任务用 `task.token` / `task.id`。

```ts
@ComponentV2
struct LikeButton {
  @Param @Require video: VideoItem;
  build() {
    Image(likes.isLiked(this.video) ? $r('app.media.ic_heart_fill') : $r('app.media.ic_heart'))
      .onClick(() => likes.toggle(this.video))
  }
}
```

## 3. 导航

- `Index.ets` 是唯一的 `@Entry`，用一个 `Navigation(appNav.stack)` 承载二级页面。五个底部页签是首页、发现、下载、本地、我，当前页签在 `appNav.tab`。
- 二级页面走系统路由表 `resources/base/profile/route_map.json`，名称取自 `Routes`，每个页面导出 `<路由名>Builder`。
- 参数用类：`PlayerParam`、`SearchParam`、`IdParam`。**打开播放器只传 `PlayQueue`**：

```ts
appNav.openPlayer(PlayQueue.ofVideos('喜欢', likes.videos(), index));
appNav.openPlayer(PlayQueue.ofPager('日榜', feeds.discover.pager, index), videoKey(item));
```

## 4. 生命周期与线程

- `EntryAbility.onCreate` 调用 `startServices(context)`，按依赖顺序加载；服务之间的联动也集中在 `service/Startup.ets`。服务加载完成前读到的是空列表，`loaded` 为 `false`；界面据此显示骨架屏，不要显示「空」。
- 数据源要等插件与 NAS 设置都读取后才发布。`sources.loaded` 为 `false` 时显示骨架屏，为 `true` 且没有数据源时才显示引导。
- `appUi.foreground` 表示前后台。进入后台时服务会自动停止轮询与预取；播放器自己负责暂停。
- 全部服务运行在主线程，耗时 I/O 都是异步接口；大文件哈希等计算放在 `taskpool`。界面不需要自己切线程。
- 切换条件后，旧请求的结果由服务丢弃，界面不用判断先后。
- `xtok://pair` 链接（扫码或外部打开）统一进入 `nasHub.pendingPair`，由功能页面弹确认页。用户确认后才能调用 `acceptPair()`。

## 5. 错误与提示

- 服务抛出的错误是 `AppError`，`message` 是可以直接显示的中文。界面用 `errorText(e, '操作失败')` 取文案，用 `isCanceled(e)` 忽略用户主动取消。
- 返回 `void` 的方法自己处理错误并用 `notices` 提示；返回 `Promise` 的方法会抛出，由界面捕获。
- 全局提示只用 `notices.show()` / `showAction()`，由 `Index.ets` 放一个宿主组件显示。
- 服务端缺少某项能力时 `nasServer.has()` 返回 `false`，对应入口要隐藏，不要置灰。

## 6. 播放约定

1. 翻页落定：写 `queue.index`，调用 `playback.resolve(video, Playback.options())`，再 `await source.applyTo(player)`。
2. 换片、退出或出错时必须 `source.release()`，否则文件句柄会泄漏。
3. 播放失败：`playback.fallback(video, 已失败的 kind 列表)` 取下一个来源；返回 `null` 再显示错误。HTTP 404 / 410 或 `ErrorKind.MISSING` 时调用 `feeds.videoMissing(video)` 并跳到下一条。
4. 出首帧：`feeds.videoReady(video, durationMs)`，然后 `playback.prefetch(后面几条)`。
5. 续播：起播前取 `watchHistory.resumePosition(video)`；播放中每 5 秒以及暂停、切换、退出时调用 `watchHistory.report(...)`，`playedMs` 来自 `WatchClock`。
6. 剩余不足 5 条时调用 `queue.loadMore()`。
7. 不要把 `video.src` 直接交给播放器：NAS 地址需要签名或账号，原站地址要先校验重定向。
8. `ResolveOptions.token` 在划走时取消，避免继续下载；同一视频的缓存下载会自动合并。
9. 图片合集的 `QueueItem.images` 非空，用 `nasFiles.imageFile()` 取图。

AVPlayer、播放器池、手势、亮度音量、横屏与常亮由播放器组件管理。音频焦点使用 AVPlayer 自带的 `audioInterrupt` 事件。画中画用 `pip`，播控中心与投屏用 `cast`。

## 7. 安全边界

- 所有网络响应都不可信：限制大小、校验类型，单条失败只丢该条。
- 插件只是声明式 JSON，不执行代码。每次请求与每一跳重定向都要落在插件声明的域名内，且不能指向本机或局域网。
- token、密码只存系统密钥库（Asset Store），不进偏好、日志、备份或 URL。账号只发给所属 NAS 的同一来源。
- 明文 HTTP 只允许用于局域网地址；v1 插件可以声明 HTTP 接口，安装前会提醒。
- 系统播放器和系统下载会自行跟随重定向，所以地址先由应用逐跳校验，再把最终地址交给它们；带账号的地址跳到其他站点时会去掉账号。
- NAS 探测与自动查找不带任何账号，认出对应的服务后才登录。
- 确认配对链接后，配对成功才切换到新地址；失败时原来的地址、令牌与密码都不变，也不会发给新地址。换到公网主机时要重新输入 NAS 密码。

## 8. ArkTS 限制速查

不用 `any` / `unknown`、解构、对象展开、函数表达式、嵌套函数声明、`in`、`for..in`、`delete`、索引访问类型、对象字面量类型、`!:` 断言赋值、正则字面量。对象字面量要有明确的接口类型且字段齐全；`catch (e)` 不写类型；只能 `throw` Error 的子类。使用高于 API 12 的接口要先判断 `deviceInfo.sdkApiVersion`。

## 9. 本地检查

```
node --test "entry/src/test/node/**/*.test.mjs"
```

- 测试用 Node 自带能力加载 `.ets`，`kits/` 里是系统 Kit 的模拟实现，只能证明业务逻辑，不能代替真机。
- `service.test.mjs` 用本地假 NAS 走完连接、换 IP、离线、上传、派单、同步与下载；`sources.test.mjs` 用本地假站点走完插件取流。`live.test.mjs` 与真实服务端联调，默认跳过，用法见文件开头。
- 开发时另有一个静态检查脚本（`_tools/arkcheck`），只在开发机上使用，不随仓库分发。

## 10. 功能对照表

状态：● 已实现并编译通过，未经真机验证；— 不做。界面列写负责线程：播 = 播放与首页，页 = 功能页面。

| Xtok 功能 | 核心层接口 | 核心 | 界面 | 说明 |
|---|---|---|---|---|
| **信息流** | | | | |
| 首页推荐 / 日榜两个频道，各自保留列表与位置 | `feeds.home` | ● | 播 | |
| 四个数据源、榜单、排序、分类 | `sources` `feeds.discover` | ● | 页 | 插件或 NAS 源 |
| 数据源插件导入、预览、启停、更新 | `plugins` | ● | 页 | 鸿蒙端独有 |
| 自动续页、下拉刷新、失败重试 | `FeedPager` | ● | 播 / 页 | |
| 筛选：时长、未下载、已关注、作者、已看过、本地排序 | `settings.filters` `applyFilters()` | ● | 页 | |
| 懒查询原帖与作者 | `sources.resolveLinks()` | ● | 播 / 页 | |
| 失效标记与跳过、时长回填 | `feeds.videoMissing()` `videoReady()` | ● | 播 / 页 | |
| 动态封面预览 | `settings.previews` `playback.resolvePreview()` | ● | 页 | |
| **播放** | | | | |
| 本地副本优先、手动切换来源、失败换源 | `playback` | ● | 播 | |
| 预取与缓存预算 | `playback.prefetch()` `mediaCache` | ● | 播 | |
| 播放模式、倍速、画面比例、手势开关 | `settings.player` | ● | 播 | |
| 续播策略、观看历史、仅本次使用 | `watchHistory` | ● | 播 / 页 | |
| 时间点书签、我的书签 | `library.marks()` `markedVideos()` | ● | 播 / 页 | |
| 画中画 | `pip` | ● | 播 | |
| 投屏 | `cast` | ● | 播 | 系统投播，只支持网络视频 |
| **本地数据** | | | | |
| 喜欢、撤销、批量下载喜欢 | `likes` | ● | 播 / 页 | |
| 合集、稍后再看 | `library` | ● | 播 / 页 | |
| 作者关注 / 屏蔽、不感兴趣 | `records` | ● | 播 / 页 | |
| 全局搜索与搜索历史 | `SearchSession` `catalog` `library` | ● | 页 | |
| 无痕模式 | `settings.incognito` | ● | 播 / 页 | |
| 本机推荐 | `recommender` | ● | 播 / 页 | |
| 备份与恢复 | `backup` | ● | 页 | 与 Xtok 互通 |
| **下载与本地** | | | | |
| 下载队列：并发、重试、暂停、优先、仅 Wi-Fi | `downloads` | ● | 页 | 系统下载代理 |
| 保存到图库、另存为 | `downloads` | ● | 页 | 每次由系统确认 |
| 本地视频列表、筛选、排序、删除 | `localVideos` | ● | 页 | |
| 扫描整个图库 | — | — | — | 系统只向特定应用开放该权限，改为用选择器导入 |
| 封面：截取当前帧、选图替换 | `localVideos` | ● | 播 / 页 | |
| 重复文件检测 | `localVideos.findDuplicates()` | ● | 页 | |
| **NAS** | | | | |
| 一个地址复用、自动查找、端口探测 | `nasHub` | ● | 页 | |
| 配对码、扫码、访问密钥 | `nasHub` | ● | 页 | |
| 代下载：单条、批量、进度、取消、重试 | `nasServer` | ● | 播 / 页 | |
| 「NAS 已有」角标与优先播放 | `nasServer.mediaKeyOf()` | ● | 播 / 页 | |
| NAS 媒体库：搜索、排序、删除、播放 | `NasLibraryPager` | ● | 页 | |
| 服务端状态与立即执行 | `nasServer.status` | ● | 页 | |
| WebDAV / OpenList 浏览与播放 | `NasBrowser` | ● | 页 | |
| 图片合集 | `PlayQueue.ofItems()` | ● | 播 / 页 | |
| 索引混播、离线缓存、保存到手机 | `nasFiles` | ● | 页 | |
| 上传与自动归档 | `nasFiles` | ● | 页 | OpenList 不支持上传 |
| SMB 浏览与播放 | — | — | — | 系统没有 SMB 客户端，要支持就得自己实现 SMB2 协议与 NTLM 认证。播放可以走 API 18 起的 `MediaSourceLoader`，更低版本的播放器只接受同步读取，还需要另做本机转发。目前没有条件在真机上对真实的 SMB 服务验证可靠性，所以没有做。探测结果固定为 `UNSUPPORTED`，界面不显示 |
| 多设备同步 | `sync` | ● | 页 | 默认关闭；关闭时仍接收网页后台「发到手机」的视频 |
| **设置与系统** | | | | |
| 深色 / 浅色 / 跟随系统 | `settings.theme` `appUi.dark` | ● | 播 / 页 | |
| 应用锁、禁止截屏 | `appLock` `settings.privacyWindow` | ● | 页 | |
| 应用内代理与测试 | `proxy` `posters` | ● | 播 / 页 | 播放改走 NAS 中转，没有 NAS 时先缓存再播放（API 18 起可改用 `MediaSourceLoader` 边下边播，尚未实现）；封面经 `posters.load()` |
| 缓存大小与清理 | `mediaCache` | ● | 页 | |
| 检查更新 | `updates` | ● | 页 | 鸿蒙不允许应用自行安装，只打开下载页 |
| 更新线路镜像 | — | — | — | 只为下载 APK 服务，鸿蒙不需要 |

# ArkXtok

Xtok 的 HarmonyOS 原生版。用 ArkTS / ArkUI 从零重写，Android 版见 [twAndroid](https://github.com/fhyxz001/twAndroid)。

> 状态：开发中。第一版（v0.1）只做最简可用版本，不追求复刻 Android 版的全部功能。

## 设计原则

- **只做核心闭环**：打开就能刷、上下滑切换、榜单能换。先证明这条链路在鸿蒙上跑得顺，再谈其他。
- **单数据源**：v0.1 只接 Pektino 的 JSON 接口，不做 SSR 解析、不做多数据源。
- **零第三方依赖**：只用系统 Kit（NetworkKit、MediaKit），不引入 ohpm 包，工程保持干净。
- **不做账号体系**：无登录、无云同步，本地状态能少则少。

## v0.1 功能范围

### 页面（底部双 Tab）

| 页面 | 内容 |
| --- | --- |
| 首页 | 沉浸式竖屏视频流，全屏播放，上下滑动切换 |
| 发现 | 双列瀑布流封面墙，点击任意封面跳到首页对应位置播放 |

### 首页

- 顶部频道切换：**日榜 / 周榜 / 月榜 / 总榜**，切换后从第一页重新加载
- 排序切换：播放最多（`pv`）/ 收藏最多（`favorite`）
- 当前视频自动播放、循环播放；滑走即暂停，只允许一个视频在播
- 单击暂停 / 继续，静音开关，底部细进度条（只显示，不拖动）
- 信息浮层：作者 `@handle`、标题、播放数、收藏数、时长
- 「原帖」按钮：跳转浏览器打开 X 原帖（有 `tweet_url` 时才显示）
- 滑到接近末尾时自动加载下一页；下拉刷新回到第一页

### 发现

- 与首页共用同一份数据和频道 / 排序选择，封面 + 时长 + 播放数
- 滚动到底自动加载下一页，下拉刷新

### 通用

- 加载中、加载失败（带重试按钮）、空列表三种状态都要有明确 UI，不许白屏
- 列表按视频 `id` 去重
- 切到后台自动暂停，回到前台恢复播放

## v0.1 明确不做

Android 版已有、但第一版砍掉的功能，先列在这里防止范围膨胀：

| 功能 | 计划 |
| --- | --- |
| 分类筛选（category） | v0.2，接口已支持，只差 UI |
| 本地收藏 / 观看历史 | v0.2 |
| 宝藏发掘 / 飙升 / 随机 / 推荐频道 | v0.2（需 SSR 解析或多源合并） |
| 视频下载到本地 | v0.3 |
| 本地视频播放 | v0.3 |
| 搜索 | 待定 |
| 多数据源（TwiClip / TwiIdol 等） | 待定 |
| NAS 联动（浏览 / 上传 / 远程下载） | 待定，鸿蒙侧方案未定 |
| 应用内代理设置 | 不做，依赖系统网络 / 代理 App |
| 应用内更新检查 | 不做，靠 GitHub Releases 手动更新 |
| 关注 / 屏蔽作者、个性化推荐 | 不做 |

## 数据源

Pektino 公开 JSON 接口，无需鉴权：

```
GET https://pektino.com/api/media
  ?page=1
  &per_page=30
  &range=timely        # timely=日榜 weekly=周榜 monthly=月榜 all=总榜
  &category=           # v0.1 固定空
  &isFilteredOnly=0
  &sort=pv             # pv=播放最多 favorite=收藏最多
```

响应结构：`{ items: [...], currentPage, lastPage }`，`currentPage < lastPage` 时有下一页。

`items` 单条字段（以 Android 版 `MediaRepository.normalizeMediaItem` 为准）：

| 字段 | 说明 |
| --- | --- |
| `id` / `url_cd` | 视频标识，优先 `id`，为空用 `url_cd` |
| `mp4` | 视频直链（也可能是 `url` / `video_url` / `src`，按序取第一个合法 http(s) 地址） |
| `thumbnail` | 封面图 |
| `title` | 标题，可能为空 |
| `time` / `duration` | 时长，秒；大于 10000 时按毫秒换算 |
| `pv` / `favorite` | 播放数 / 收藏数 |
| `tweet_url` / `tweet_account` | X 原帖链接 / 作者 handle |
| `posted_at` | 发布时间 |

注意：接口和视频直链在部分网络环境下需要代理，App 本身不处理，交给系统网络。

## 技术方案

- **语言 / UI**：ArkTS + ArkUI（Stage 模型），DevEco Studio 工程
- **目标系统**：HarmonyOS NEXT（API 12+），手机形态优先，不做平板 / 折叠屏适配
- **网络**：`@kit.NetworkKit` 的 `http` 模块
- **播放**：`@kit.MediaKit` 的 AVPlayer + XComponent 渲染；全局只维护一个播放器实例，切换视频时换源，不为每条视频建播放器
- **图片**：ArkUI `Image` 组件直接加载封面 URL
- **bundleName**：`io.github.fhyxz001.arkxtok`

工程结构（单 `entry` 模块）：

```
entry/src/main/ets/
├── entryability/     # EntryAbility
├── pages/            # Index（双 Tab 容器）、FeedPage、DiscoverPage
├── components/       # VideoCard、InfoOverlay、ChannelBar、StateView（加载/失败/空）
├── data/             # PektinoClient（接口请求）、FeedStore（列表状态与分页）
└── model/            # MediaItem、FeedRange、SortType
```

## 构建与安装

1. 用 DevEco Studio 打开工程，等待 ohpm / hvigor 同步完成
2. 连接 HarmonyOS NEXT 真机，开启开发者模式与 USB 调试
3. 直接 Run 即可；如需打包分发，在 DevEco Studio 里配置自己的签名证书后 Build Hap
4. GitHub Releases 发布的将是未签名 `.hap`，需用小白调试助手等工具自签名侧载，有效期以签名方式为准

## 路线图

- **v0.1**：双 Tab + 四榜单 + 沉浸播放（本文档范围）
- **v0.2**：分类筛选、本地收藏与历史、发现频道（宝藏 / 飙升 / 随机）
- **v0.3**：下载与本地播放
- **以后**：多数据源、NAS 联动，看实际使用需求再定

## 声明

本项目为个人学习项目，视频内容来自第三方站点聚合的公开链接，版权归原作者所有。App 不存储、不托管任何视频文件，播放时直接请求源站直链。

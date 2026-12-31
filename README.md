# ArkXtok

HarmonyOS 上的通用短视频播放器，ArkTS / ArkUI 原生实现。Android 版 Xtok 见 [twAndroid](https://github.com/fhyxz001/twAndroid)。

> 状态：开发中。第一版（v0.1）只做最简可用版本，不追求复刻 Android 版的全部功能。

## 核心设计：数据源插件化

ArkXtok 本体**不内置任何数据源**，代码里不出现任何站点域名、接口地址和分类词。它只做三件事：

1. **插件引擎**：解析用户导入的声明式 JSON 插件（纯配置、不执行代码），按插件描述去请求列表接口、映射字段
2. **播放器**：沉浸式竖屏视频流 + 瀑布流发现页，频道、排序、分类全部由当前插件定义，App 只负责渲染
3. **插件管理**：导入（本地文件 / URL / 粘贴文本）、预览、启用、切换、删除

首次打开 App 没有任何内容，先去「插件」页导入一个数据源插件才能刷。插件规范见 [docs/PLUGIN.md](docs/PLUGIN.md)，示例插件见 [plugins/pektino.json](plugins/pektino.json)——它只是仓库里附带的一份配置示例，不会编译进 App，需要用户自己导入。

## v0.1 功能范围

### 页面（底部三 Tab）

| 页面 | 内容 |
| --- | --- |
| 首页 | 沉浸式竖屏视频流，全屏播放，上下滑动切换 |
| 发现 | 双列瀑布流封面墙，点击任意封面跳到首页对应位置播放 |
| 插件 | 已装插件列表、导入、启用 / 切换、删除 |

### 首页 / 发现

- 顶部频道、排序、分类筛选全部来自当前插件的声明，插件没声明的就不显示
- 当前视频自动播放、循环播放；滑走即暂停，只允许一个视频在播
- 单击暂停 / 继续，静音开关，底部细进度条（只显示，不拖动）
- 信息浮层：作者、标题、播放数、收藏数、时长（插件映射了才显示）
- 「原帖」按钮：插件提供了 `sourceUrl` 时显示，跳转浏览器打开
- 滑到接近末尾自动加载下一页，下拉刷新回到第一页，列表按视频 `id` 去重
- 加载中、加载失败（带重试）、空列表、无插件四种状态都要有明确 UI，不许白屏
- 切到后台自动暂停，回到前台恢复播放

### 插件管理

- 三种导入：本地 `.json` 文件、URL 直链、粘贴 JSON 文本
- 导入先校验并预览（名称、作者、请求域名、频道），确认后才启用
- 可装多个插件，同一时间启用一个；同 `id` 导入视为更新
- 插件原文存 App 沙箱，删除插件不影响其他数据

## v0.1 明确不做

Android 版已有、但第一版砍掉的功能，先列在这里防止范围膨胀：

| 功能 | 计划 |
| --- | --- |
| 本地收藏 / 观看历史 | v0.2 |
| 插件自动更新检查 | v0.2（导入时已记录来源 URL） |
| 视频下载到本地 | v0.3 |
| 本地视频播放 | v0.3 |
| 搜索 | 待定（需插件规范扩展搜索接口） |
| HTML / SSR 解析类插件 | 待定，v1 插件只支持 JSON 接口 |
| NAS 联动（浏览 / 上传 / 远程下载） | 待定，鸿蒙侧方案未定 |
| 应用内代理设置 | 不做，依赖系统网络 / 代理 App |
| 应用内更新检查 | 不做，靠 GitHub Releases 手动更新 |
| 账号、关注 / 屏蔽作者、个性化推荐 | 不做 |

## 插件规范速览

一个插件就是一份 JSON：请求地址与参数模板、频道 / 排序 / 分类选项、分页方式、字段映射。完整规范和引擎规则（校验、安全、容错）见 [docs/PLUGIN.md](docs/PLUGIN.md)。

```jsonc
{
  "schemaVersion": 1,
  "id": "example",
  "name": "示例源",
  "version": "1.0.0",
  "type": "http-json",
  "request": {
    "method": "GET",
    "url": "https://example.com/api/list",
    "query": { "page": "{page}", "per_page": "{perPage}", "range": "{channel}" }
  },
  "channels": [{ "id": "daily", "label": "日榜", "value": "timely" }],
  "pagination": { "pageStart": 1, "perPage": 30, "itemsPath": "items" },
  "mapping": { "id": "id", "videoUrl": "mp4", "thumbnail": "thumbnail", "title": "title" }
}
```

注意：插件接口和视频直链在部分网络环境下需要代理，App 本身不处理，交给系统网络。

## 技术方案

- **语言 / UI**：ArkTS + ArkUI（Stage 模型），DevEco Studio 工程
- **目标系统**：HarmonyOS NEXT（API 12+），手机形态优先，不做平板 / 折叠屏适配
- **网络**：`@kit.NetworkKit` 的 `http` 模块；文件选择用系统 picker
- **播放**：`@kit.MediaKit` 的 AVPlayer + XComponent 渲染；全局只维护一个播放器实例，切换视频时换源
- **图片**：ArkUI `Image` 组件直接加载封面 URL
- **零第三方依赖**：只用系统 Kit，不引入 ohpm 包
- **bundleName**：`io.github.fhyxz001.arkxtok`

工程结构（单 `entry` 模块）：

```
entry/src/main/ets/
├── entryability/     # EntryAbility
├── pages/            # Index（三 Tab 容器）、FeedPage、DiscoverPage、PluginsPage
├── components/       # VideoCard、InfoOverlay、ChannelBar、StateView（加载/失败/空/无插件）
├── plugin/           # PluginSpec（类型与校验）、PluginEngine（请求与映射）、PluginStore（导入/存储/启停）
└── model/            # MediaItem（插件映射后的统一模型）
```

## 构建与安装

1. 用 DevEco Studio 打开工程，等待 ohpm / hvigor 同步完成
2. 连接 HarmonyOS NEXT 真机，开启开发者模式与 USB 调试
3. 直接 Run 即可；如需打包分发，在 DevEco Studio 里配置自己的签名证书后 Build Hap
4. GitHub Releases 发布的将是未签名 `.hap`，需用小白调试助手等工具自签名侧载，有效期以签名方式为准

## 路线图

- **v0.1**：插件引擎 + 三 Tab + 沉浸播放（本文档范围）
- **v0.2**：本地收藏与历史、插件更新检查
- **v0.3**：下载与本地播放
- **以后**：搜索、HTML 解析类插件、NAS 联动，看实际使用需求再定

## 声明

本项目为个人学习项目。App 本体不内置、不托管、不分发任何视频内容，内容完全由用户自行导入的插件决定，版权归原作者所有。

# 虎渐渐抖音助手（HJJHelper）

[![语言 Objective-C](https://img.shields.io/badge/Language-Objective--C-007ec6?style=plastic)](Sources/)
[![iOS 最低部署目标 14.0](https://img.shields.io/badge/iOS%20target-14.0%2B-5555a8?style=plastic&logo=apple)](Makefile)
[![GitHub Releases 累计下载次数](https://img.shields.io/github/downloads/Hujj1306/HJJhelper/total?style=plastic&label=Downloads&color=a3418d)](https://github.com/Hujj1306/HJJhelper/releases)
[![GitHub Stars](https://img.shields.io/github/stars/Hujj1306/HJJhelper?style=social)](https://github.com/Hujj1306/HJJhelper/stargazers)
[![主要适配抖音 40.6.0](https://img.shields.io/badge/Douyin-40.6.0-20958f?style=plastic)](#下载与兼容性)
[![GitHub 最新版本](https://img.shields.io/github/v/release/Hujj1306/HJJhelper?style=plastic&label=Release&color=2e8b57)](https://github.com/Hujj1306/HJJhelper/releases/latest)
[![GitHub Forks](https://img.shields.io/github/forks/Hujj1306/HJJhelper?style=social)](https://github.com/Hujj1306/HJJhelper/forks)

虎渐渐抖音助手是一个 iOS 抖音增强插件，基于 DYYY 扩展，使用 Objective-C Runtime 实现，零 `CydiaSubstrate` / `AVFAudio` 依赖。它提供琉璃液态主题、首页全屏透明底栏、常显视频进度条、悬浮球液态倍速菜单、主页数据自定义，以及顶栏净化、评论区自动暂停、媒体保存、消息防撤回和 AI 视频分析等工具。

[下载最新版](https://github.com/Hujj1306/HJJhelper/releases/latest) · [版本记录](https://github.com/Hujj1306/HJJhelper/releases) · [Telegram 频道](https://t.me/HJJHleper)

## 下载与兼容性

项目主要适配抖音 **40.6.0**，源码的最低部署目标为 **iOS 14.0**，默认编译架构为 **arm64**。实际可用的系统版本取决于所选安装环境。其他抖音版本请以实测为准。

[v1.0.3 发布页](https://github.com/Hujj1306/HJJhelper/releases/tag/v1.0.3)提供以下四种文件，按设备环境选择对应的一项。

| 使用环境 | 发布附件 |
| --- | --- |
| 无根越狱（Rootless） | `HJJHelper_v1.0.3_rootless.deb` |
| 隐根越狱（RootHide） | `HJJHelper_v1.0.3_roothide.deb` |
| 有根越狱（Rootful） | `HJJHelper_v1.0.3_rootful.deb` |
| 巨魔或自签环境 | `HJJHelper_v1.0.3.dylib`（插件动态库） |

## 使用入口

1. 加载插件后，打开 **抖音设置 → 虎渐渐抖音助手**，按需开启各项功能。
2. 刷视频时长按画面，可从快捷菜单打开作品数据、媒体保存、AI 分析等工具。
3. 在助手面板开启「显示快捷悬浮球」后，轻点悬浮球打开快捷菜单，**长按呼出「琉璃液态倍速菜单」**（支持 `0.75x / 1x / 1.2x / 1.5x / 2x / 3x` 实时切换）。

想试用常显进度条或透明底栏，可在助手设置中打开 **播放增强 → 常显视频进度条与时间** 或 **琉璃主题 → 底栏悬浮液态药丸**，开启后即刻生效。

## 功能一览

| 功能 | 能做什么 |
| --- | --- |
| 琉璃液态主题* | 适配 iOS 26 原生 `UIGlassEffect`（低版本自动降级为光学磨砂），覆盖消息页、个人主页与底栏悬浮液态药丸；支持全屏透明底栏联动、消息页快捷栏，以及 `.ttf` / `.otf` 自定义字体导入与排版调节。 |
| 主页数据自定义* | 独立一级入口，原生替换本人主页获赞、关注、粉丝数，并支持自定义抖音原生粉丝团 1~20 级与官方灯牌徽章（仅影响本机显示）。 |
| 首页与信息流 | 按页签或自定义词条隐藏顶栏栏目和角标，提供「仅留推荐 + 关注」预设。可跳过广告、直播卡片或低于设定点赞数的作品。 |
| 播放增强 | 常显视频进度条与左右实时播放时长、首页全屏透明底栏、长按悬浮球琉璃液态倍速菜单、评论区自动暂停、自动连播、默认倍速和防双指误缩放。可展示并复制视频发布时间和属地信息。 |
| 防误触 | 分别为关注、点赞和收藏开启二次确认。 |
| 缓存清理 | 支持冷启动自动清理和手动清理，清理时保留账号登录态、草稿和私信数据库等受保护数据。 |
| 私信与火花 | 将本机已同步的消息保留在撤回档案中。自动续火花支持指定联系人、文案和发送时段。 |
| 直播与伪装主页* | 显示直播在线人数与本机礼物动效演示；伪装主页支持作品列表与详情页 1:1 作者底部栏（浏览量 · 视频分析 · 公开）。礼物演示与伪装仅影响本机显示。 |
| 作品与媒体 | 查看作品数据，保存无水印视频、图集、原声和头像，也可识别视频配乐。 |
| AI 助手 | 配置 OpenAI 兼容接口、Gemini 或 DeepSeek 后，可总结视频文案或分析画面，具体能力取决于所选模型。 |
| 关注清理 | 筛选长期未更新的关注账号，支持批量取关，默认排除互关与密友。 |

> \* 注：带 `*` 标注的 **琉璃液态主题 / 主页数据自定义** 与 **伪装主页** 为官方完整版闭源扩展模块，本开源仓库中以轻量占位文件（`Sources/DAIOpenSourceStubs.m`）替代以保证源码可直接独立编译；如需完整功能，请直接从 [Releases](https://github.com/Hujj1306/HJJhelper/releases/latest) 下载官方预编译包。

## v1.0.3 更新

- 新增 **琉璃液态主题**（消息页 / 个人主页 / 底栏悬浮液态药丸 + 消息页快捷栏 + `.ttf/.otf` 自定义字体）。
- 新增 **首页全屏透明底栏联动**，视频铺满底栏下方，文案、相关搜索与进度条稳居底栏上方。
- 新增 **长按悬浮球「琉璃液态倍速菜单」**（`0.75x ~ 3x` 实时切换）与 **常显视频进度条和实时播放时长**。
- 新增独立入口 **主页数据自定义**（抖音原生获赞 / 关注 / 粉丝 + 原生粉丝团 1~20 级官方徽章）。
- 优化伪装主页作品详情页，自动显示 1:1 作者底部栏（`▶ 浏览量 · 视频分析 · 公开`）。
- 修复全端顶栏净化生效时机与部分越狱 `.deb` 设备进入插件设置页卡顿的问题。

完整变更和附件见 [v1.0.3 发布说明](https://github.com/Hujj1306/HJJhelper/releases/tag/v1.0.3)。

## 从源码构建

准备 [Theos](https://theos.dev/docs/) 和 iOS SDK，在仓库根目录执行构建。`Makefile` 默认使用 Rootless 打包方案。

```bash
git clone https://github.com/Hujj1306/HJJhelper.git
cd HJJhelper
make package FINALPACKAGE=1
```

- **RootHide** 需要支持 `roothide` 打包方案的 Theos。执行 `make package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=roothide`。参见 [RootHide 开发文档](https://github.com/roothide/Developer)。
- **Rootful** 将 [`control`](control) 的 `Architecture` 改为 `iphoneos-arm`，再执行 `make package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=` 覆盖默认打包方案。
- 切换打包方案前先执行 `make clean`。`.deb` 默认输出到 `packages/`，动态库的构建名称为 `HJJHelper.dylib`。参见 [Theos 构建命令](https://theos.dev/docs/commands)和 [打包说明](https://theos.dev/docs/packaging)。

| 路径 | 内容 |
| --- | --- |
| [`Makefile`](Makefile) | Theos 构建配置、版本与依赖 |
| [`control`](control) | Debian 软件包元数据 |
| [`HJJHelper.plist`](HJJHelper.plist) | 插件加载的应用和进程过滤条件 |
| [`Tweak.xm`](Tweak.xm) | 插件初始化入口 |
| [`Sources/`](Sources/) | Objective-C 功能模块（含闭源模块占位桩 `DAIOpenSourceStubs.m`） |

## 问题反馈

遇到功能失效或闪退时，可在助手设置中打开「运行诊断」。反馈时附上抖音版本、iOS 版本、插件版本、安装环境、复现步骤和相关诊断信息。可通过 [GitHub Issues](https://github.com/Hujj1306/HJJhelper/issues) 或项目的 [Telegram 频道](https://t.me/HJJHleper) 反馈。

## 致谢

感谢 DYYY 项目及社区贡献者。项目用于 iOS 技术学习、Objective-C Runtime 研究和个人测试。使用时请遵守平台规则并尊重他人权益。

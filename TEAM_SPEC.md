# 全都能抖音助手 · 五人智能体协作与接口规范（TEAM_SPEC）

> **生效版本**：v1.0.3 起持续沿用  
> **目标环境**：抖音 iOS 41.6.0 / iOS 27.3（兼容 iOS 14.0+），纯 `arm64` `.dylib`（巨魔/侧载，**不打 `.deb`，零 CydiaSubstrate 依赖**）  
> **项目根目录**：`D:\项目\HJJ\HJJHelper_v1.0.3_GitHub_OpenSource\HJJHelper_v1.0.3_GitHub_OpenSource`

---

## 一、五人分工与绝对禁区（防撞车铁律）

**核心原则：一人管一块文件，严禁跨界修改他人文件；所有改动必须经 1 号（反重力）审计签字后，由 2 号统一合并并编译 `.dylib`。**

### 1 号：总控 & 审计官（反重力 · Orca 窗口 1）
- **职责**：需求拆解、接口契约维护、开源方案调研、真机日志分析、电脑端 UI 预览维护、**逐项代码审计与放行签字**。
- **独占目录/文件**：
  - `TEAM_SPEC.md`（本规范，仅 1 号修改）
  - `AUDIT_REPORT.md`（每轮审计结论）
  - `ui_preview/*`（电脑端浏览器 UI 预览工作台）
  - `user_materials/*`、`assets/*`（用户日志、参考截图、圆形悬浮球素材）
- **红线**：绝不直接修改 `Sources/*`、`Tweak.xm`、`Makefile`。

### 2 号：UI 架构 & 统一打包官（Orca 窗口 2）
- **职责**：5 底栏主面板、首页 2×2 类苹果快捷指令自动化包、弹窗不透明底色修复、长按卡片排版修复、悬浮球换圆形图、沙盒专属目录管理、**全队唯一合并/编译 `.dylib`/打 Git tag/归档 `releases/vX.Y.Z/` 权限**。
- **独占文件**：
  - `Sources/DAISettingsController.h/.m`
  - `Sources/DAISettingsInjector.h/.m`
  - `Sources/DAITheme.h/.m`
  - `Sources/DAINoticeView.h/.m`
  - `Sources/DAILongPressInjector.h/.m`
  - `Sources/DAIFloatingCard.h/.m`
  - `Sources/DAIFloatingButton.h/.m`、`Sources/DAIFloatingBallIcon.h`、`Sources/DAIFloatingButtonIcon.h`
  - `Sources/DAIConfig.h/.m`、`Sources/DAISafeHook.h/.m`
  - `Sources/DAIServerClient.h/.m`、`Sources/DAIUpdateChecker.h/.m`
  - `Sources/DAIDiagnosticLog.h/.m`、`Sources/DAICacheCleaner.h/.m`
  - `Sources/DAIAuthorGate.h/.m`、`Sources/DAIApiClient.h/.m`
  - `Tweak.xm`、`Makefile`、`RESULT.md`

### 3 号：底层 Hook & 无水印下载攻坚手（Orca 窗口 3）
- **职责**：无感双保险无水印视频下载、图集左右滑动多选保存弹窗、对照 `user_materials/probe_log_41.6.0_20261226.txt` 修复全部抖音 41.6.0 Hook。
- **独占文件**：
  - `Sources/DAIMediaSaver.h/.m`、`Sources/DAIVideoExtractor.h/.m`
  - `Sources/DAIWorkInspector.h/.m`、`Sources/DAIMusicRecognizer.h/.m`
  - `Sources/DAIPlaybackEnhance.h/.m`、`Sources/DAILiveEnhance.h/.m`
  - `Sources/DAIMiniAppAdSkip.h/.m`、`Sources/DAIVideoMetaLabel.h/.m`
  - `Sources/DAIRecallGuard.h/.m`、`Sources/DAIRecallStore.h/.m`
  - `Sources/DAIExtraEnhance.h/.m`、`Sources/DAIConfirmGuard.h/.m`
  - `Sources/DAIJokerProfile.h/.m`、`Sources/DAILiveLocalGift.h/.m`
  - `Sources/DAIAutoSpark.h/.m`、`Sources/DAIFollowCleaner.h/.m`
  - 允许新建独立文件（如 `Sources/DAIAlbumPreviewPicker.h/.m`），并在交接清单中通知 2 号加入 `Makefile`。
- **红线**：
  - 严禁修改 2 号与 4 号的独占文件；
  - 直播间模块**严禁隐藏 `IESLivePublicScreenView`（直播公屏文字）**，彻底删除任何“直播去文字清屏”逻辑；
  - 若需要新配置项，一律使用下文第四节预定义的 `NSUserDefaults` Key，不私改 `DAIConfig.h/.m`。

### 4 号：抖音美化 & 皮肤装潢师（Orca 窗口 4）
- **职责**：独立「美化」页、4 套开源调校抖音液态玻璃预设、抖音 `.zip` 皮肤包解析与图标/壁纸替换（支持云端与本地导入）、底栏/顶栏按钮净化。
- **独占文件**：
  - `Sources/DAIGlassTheme.h/.m`
  - `Sources/DAITopBarCleaner.h/.m`
  - 新增：`Sources/DAIDouyinSkinManager.h/.m`、`Sources/DAIBeautyHubViewController.h/.m`（交接时通知 2 号加入 `Makefile` 并挂到第 2 个底栏 Tab「美化」）
  - `themes_src/*`（如需生成示例皮肤包素材）
- **红线**：
  - 插件自身设置 UI 保持统一默认深色，**所有皮肤与液态玻璃只美化抖音本体 UI**；
  - 严禁修改 2 号与 3 号的独占文件。

### 5 号：服务器运维官（Muse · 外部独立管理）
- **职责**：维护国内服务器 `http://103.236.77.192:26038`（详见 `SERVER_API.md`）：
  1. 无感无水印解析兜底接口 `GET /api/parse?url=...`（部署开源 `Evil0ctal/Douyin_TikTok_Download_API`）；
  2. 云端抖音 `.zip` 皮肤包目录 `/themes/index.json` 与 `/themes/*.zip`；
  3. 插件版本与公告下发 `/manifest.json`、`/version.json`、`/config.json`、`/packages/*.dylib`。

---

## 二、统一前后端接口契约（所有智能体必须严格对齐）

### 1. 服务器无水印解析兜底接口（5 号提供，3 号调用）
- **请求**：`GET http://103.236.77.192:26038/api/parse?url=<URL编码后的抖音分享或视频链接>`
- **返回 JSON（HTTP 200）**：
```json
{
  "ok": true,
  "type": "video",
  "aweme_id": "7xxxxxxxxxxxx",
  "desc": "作品文案",
  "author": "作者昵称",
  "cover_url": "https://...",
  "video_url": "https://...无水印高清mp4直链",
  "images": [
    {
      "url": "https://...无水印原图url",
      "live_video_url": ""
    }
  ]
}
```
- `type` 为 `"video"` 时读 `video_url`；为 `"album"` 时读 `images` 数组（`live_video_url` 非空时按 LivePhoto 实况图处理）。
- 失败时返回 `{"ok": false, "error": "原因"}`，客户端优雅提示失败原因并写日志，绝不崩溃。

### 2. 云端抖音 UI 皮肤包清单与 `.zip` 结构（5 号提供，4 号解析）
- **清单地址**：`GET http://103.236.77.192:26038/themes/index.json`
- **返回 JSON**：
```json
{
  "themes": [
    {
      "id": "kuromi_pink",
      "name": "库洛米 · 暗黑粉紫",
      "category": "少女可爱",
      "preview_url": "http://103.236.77.192:26038/themes/kuromi_pink_preview.jpg",
      "zip_url": "http://103.236.77.192:26038/themes/kuromi_pink.zip",
      "sha256": "...",
      "size_bytes": 123456
    }
  ]
}
```
- **`.zip` 内部统一文件约定（本地导入与云端下载完全共用一套）**：
  - `theme.json`：`{"id":"...","name":"...","author":"...","comment_alpha":0.78,"glass_preset":"dew"}`
  - `icons/home.png`、`icons/friend.png`、`icons/publish.png`、`icons/message.png`、`icons/me.png`（对应 41.6.0 实测 `AWENormalModeTabBar` 5 项按钮）
  - `wallpaper_profile.jpg`（可选，个人主页背景）
  - `wallpaper_message.jpg`（可选，消息页背景）

---

## 三、统一本地目录与预设配置键（2/3/4 号共用，防冲突）

### 1. 统一沙盒专属目录（由 2 号提供工具方法，3/4 号按路径读写）
- 根目录：`Documents/QuanDouNeng/`
  - `Documents/QuanDouNeng/Backups/` — 配置 JSON 导入/导出备份
  - `Documents/QuanDouNeng/Logs/` — 插件运行与 41.6.0 命中探测日志 `.txt`
  - `Documents/QuanDouNeng/Themes/` — 已下载或本地导入解压的抖音皮肤包

### 2. 新增功能统一 `NSUserDefaults` 键名（3/4 号可直接读取，2 号统一纳入导出与“一键去除所有 UI 与设置”）
- `qdn_live_hide_shop_card`（BOOL）：直播间屏蔽小黄车/购物车
- `qdn_live_hide_lucky_box`（BOOL）：直播间屏蔽福袋/红包挂件
- `qdn_live_hide_rank_banner`（BOOL）：直播间屏蔽小时榜/活动横幅
- `qdn_live_auto_highest_quality`（BOOL）：直播间自动切换原画最高画质
- `qdn_saver_seamless_video`（BOOL，默认 YES）：视频点击无水印保存无感自动下载
- `qdn_saver_server_fallback`（BOOL，默认 YES）：本地下载失败自动走 Muse `/api/parse` 兜底
- `qdn_glass_preset_id`（NSString）：内置液态玻璃预设（`dew` / `sleepy` / `cinema` / `prism` / `off`）
- `qdn_active_douyin_skin_id`（NSString）：当前生效的抖音 `.zip` 皮肤包 ID（空字符串表示还原默认）
- `qdn_shortcut_slots_v1`（NSArray/NSData）：首页 2×2 快捷槽位与自定义快捷场景包配置
- `qdn_pure_reset_flag`（BOOL）：触发“一键去除所有插件 UI 与设置”的全局还原标记

---

## 四、标准交活与 1 号审计放行流程

1. **各自干活**：2、3、4 号（建议在 Orca 各自独立 worktree 或遵守独占文件表）完成本职任务后，**不直接自行推送远程**，而是输出一份简短《交接清单》：
   - 修改/新增的文件路径列表；
   - 如有新增 `.m` 文件或对外暴露的方法/VC 入口，明确写出类名与方法签名；
   - 对应本轮需求的逐条自检结果。
2. **1 号审计（反重力）**：用户把交接清单或分支名告诉 1 号，1 号审查真实代码 diff，重点检查：
   - 是否越界修改他人文件；
   - 是否引入 `CydiaSubstrate`、私密密钥、多余网络请求或隐藏直播公屏文字；
   - 真机日志里的 `type mismatch`、透明左滑、长按溢出、预览错位是否真正根治；
   - 与 5 号 Muse 接口字段是否 100% 一致。
3. **统一编译归档（仅 2 号执行）**：1 号签字放行后，2 号整合代码、在 WSL Theos 编译 `arm64 .dylib`、跑 `otool -L` 与 `ldid -S` 验签、本地 `git commit` + `tag`（不 `git push`），并归档源码压缩包与 `.dylib` 到 `D:\项目\HJJ\releases\vX.Y.Z\`。

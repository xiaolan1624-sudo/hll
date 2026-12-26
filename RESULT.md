# 全都能抖音助手 v1.0.2 交付说明

## 产物信息
- 文件：`dist/HJJHelper_v1.0.2.dylib`（已同时归档至 `D:\项目\HJJ\releases\v1.0.2\`）
- 架构：`arm64`（`@rpath/HJJHelper.dylib`，零 `CydiaSubstrate`，零 `/var/jb/`，已 `ldid -S` 签名）
- SHA-256：`1d05504d6a89186f6491d2be66adf7b29085b060ca6d5f438eeed4748bfe54bf`
- 文件大小：`1650496` 字节（约 1.6 MB）

## 本版修改清单
1. **接入 Muse 国内服务器（`http://103.236.77.192:26038`）**：新增 `Sources/DAIServerClient.h/.m` 并接入 `Sources/DAIUpdateChecker.m`、`Sources/DAISettingsController.m`，统一使用单个地址常量 `kDYSServerBaseURL`；支持 `/manifest.json`（及 `/version.json`）更新检测与 SHA-256 下载校验、`/config.json` 作者公告弹窗与维护提示、`/themes/index.json` 与 `theme.json` 云端主题热切换（无需重启抖音）。本地缓存位于 `Library/Application Support/DYStudio/` 并已加入缓存清理保护白名单。
2. **修复透明度过低看不清字**：`Sources/DAITheme.m`、`Sources/DAINoticeView.m`、`Sources/DAIGlassTheme.m`、`Sources/DAIMediaSaver.m` 全面改为 90%~94% 高对比深色磨砂底板，并修复开启主题后底栏“消失”的问题。
3. **重构无水印下载内核（参考 `huami1314/DYYY` 41.6 方案）**：`Sources/DAIMediaSaver.m` 改用宿主默认网络会话，新增 `ImageIO` 解码兼容抖音 41.6.0 WebP/HEIC 图集和新版单张实况照片，修复头像提取并在无资源时自动隐藏无效按钮。
4. **修复小程序跳广告只能成功一次**：`Sources/DAIMiniAppAdSkip.m` 将永久锁死标记改为 2.5 秒短防抖并在关闭广告后自动重置。
5. **修复直播间无文字**：`Sources/DAILiveEnhance.m` 收紧挂件白名单，保护公屏聊天与文字容器不被误隐藏。
6. **修复主页下拉背景异常 & 粘贴主页链接克隆**：`Sources/DAIJokerProfile.h/.m` 去掉主页强刷干扰、增强 41.6.0 主页用户模型识别，并在设置页新增「粘贴抖音主页分享链接一键导入克隆」。

## 待真机验证项
- 真机确认抖音宿主是否拦截 `http://103.236.77.192:26038`（ATS）；如拦截需 Muse 配置 HTTPS 域名后修改 `kDYSServerBaseURL` 一行即可。
- 真机验证视频/图集/实况无水印保存、小程序连续多次跳广告、粘贴主页链接自动克隆及作者公告弹窗。

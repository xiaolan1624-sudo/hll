# 全都能抖音助手 v1.0.3

## 交付文件

- arm64 免越狱注入库：`dist/HJJHelper_v1.0.3.dylib`
- 完整源码包：`D:\项目\HJJ\releases\v1.0.3\HJJHelper_v1.0.3_source.zip`
- 发布归档目录：`D:\项目\HJJ\releases\v1.0.3\`
- 文件大小：1,816,784 字节
- SHA-256：`d524fa682046ebbe5c5c0ea6b9c42db177f32cd765cdf5983b8f9138c960f5b9`
- 已在 Ubuntu-Theos 中使用 `ldid -S` 签名。未生成 `.deb`，未推送远端。

## 编译与二进制检查

执行命令：

```sh
THEOS=/home/dev/theos make clean all FINALPACKAGE=1
```

构建完成，0 错误、0 编译警告。实际检查输出：

```text
$ file dist/HJJHelper_v1.0.3.dylib
dist/HJJHelper_v1.0.3.dylib: Mach-O 64-bit arm64 dynamically linked shared library, flags:<NOUNDEFS|DYLDLINK|TWOLEVEL|NO_REEXPORTED_DYLIBS|HAS_TLV_DESCRIPTORS>

$ otool -D dist/HJJHelper_v1.0.3.dylib
dist/HJJHelper_v1.0.3.dylib:
@rpath/HJJHelper.dylib

$ otool -L dist/HJJHelper_v1.0.3.dylib
dist/HJJHelper_v1.0.3.dylib:
	@rpath/HJJHelper.dylib (compatibility version 0.0.0, current version 0.0.0)
	/usr/lib/libobjc.A.dylib (compatibility version 1.0.0, current version 228.0.0)
	/System/Library/Frameworks/Foundation.framework/Foundation (compatibility version 300.0.0, current version 1971.0.0)
	/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation (compatibility version 150.0.0, current version 1971.0.0)
	/System/Library/Frameworks/UIKit.framework/UIKit (compatibility version 1.0.0, current version 6441.1.101)
	/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics (compatibility version 64.0.0, current version 1690.5.4)
	/System/Library/Frameworks/QuartzCore.framework/QuartzCore (compatibility version 1.2.0, current version 1.11.0)
	/System/Library/Frameworks/CoreText.framework/CoreText (compatibility version 1.0.0, current version 1.0.0)
	/System/Library/Frameworks/AVFoundation.framework/AVFoundation (compatibility version 1.0.0, current version 2.0.0)
	/System/Library/Frameworks/Photos.framework/Photos (compatibility version 1.0.0, current version 542.0.130)
	/System/Library/Frameworks/Security.framework/Security (compatibility version 1.0.0, current version 60420.102.1)
	/System/Library/Frameworks/MediaPlayer.framework/MediaPlayer (compatibility version 1.0.0, current version 1.0.0)
	/System/Library/Frameworks/ImageIO.framework/ImageIO (compatibility version 1.0.0, current version 1.0.0)
	/usr/lib/libsqlite3.dylib (compatibility version 9.0.0, current version 346.0.0)
	/usr/lib/libc++.1.dylib (compatibility version 1.0.0, current version 1500.65.0)
	/usr/lib/libSystem.B.dylib (compatibility version 1.0.0, current version 1319.100.3)
	/System/Library/Frameworks/CoreMedia.framework/CoreMedia (compatibility version 1.0.0, current version 1.0.0)

$ sha256sum dist/HJJHelper_v1.0.3.dylib
d524fa682046ebbe5c5c0ea6b9c42db177f32cd765cdf5983b8f9138c960f5b9  dist/HJJHelper_v1.0.3.dylib
```

`otool -L` 只列出系统库和框架，未发现 `CydiaSubstrate` 或 `/var/jb/` 依赖。

## 主要改动

- 悬浮球使用内置圆形图标和细高光边框；设置中心改为「常用 / 美化 / 视频 / 社交 / 系统」五栏，增加四个快捷槽位、场景包、开启项计数和二次确认还原。
- 美化页加入四种玻璃预设、底栏图标替换与单项隐藏、ZIP 主题下载/导入和主页/消息壁纸入口。
- 视频保存从原生入口静默启动本地优先下载；失败时尝试 Muse 解析。图集支持滑动预览、缩略图、当前/多选/全部保存及实况配对保存。
- 直播设置拆分为购物车、红包、小时榜横幅和画质开关；不隐藏直播聊天公屏。
- 修正 41.6.0 的 Hook 参数和主页模型兼容；配置备份、运行日志、主题文件统一使用 `Documents/QuanDouNeng/{Backups,Logs,Themes}`。系统页新增本地目录浏览和系统分享导出。
- 更新 README、更新日志与 GitHub 构建流程；构建流程只生成 dylib。

## 真机测试说明

- 当前完成编译、链接、签名与依赖检查；尚未在 iPhone 上运行。请重点测试原生保存、视频/图集、直播画质、底栏按钮、壁纸与目录分享。
- ZIP 会下载或导入到 `Documents/QuanDouNeng/Themes/` 并可分享导出。尚无目标主题 ZIP 格式说明，因此不会解压或将未知格式写入抖音界面。
- Muse 地址目前是 HTTP。若抖音 41.6.0 的 ATS 策略阻止请求，备用解析需要 HTTPS 或运行环境允许该 HTTP 请求；本地直链路线不依赖 Muse。
# v1.0.4 Final Build

- Build: `THEOS=/home/dev/theos THEOS make clean all FINALPACKAGE=1` (arm64, no warnings).
- File: `dist/HJJHelper_v1.0.4.dylib` — Mach-O 64-bit arm64 dynamically linked shared library.
- Install name: `@rpath/HJJHelper.dylib`.
- SHA-256: `2beadb59a9234359d52dba54aa59d7d83c6e5efeda8ceb45007bb0ff07ecb454`.
- Size: `1867296` bytes.
- `otool -L`: `@rpath/HJJHelper.dylib`, `/usr/lib/libobjc.A.dylib`, Foundation, CoreFoundation, UIKit, CoreGraphics, QuartzCore, CoreText, AVFoundation, Photos, Security, MediaPlayer, ImageIO, `/usr/lib/libsqlite3.dylib`, `/usr/lib/libc++.1.dylib`, `/usr/lib/libSystem.B.dylib`, CoreMedia. No CydiaSubstrate, `/var/jb/`, or third-party dynamic library dependency found.
- Three-way merge: agent 3 media/runtime hooks; agent 4 beauty hub and skin manager; agent 2 UI, theme, settings, server client, package metadata.
# v1.0.5 Final Build

- Build: `THEOS=/home/dev/theos make clean all FINALPACKAGE=1`; arm64 build/link/sign completed with no errors or warnings.
- Binary: `dist/HJJHelper_v1.0.5.dylib`; `Mach-O 64-bit arm64 dynamically linked shared library`.
- Install ID: `@rpath/HJJHelper.dylib`.
- Size: `1867584` bytes.
- SHA-256: `3d6051bb49b087b26705ca4022f5be0b7f5e6da8a4a912e03e82c384ab4e4a43`.
- `otool -L`: `@rpath/HJJHelper.dylib`, `/usr/lib/libobjc.A.dylib`, Foundation, CoreFoundation, UIKit, CoreGraphics, QuartzCore, CoreText, AVFoundation, Photos, Security, MediaPlayer, ImageIO, `/usr/lib/libsqlite3.dylib`, `/usr/lib/libc++.1.dylib`, `/usr/lib/libSystem.B.dylib`, CoreMedia. No CydiaSubstrate, `/var/jb/`, or third-party dynamic library dependency.
- Merged changes: agent 3 download/runtime hook updates; agent 4 skin/beauty changes; agent 2 cloud naming, diagnostic runtime scanner, and log UI.

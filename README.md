# 全都能抖音助手 v1.0.3

这是一个面向抖音 iOS 的 arm64 注入动态库项目，当前按抖音 41.6.0 / iOS 27.3 校准。真机兼容性仍以实际安装测试为准。

本版本交付 `.dylib`，不构建 `.deb`。插件图标直接内置在动态库中，不需要额外资源包。

## 功能

- **常用**：全局搜索、四个可编辑快捷槽位、快捷场景包、当前已开启功能计数，以及双重确认后一键关闭插件功能并清理皮肤资源。
- **美化**：四套高对比深色玻璃样式、底栏图标替换与单项隐藏、顶栏和评论区域微调、从文件导入 ZIP 与主页/消息壁纸。
- **视频**：原生保存入口可转入无水印下载；本地解析优先，失败时使用 Muse 解析接口。图集提供大图翻页、缩略图、多选保存、保存当前和保存全部，并尝试保存配对的实况视频。
- **直播**：购物车、福袋红包、小时榜横幅与最高画质分别设置；不会隐藏直播间聊天文字。
- **社交与工具**：保留原有私信、防误触、AI、主页本地显示模拟、礼物本地演示和其他工具。
- **备份与日志**：抖音沙盒统一目录为 `Documents/QuanDouNeng/`，配置放在 `Backups/`，运行与导出日志放在 `Logs/`，导入或下载的主题文件放在 `Themes/`。

## 构建

需要 Theos 与 iOS SDK。仓库默认配置为 `arm64`；只生成动态库：

```sh
THEOS=/path/to/theos make clean all FINALPACKAGE=1
```

编译产物位于 `.theos/obj/arm64/HJJHelper.dylib`。签名与依赖检查示例：

```sh
ldid -S .theos/obj/arm64/HJJHelper.dylib
file .theos/obj/arm64/HJJHelper.dylib
otool -D .theos/obj/arm64/HJJHelper.dylib
otool -L .theos/obj/arm64/HJJHelper.dylib
sha256sum .theos/obj/arm64/HJJHelper.dylib
```

## 测试范围

项目包含按 41.6.0 探测结果设置的 Objective-C Runtime Hook；抖音内部类名和方法可能随版本变化。需要在目标设备重点测试保存权限、视频与图集解析、图集实况配对、底栏按钮布局、直播画质和主页显示。主页数据模拟和本地礼物仅影响当前设备界面。

## 设计参考

玻璃界面使用 UIKit 独立实现，没有把 SwiftUI LiquidGlassKit 加入动态库依赖。视觉设计参考了 [DYYY](https://github.com/huami1314/DYYY)、[LiquidGlassKit](https://github.com/DnV1eX/LiquidGlassKit) 与 [Douyin-Sleepy-Glass](https://github.com/Cold577/Douyin-Sleepy-Glass) 的公开界面方向；本仓库没有拷贝这些项目的实现代码。

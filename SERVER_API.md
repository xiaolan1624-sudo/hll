# DYStudio 服务器接口说明（给 GPT / Codex）

把这个文件放进 DYStudio 项目根目录，命名为 `SERVER_API.md`，然后在 Orca 里对 GPT 说：

```text
读项目根目录的 SERVER_API.md，按里面的接口给 DYStudio 插件加上联网功能：
1. 启动后检查插件更新（manifest.json / version.json）；
2. 主题模板列表、下载、缓存、热更新应用（themes/index.json）；
3. 远程配置和公告（config.json）。
服务器已经由 Muse 搭好并实测可用，你不要登录服务器、不要问服务器密码，
只写插件客户端代码。把服务器地址写成一个统一常量，替换掉原来的
YOUR_SERVER_DOMAIN 占位符，不要把地址散落在各个文件里。
做完把改了哪些文件、怎么测试、还有什么没做，写到 RESULT.md。
不要改无关模块，不要在代码里写任何密码、Token 或密钥。
```

## 分工

- **Muse**：负责服务器。装软件、配 nginx、上传更新包和主题包、更新 JSON 里的版本号和 sha256、外网实测接口通不通。
- **GPT / Codex**：负责插件客户端代码。联网请求、更新检查、下载校验、主题下载与热应用、相关 UI。
- **用户**：在 Orca 里把任务发给 GPT，把 GPT 改好的代码/仓库给 Muse 检查部署，最后在手机上真机测试。

GPT 不能直接登录服务器，也不需要。插件只需要访问下面这些公开网址。

## 服务器地址

```text
基础地址：http://103.236.77.192:26038
```

代码里只保留一个常量，例如：

```objc
static NSString * const DYSServerBaseURL = @"http://103.236.77.192:26038";
```

以后换域名/HTTPS 只改这一处。当前是 HTTP 测试地址：如果抖音宿主的 ATS 拦截 HTTP 请求，告诉用户，由 Muse 给服务器套 HTTPS 域名，客户端只换基础地址常量。

## 接口（已实测外网 200）

| 用途 | 地址 |
|---|---|
| 总清单（优先读这个） | `GET /manifest.json` |
| 插件更新检查 | `GET /version.json` |
| 远程配置/公告 | `GET /config.json` |
| 主题模板列表 | `GET /themes/index.json` |
| 单个主题模板 | `GET /themes/<主题id>/theme.json` |
| 插件更新包 | `GET /packages/<文件名>` |
| 主题包 | `GET /themes/packages/<文件名>` |
| 健康检查 | `GET /health.json` |

### manifest.json

```json
{
  "schema": 1,
  "plugin": {
    "version": "0.0.0",
    "build": 0,
    "download_url": "",
    "sha256": "",
    "size": 0,
    "force_update": false,
    "notes": "等待上传第一个更新包"
  },
  "themes_index_url": "http://103.236.77.192:26038/themes/index.json",
  "config_url": "http://103.236.77.192:26038/config.json",
  "updated_at": "2026-12-26"
}
```

现在 `version` 是占位 `0.0.0`、`download_url` 为空，表示还没有正式更新包。客户端遇到空 `download_url` 必须安静跳过，不能报错弹窗。Muse 上传正式包后会把这几个字段改成真实值，客户端代码不用改。

### themes/index.json

```json
{
  "version": 1,
  "themes": [
    {
      "id": "default",
      "name": "默认主题",
      "version": "1.0.0",
      "preview_url": "",
      "package_url": "",
      "theme_url": "http://103.236.77.192:26038/themes/default/theme.json",
      "sha256": "",
      "size": 0,
      "updated_at": "2026-12-26"
    }
  ]
}
```

### theme.json（主题模板）

```json
{
  "id": "default",
  "name": "默认主题",
  "version": "1.0.0",
  "colors": {
    "primary": "#000000",
    "background": "#FFFFFF",
    "surface": "#F5F5F5",
    "text": "#111111",
    "text_secondary": "#666666",
    "accent": "#FF2C55"
  },
  "corner_radius": 12,
  "assets": {}
}
```

主题字段可以扩展，但旧字段不要改名；客户端解析时对缺失字段用默认值，不能因为少一个字段就崩。

### config.json

```json
{
  "announcement": "",
  "maintenance": false,
  "feature_flags": {}
}
```

## 客户端实现要求

### 通用

- 用 `NSURLSession` 异步请求，超时 10 秒，失败重试最多 2 次；绝不能阻塞主线程，绝不能因为联网失败让抖音闪退或卡住。
- 启动后延迟几秒再检查更新，并做节流（例如 6 小时内不重复自动检查，手动点“检查更新”不受限）。
- 所有 JSON 都要容错解析：字段缺失、类型不对、服务器返回非 200 时，安静放弃本次检查，用本地缓存。
- 下载文件必须校验 `sha256`（CommonCrypto），校验不过就删掉文件、不应用，并保留旧版本。
- 本地缓存目录放在宿主沙盒内，例如 `Library/Application Support/DYStudio/` 下分 `Themes/`、`Packages/`、`Cache/`，目录不存在就创建。

### 插件更新下发

1. 读 `manifest.json`（或 `version.json`），比较 `version` + `build` 与当前插件版本。
2. 有新版且 `download_url` 非空时，弹窗提示更新内容（`notes`）；`force_update` 为 true 时不给“以后再说”。
3. 下载更新包到本地，显示进度，校验 sha256 和 `size`。
4. **注意**：已加载进抖音进程的 dylib 不能在运行中直接替换。下载完成后提示用户重启/重新注入后生效，不要试图进程内热替换插件本体。

### 主题模板热更新

1. 读 `themes/index.json`，展示主题列表（名称、版本、预览图）。
2. 用户选主题后：有 `package_url` 就下载主题包 zip 并解压，没有就直接下载 `theme_url` 的 theme.json。
3. 校验 sha256（非空时）、校验 theme.json 结构合法后，存入本地主题目录并立即应用，通知相关 UI 刷新，**不需要重启抖音**。
4. 应用失败自动回滚到上一个可用主题；本地至少保留默认主题，断网时也能用。
5. 主题版本号变化时才重新下载，相同版本用缓存。

### 远程配置

- 读 `config.json`：`announcement` 非空时按约定展示公告；`maintenance` 为 true 时提示维护；`feature_flags` 用于远程开关功能，本地要有默认值。

## 交付方式

GPT 改完代码后：

1. 把改动提交到 DYStudio 仓库（或把改好的文件/ diff 给用户转交 Muse）。
2. 在 `RESULT.md` 写清：改了哪些文件、新增了哪些类、怎么测试的、哪些还没测（尤其是真机和 ATS）。
3. Muse 收到后检查代码、编译验证；有新版插件包或主题包时，Muse 上传到服务器并更新 JSON 的版本号与 sha256。

## 服务器现状（Muse 维护，GPT 不用管）

- 天火云服务器，nginx 静态下发，端口 26038，与闲鱼后台 8096 分开，互不影响。
- JSON 不缓存（改完立即生效），zip/dylib/deb/图片缓存 7 天，所以更新包和主题包文件名要带版本号，不要同名覆盖。
- 带宽 10M（约 1.25MB/秒共享），适合小包和少量用户；包做得越小越好。

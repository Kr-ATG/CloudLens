# CloudLens 云镜

> 让 Windows 资源管理器显示 Google Drive 的**真实容量**（5 TB），而不是本地磁盘的 475 GB。

仓库地址：<https://github.com/Kr-ATG/CloudLens>

CloudLens 是一个 **Flutter + Rust** 的 Windows 桌面应用：Rust 引擎直连 Google Drive API 读取真实配额，并通过 **WinFsp** 把云盘挂载成本地盘；Flutter 负责仪表盘、文件管理、传输队列和设置界面。

## 下载安装

| 版本 | 文件 | 说明 |
| --- | --- | --- |
| **安装版（推荐）** | `CloudLens-Setup-1.0.1.exe` | 无边框极简界面：图标 + 安装位置 + 一个「安装」按钮，没有向导页；系统缺少 WinFsp 虚拟盘驱动时会自动装好，带开始菜单快捷方式与卸载项 |
| **便携版** | `CloudLens-portable.zip` | 解压即用，不写注册表；挂载前需手动安装包内 `installers\WinFsp-2.1.25156.msi` |

到 [Releases](https://github.com/Kr-ATG/CloudLens/releases/latest) 下载最新版本。系统要求：Windows 10/11 x64。

![CloudLens 仪表盘](docs/screenshot-dashboard.png)

## 为什么需要它

Google Drive for desktop 在资源管理器里创建的 `G:` 是虚拟盘，它不会向 Windows 上报 Google 账号的云空间配额，而是显示承载缓存的本地磁盘容量。所以你的 5 TB 套餐在「此电脑」里会显示成 475 GB。

CloudLens 自己实现 `GetVolumeInfo`，把 Google Drive API 返回的 `storageQuota.limit` / `usage` 上报给 Windows——于是资源管理器里的容量条会显示真实的 5 TB。

## 功能

- **真实配额仪表盘**：总容量、已用、可用、回收站占用、使用率环图，支持自动刷新。
- **WinFsp 虚拟盘**：选择盘符（X: / Y: / Z: …）挂载，资源管理器显示真实总容量与剩余空间；支持浏览目录、打开/复制文件，按需流式读取。
- **文件管理**：目录浏览、面包屑、全盘搜索、新建文件夹、重命名、移到回收站、在网页打开、上传/下载。
- **传输中心**：上传/下载队列、实时进度、速度、失败原因；上传使用 Google 可续传接口。
- **多账号**：保存多个 Google 账号，随时切换。
- **安全存储**：OAuth 令牌存入 Windows 凭据管理器（Credential Manager），不落明文。
- **演示模式**：内置 `demo@cloudlens.local` 账号，无需 Google 登录即可体验 5 TB 仪表盘、文件列表和虚拟盘。

## 界面

| 黑色主题 | 白色主题 |
| --- | --- |
| ![黑色主题](docs/screenshot-dashboard.png) | ![白色主题](docs/screenshot-dashboard-light.png) |

> 无系统标题栏，最小化 / 最大化 / 关闭按钮内嵌在界面右上角；默认跟随 Windows 系统主题，可在设置中切换黑色 / 白色 / 跟随系统。

## 架构

```
┌─────────────────────────────┐
│ Flutter (Windows)           │
│  Dashboard / Files / Mount  │
│  http://127.0.0.1:47653     │
└─────────────┬───────────────┘
              │ JSON REST（本机回环）
┌─────────────▼───────────────┐
│ Rust 引擎（cloudlens-engine）│
│  · Google OAuth 2.0 + PKCE  │
│  · Drive API v3 客户端       │
│  · 配额 / 文件 / 上传下载     │
│  · WinFsp 文件系统（DriveFs）│
└─────────────┬───────────────┘
              │
        Google Drive API
```

- 前端：Flutter 3.50 / Material 3，纯 Dart UI。
- 后端：Rust 2024 edition，`axum` HTTP 服务、`reqwest` Google API、`winfsp` 文件系统。
- 进程模型：Flutter 启动 `cloudlens-engine.exe` 作为 sidecar（控制台窗口在 release 构建中隐藏），通过 `%APPDATA%\CloudLens\engine.port` 发现端口。
- 数据目录：`%APPDATA%\CloudLens\`（设置、日志、端口文件）。令牌在 Windows 凭据管理器，服务名 `CloudLens`。

## 环境要求

| 组件 | 版本 / 说明 |
| --- | --- |
| Windows | Windows 10/11 x64 |
| Flutter | 3.50+（Dart 3.14+） |
| Rust | stable，`x86_64-pc-windows-msvc` |
| Visual Studio Build Tools | 2022，勾选「使用 C++ 的桌面开发」 |
| LLVM | 任意较新版本（`winfsp-sys` 的 bindgen 需要 `libclang.dll`） |
| WinFsp | **2.1.x**（挂载功能需要；安装版会自动安装，源码构建时从 `installers\` 的官方 MSI 解包 DLL） |
| Inno Setup | 6.x（可选，用于生成 `CloudLens-Setup-*.exe` 安装程序） |

本机已验证的工具链版本：Flutter 3.50.1、Rust 1.100.1、VS Build Tools 17.14、LLVM 23.1、WinFsp 2.1.25156。

## 构建

```powershell
# 1. 安装依赖（如未安装）
winget install Rustlang.Rustup
winget install LLVM.LLVM
winget install Microsoft.VisualStudio.2022.BuildTools --override "--wait --quiet --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended"
# WinFsp 2.1：https://github.com/winfsp/winfsp/releases/tag/v2.1

# 2. 一键构建
powershell -ExecutionPolicy Bypass -File scripts\build.ps1
```

产物：

- `dist\CloudLens\`：可直接运行的便携目录（`cloudlens.exe` + `cloudlens-engine.exe` + `winfsp-x64.dll` + 离线 WinFsp 安装包）
- `dist\CloudLens-portable.zip`：便携压缩包
- `dist\CloudLens-Setup-1.0.1.exe`：单文件安装程序（外壳由 Rust 编译，内嵌 Inno 静默安装包；需要 Inno Setup 6 + Rust）

安装程序分两层：`scripts/installer.iss` 负责真正的文件复制、快捷方式、卸载项与 WinFsp 安装，`installer/`（Rust）只负责那个无边框的极简界面，运行时把内层包解到临时目录并用 `/VERYSILENT` 调用。

没有安装 Inno Setup 时可以只构建便携版：

```powershell
powershell -ExecutionPolicy Bypass -File scripts\build.ps1 -SkipInstaller
```

开发调试：

```powershell
powershell -ExecutionPolicy Bypass -File scripts\dev.ps1
```

## 首次配置 OAuth（应用内教程）

![OAuth 配置教程](docs/screenshot-oauth-setup.png)

首次运行会进入「配置 Google OAuth」页面：6 个步骤、每步都有按钮直接打开对应的 Google Cloud 页面，无需自己找入口。

1. 创建 Google Cloud 项目。
2. 启用 Google Drive API。
3. 配置 OAuth 同意屏幕（External）。
4. 把你登录用的 Google 邮箱加入「测试用户」。
5. 创建「桌面应用」类型的 OAuth 客户端。
6. 下载 `client_secret.json`，回到 CloudLens 点「选择 client_secret.json 并导入」。

导入后回到登录页点「登录 Google 账号」，Google 授权完成会自动读取账号信息和真实 5 TB 配额。之后登录都是一键弹窗。

> CloudLens 不内置任何公共 OAuth 客户端，所有请求都使用你自己的 OAuth 客户端配额，不会遇到公共池的 403 rateLimitExceeded。

## 使用

1. 登录后仪表盘会显示真实的 5 TB 总容量和已用空间。
2. 进入「挂载」页，选择一个空闲盘符（默认 X:，避开官方客户端的 G:），点「挂载到 X:」。
3. 打开「此电脑」，X: 的容量条会显示 5 TB；可以浏览文件夹、打开/复制文件。
4. 上传/下载/删除等写操作在「文件」页完成（当前虚拟盘为只读）。

## 目录结构

```
CloudLens/
├── app/                         # Flutter Windows 应用
│   ├── lib/
│   │   ├── main.dart
│   │   ├── api.dart             # 引擎 REST 客户端与模型
│   │   ├── app_state.dart       # 全局状态（Provider）
│   │   ├── engine_manager.dart  # sidecar 启动与端口发现
│   │   └── pages/               # 概览/文件/传输/挂载/设置/引导
│   └── windows/
├── engine/                      # Rust 引擎
│   ├── src/
│   │   ├── main.rs              # 本地 HTTP 服务入口
│   │   ├── api.rs               # REST 路由
│   │   ├── auth.rs              # Google OAuth PKCE + 令牌存储
│   │   ├── google.rs            # Drive API 客户端（配额/文件/上传下载）
│   │   ├── mount/               # WinFsp 虚拟盘
│   │   ├── transfers.rs         # 传输队列
│   │   └── config.rs            # 设置与数据目录
│   └── examples/mount_probe.rs  # WinFsp 最小挂载验证程序
├── scripts/build.ps1            # 一键构建 + 打包 + 生成安装程序
├── scripts/dev.ps1              # 开发模式
├── scripts/installer.iss        # 内层安装包脚本（Inno Setup，由外壳静默调用）
├── scripts/installer/           # 旧版向导插图（保留备用）
├── scripts/lang/                # 安装向导简体中文语言文件
├── installer/                   # 安装器外壳（Rust + 自绘无边框界面）
├── installers/                  # 第三方离线安装包（WinFsp 官方 MSI）
└── docs/
```

## 引擎 API（本机回环）

| 方法 | 路径 | 作用 |
| --- | --- | --- |
| GET | `/api/health` | 健康检查、WinFsp 检测 |
| GET/PUT | `/api/settings` | 读写设置 |
| GET | `/api/accounts` | 账号列表 |
| POST | `/api/auth/start` | 启动 OAuth，返回授权 URL |
| GET | `/api/auth/status` | 查询授权状态 |
| GET | `/api/quota` | 真实配额 |
| GET | `/api/files` | 文件列表/搜索 |
| POST | `/api/files/folder` | 新建文件夹 |
| POST | `/api/files/{id}/rename` | 重命名 |
| POST | `/api/files/{id}/trash` | 移到回收站 |
| POST | `/api/transfers/upload` | 上传本地文件 |
| POST | `/api/transfers/download` | 下载云端文件 |
| GET | `/api/transfers` | 传输列表 |
| GET | `/api/mount` | 挂载状态 |
| POST | `/api/mount/start` | 挂载虚拟盘 |
| POST | `/api/mount/stop` | 停止挂载 |

## OAuth 常见问题

- **403 access_denied / “CloudLens 尚未完成 Google 验证流程”**：OAuth 同意屏幕仍在 Testing，且当前登录的 Google 账号不在测试用户里。打开 [Google Auth Platform → 受众](https://console.cloud.google.com/auth/audience)，在「测试用户」中加入你登录用的邮箱并保存；或点「发布应用」切换到生产模式。是开发者不会自动获得测试资格。
- **redirect_uri_mismatch**：创建 OAuth 客户端时应用类型必须选「桌面应用」，不能选「Web 应用」。
- **导入后仍然弹出登录页**：这是正常的。导入只是替换 OAuth 应用，Google 仍要求你授权一次；授权后才会自动获取配额。
- **测试模式 7 天过期**：测试模式的 refresh token 通常 7 天后过期；长期使用建议发布为「生产」。

## 已知限制

- **虚拟盘为只读**：浏览、打开、复制可用；写入请走「文件」页。后续可扩展写挂载（需要实现 `create`/`write`/`cleanup` 与分块上传）。
- Google Docs/Sheets/Slides 是云端原生格式，`alt=media` 不能直接读取二进制；下载这类文件会失败，需用「在网页打开」。
- WinFsp 只支持 Windows；Linux/macOS 可复用 Rust 引擎的 Google API 部分，但挂载层需换 FUSE。
- 演示模式的数据是内置假数据，不会访问 Google。

## 安全说明

- CloudLens 不内置任何公共 OAuth 客户端；OAuth 客户端配置由用户在本地创建并导入。
- 真正的 OAuth access/refresh token 存在 Windows 凭据管理器（服务名 `CloudLens`）。
- 应用只监听 `127.0.0.1`，不开放局域网端口。
- 代码中不包含 GitHub / OpenAI / AWS token、私钥、用户密码等敏感凭据；构建产物也不包含个人信息。
- `client_secret.json` 只是 OAuth 应用标识，不是你的 Google 账号密码；请只在本地使用，不要上传到公开仓库。

## 第三方组件

- **WinFsp 2.1.25156**（GPLv3 + FLOSS 例外）：Windows 文件系统代理驱动，提供虚拟盘能力。安装包内附带的是官方未修改的 MSI，只在系统缺少驱动时安装；源码与许可见 <https://github.com/winfsp/winfsp>、<https://winfsp.dev/>。
- **Inno Setup 6**：只在构建阶段用于生成安装程序，不随产物分发。
- **安装向导简体中文语言文件**：来自 [kira-96/Inno-Setup-Chinese-Simplified-Translation](https://github.com/kira-96/Inno-Setup-Chinese-Simplified-Translation)，放在 `scripts/lang/`。

## License

MIT（`winfsp` crate 为 GPL-3.0，动态链接 WinFsp 时请遵守其许可）。

# CloudLens 云镜

> 让 Windows 资源管理器显示 Google Drive 的**真实容量**（5 TB），并直接编辑云端 Office 文档。

仓库地址：<https://github.com/Kr-ATG/CloudLens>

CloudLens 是一个 **Flutter + Rust** 的 Windows 桌面应用：Rust 引擎直连 Google Drive API 读取真实配额，并通过 **WinFsp** 把云盘挂载成本地盘；Flutter 负责仪表盘、文件管理、传输队列和设置界面。1.1 起内置 **Word / Excel / PPT 编辑器**、**Windows 右键菜单**和**本地文件夹自动同步**；1.2 增加 **MSIX 安装包**、**Win11 新版右键菜单**、**自绘托盘菜单**、**上传完成桌面通知**与自动刷新；1.2.3 起文档默认用内嵌 **WebView2** 打开 **Google 官方编辑器（含 Gemini）**。

## 下载安装

| 版本 | 文件 | 说明 |
| --- | --- | --- |
| **MSIX（推荐）** | `CloudLens-1.2.3.msix` + `CloudLens-Sync-1.2.3.msix` | Windows 11 22H2+：两个包分别提供「上传到」和「设置为自动同步」两个新版菜单条目；`install-msix.ps1` 会一次装好两个包并导入自签名证书 |
| **安装版** | `CloudLens-Setup-1.2.3.exe` | 无边框极简安装器；系统缺少 WinFsp 驱动时自动安装；右键菜单在 Win11 的「显示更多选项」里 |
| **便携版** | `CloudLens-portable.zip` | 解压即用，不写注册表；挂载前需手动安装包内 `installers\WinFsp-2.1.25156.msi` |

到 [Releases](https://github.com/Kr-ATG/CloudLens/releases/latest) 下载最新版本。系统要求：Windows 10/11 x64（新版右键菜单需要 Windows 11 22H2+）。

![CloudLens 仪表盘](docs/screenshot-dashboard.png)

## 为什么需要它

Google Drive for desktop 在资源管理器里创建的 `G:` 是虚拟盘，它不会向 Windows 上报 Google 账号的云空间配额，而是显示承载缓存的本地磁盘容量。所以你的 5 TB 套餐在「此电脑」里会显示成 475 GB。

CloudLens 自己实现 `GetVolumeInfo`，把 Google Drive API 返回的 `storageQuota.limit` / `usage` 上报给 Windows——于是资源管理器里的容量条会显示真实的 5 TB。

## 功能

- **真实配额仪表盘**：总容量、已用、可用、回收站占用、使用率环图，支持自动刷新。
- **WinFsp 虚拟盘**：选择盘符（X: / Y: / Z: …）挂载，资源管理器显示真实总容量与剩余空间；支持浏览目录、打开/复制文件，按需流式读取。
- **文件管理**：目录浏览、面包屑、全盘搜索、新建文件夹、重命名、移到回收站、在网页打开、上传/下载、上传整个文件夹。
- **文档编辑（新）**：默认用 Google 官方编辑器（见下）；本地 Office 文件也可以用内置 Word / Excel / PPT 编辑器离线编辑 `.docx` / `.xlsx` / `.pptx`：
  - Word：标题 / 正文 / 列表 / 引用 / 表格，加粗、斜体、下划线、字号、颜色、对齐；
  - Excel：单元格编辑、公式栏、多工作表（新建 / 重命名 / 复制 / 删除）、行列增删、列宽；
  - PPT：幻灯片列表、16:9 预览、文本框编辑、项目符号与缩进、复制 / 删除 / 上下移动幻灯片。
- **Windows 右键菜单（新）**：两个独立动词——**「上传到 CloudLens 云盘」** 和 **「设置为自动同步」**（把所在文件夹设为自动同步目录），点了直接执行，没有二级自绘面板。
  - 安装版 / 便携版：两个动词都注册在 HKCU，Win11 的「显示更多选项」（`Shift + 右键`）里直接显示两条；
  - **MSIX 版**：Windows 11 新版菜单一个应用只允许一个顶级条目，所以拆成两个包——主包负责「上传到 CloudLens 云盘」，`CloudLens-Sync` 扩展包负责「设置为自动同步」。`install-msix.ps1` 会同时安装两个包，新版菜单里就是两个顶级条目。
- **Google 官方编辑器（新）**：文档页默认新建 **Google 文档 / 表格 / 演示文稿**，用内嵌 **WebView2** 打开 `docs.google.com` 官方编辑器，自带 **Gemini AI**；文件页双击 Google 原生文档也会在应用内打开。首次使用需在编辑器里登录一次 Google（与 CloudLens 的 OAuth 是两套会话）；Office 文件可以「用 Google 文档打开（转换）」。
- **托盘与自绘菜单（新）**：引擎常驻托盘图标；右键托盘弹出**自绘深色圆角菜单**（显示 / 隐藏、打开文档、传输中心、立即同步、退出），支持鼠标悬停、方向键 + 回车、Esc 关闭。点窗口关闭按钮默认隐藏到托盘，从托盘菜单真正退出。
- **上传完成通知（新）**：上传结束（成功或失败）时在右下角弹出**自绘通知小窗**（非系统 Toast），显示文件名、大小与状态，点击回到主界面；可单独开关通知与提示音。
- **自动刷新（新）**：文件列表在传输完成、切回「文件」页或每隔几秒自动静默刷新，不再需要手动点刷新按钮；传输页也实时更新。
- **自动同步（新）**：指定一个本地文件夹（默认 `%USERPROFILE%\CloudLens`），引擎按设定的间隔扫描，新增或修改的文件自动镜像上传到云端同名文件夹；文档保存时也会自动同步回 Google Drive。概览页有「自动同步」卡片（状态 + 开关 + 设置入口），托盘菜单也可以一键开启/关闭。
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
┌──────────────────────────────────────┐
│ Flutter (Windows)                    │
│  Dashboard / Files / Docs / Transfers│
│  http://127.0.0.1:47653              │
└─────────────┬────────────────────────┘
              │ JSON REST（本机回环）
┌─────────────▼────────────────────────┐
│ Rust 引擎（cloudlens-engine）         │
│  · Google OAuth 2.0 + PKCE           │
│  · Drive API v3 客户端                │
│  · 配额 / 文件 / 上传下载              │
│  · Office 读写（docx/xlsx/pptx）       │
│  · 自动同步（本地 → 云端镜像）          │
│  · 右键菜单注册 / 命令行入口            │
│  · WinFsp 文件系统（DriveFs）          │
└─────────────┬────────────────────────┘
              │
        Google Drive API
```

- 前端：Flutter 3.50 / Material 3，纯 Dart UI。
- 后端：Rust 2024 edition，`axum` HTTP 服务、`reqwest` Google API、`winfsp` 文件系统。
- 文档：Rust 侧直接读写 OOXML zip 包（`zip` + `quick-xml`），只重写被编辑的 XML 部件，保留样式表、主题、母版和图片。
- 进程模型：Flutter 启动 `cloudlens-engine.exe` 作为 sidecar（控制台窗口在 release 构建中隐藏），通过 `%APPDATA%\CloudLens\engine.port` 发现端口；右键菜单直接调用 `cloudlens-engine.exe --shell-open/--shell-upload/--shell-sync`。
- 数据目录：`%APPDATA%\CloudLens\`（设置、日志、端口文件、文档缓存、同步记录）。令牌在 Windows 凭据管理器，服务名 `CloudLens`。
- 本地工作区：`%USERPROFILE%\CloudLens`（默认同步目录），新建文档保存在 `%USERPROFILE%\CloudLens\文档`。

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
- `dist\CloudLens-Setup-1.2.3.exe`：单文件安装程序（外壳由 Rust 编译，内嵌 Inno 静默安装包；需要 Inno Setup 6 + Rust）
- `dist\CloudLens-1.2.3.msix`：MSIX 安装包（自签名，配套 `.cer` 与 `install-msix.ps1`）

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
5. 进入「文档」页新建 Google 文档 / 表格 / 演示文稿，首次在编辑器里登录 Google；也可以打开本地 Office 文件用内置编辑器离线编辑。
6. 右键文件 / 文件夹：「上传到 CloudLens 云盘」直接上传；「设置为自动同步」把所在文件夹设为自动同步目录（MSIX 新版菜单里是「上传到」，自动同步在「显示更多选项」/ 托盘菜单）。
7. 到「设置 → 自动同步到云盘」选择本地文件夹并开启，CloudLens 会按间隔把新增/修改的文件镜像上传到云端。
8. 关闭窗口会隐藏到托盘；右键托盘图标打开自绘菜单，可显示主界面、打开文档、查看传输、立即同步或退出。
9. 上传完成时右下角会弹出通知并播放提示音，可在「设置 → 通用」里单独关闭。

> Windows 11 的新版右键菜单只接受带 MSIX 包标识的应用扩展。CloudLens 的 MSIX 版通过清单注册 `IExplorerCommand`，所以菜单项直接出现在新版菜单里；安装版 / 便携版没有包标识，菜单项会出现在「显示更多选项」里（`Shift + 右键` 可直接展开）——这是系统限制，WinRAR / 7-Zip 等桌面程序同样如此。

## 目录结构

```
CloudLens/
├── app/                         # Flutter Windows 应用
│   ├── lib/
│   │   ├── main.dart
│   │   ├── api.dart             # 引擎 REST 客户端与模型
│   │   ├── app_state.dart       # 全局状态（Provider）
│   │   ├── engine_manager.dart  # sidecar 启动与端口发现
│   │   ├── models/office.dart   # Word / Excel / PPT 数据模型
│   │   ├── pages/               # 概览/文件/文档/传输/挂载/设置/引导/编辑器
│   │   └── widgets/             # 通用组件 + Word/Excel/PPT 编辑器
│   └── windows/
├── engine/                      # Rust 引擎
│   ├── src/
│   │   ├── main.rs              # 本地 HTTP 服务入口 + 右键菜单命令行入口
│   │   ├── api.rs               # REST 路由
│   │   ├── auth.rs              # Google OAuth PKCE + 令牌存储
│   │   ├── google.rs            # Drive API 客户端（配额/文件/上传下载）
│   │   ├── office/              # OOXML 读写（docx / xlsx / pptx）
│   │   ├── sync.rs              # 本地 → 云端自动同步
│   │   ├── shell.rs             # Windows 右键菜单注册 / 待处理队列
│   │   ├── tray.rs              # 托盘图标 / 动作队列
│   │   ├── tray_menu.rs         # 自绘托盘右键菜单
│   │   ├── notify.rs            # 自绘上传完成通知 + 提示音
│   │   ├── mount/               # WinFsp 虚拟盘
│   │   ├── transfers.rs         # 传输队列
│   │   └── config.rs            # 设置与数据目录
│   ├── assets/templates/        # 新建文档使用的空白 Office 模板
│   └── examples/                # mount_probe / office_probe 自检程序
├── shell_ext/                   # Win11 新版右键菜单 COM 扩展（C++）
├── msix/                        # MSIX 清单与磁贴图标
├── scripts/build.ps1            # 一键构建 + 打包 + 生成安装程序
├── scripts/build-msix.ps1       # 生成签名 MSIX + 安装脚本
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
| GET/PUT | `/api/settings` | 读写设置（含自动同步配置） |
| GET | `/api/accounts` | 账号列表 |
| POST | `/api/auth/start` | 启动 OAuth，返回授权 URL |
| GET | `/api/auth/status` | 查询授权状态 |
| GET | `/api/quota` | 真实配额 |
| GET | `/api/files` | 文件列表/搜索 |
| POST | `/api/files/folder` | 新建文件夹 |
| POST | `/api/files/{id}/rename` | 重命名 |
| POST | `/api/files/{id}/trash` | 移到回收站 |
| POST | `/api/transfers/upload` | 上传本地文件 |
| POST | `/api/transfers/upload-tree` | 递归上传文件夹 |
| POST | `/api/transfers/download` | 下载云端文件 |
| GET | `/api/transfers` | 传输列表 |
| GET | `/api/mount` | 挂载状态 |
| POST | `/api/mount/start` | 挂载虚拟盘 |
| POST | `/api/mount/stop` | 停止挂载 |
| POST | `/api/office/open` | 打开本地 / 云端 Office 文档 |
| POST | `/api/office/create` | 新建文档（可选上传） |
| POST | `/api/office/save` | 保存文档（可选上传回云盘） |
| GET | `/api/office/recent` | 最近打开的文档 |
| GET | `/api/office/local` | 本地文档目录列表 |
| POST | `/api/office/slides/add` | 新增幻灯片 |
| POST | `/api/office/slides/delete` | 删除幻灯片 |
| POST | `/api/office/slides/move` | 调整幻灯片顺序 |
| GET | `/api/sync/status` | 自动同步状态 |
| POST | `/api/sync/run` | 立即同步 |
| POST | `/api/sync/reset` | 清空同步记录 |
| GET | `/api/tray/poll` | 托盘菜单触发的动作（打开文档 / 传输中心 / 退出） |
| GET | `/api/shell/status` | 右键菜单与待处理队列状态 |
| POST | `/api/shell/menu` | 安装 / 卸载右键菜单 |
| POST | `/api/shell/set-sync` | 把指定路径所在文件夹设为自动同步目录 |
| POST | `/api/google/create` | 新建 Google 原生文档 / 表格 / 演示文稿 |
| POST | `/api/google/convert` | 把云端或本地 Office 文件转换成 Google 原生格式 |
| POST | `/api/shell/upload` | 右键上传入口 |
| POST | `/api/shell/open` | 右键打开入口 |
| GET | `/api/shell/pending` | 应用未运行时积累的请求 |
| POST | `/api/shell/ack` | 确认已处理 |

## OAuth 常见问题

- **403 access_denied / “CloudLens 尚未完成 Google 验证流程”**：OAuth 同意屏幕仍在 Testing，且当前登录的 Google 账号不在测试用户里。打开 [Google Auth Platform → 受众](https://console.cloud.google.com/auth/audience)，在「测试用户」中加入你登录用的邮箱并保存；或点「发布应用」切换到生产模式。是开发者不会自动获得测试资格。
- **redirect_uri_mismatch**：创建 OAuth 客户端时应用类型必须选「桌面应用」，不能选「Web 应用」。
- **导入后仍然弹出登录页**：这是正常的。导入只是替换 OAuth 应用，Google 仍要求你授权一次；授权后才会自动获取配额。
- **测试模式 7 天过期**：测试模式的 refresh token 通常 7 天后过期；长期使用建议发布为「生产」。

## 已知限制

- **虚拟盘为只读**：浏览、打开、复制可用；写入请走「文件」页。后续可扩展写挂载（需要实现 `create`/`write`/`cleanup` 与分块上传）。
- **Office 编辑是轻量级的**：只覆盖常用排版，不追求和 Office 100% 一致。
  - Word：段落级格式（标题 / 列表 / 对齐 / 加粗等），编辑已有段落的文字时，段内混合的局部格式会合并成第一个 run 的格式；不支持图片、页眉页脚、脚注。
  - Excel：值、公式、工作表、列宽、合并单元格会保留；不支持图表、透视表、条件格式的可视化编辑（这些对象仍原样保存在文件里）。
  - PPT：只编辑文本框内容与段落层级，新增幻灯片通过复制现有页实现；不支持插入图片、形状、动画。
- **右键菜单**：
  - MSIX 版带包标识，菜单项直接出现在 Windows 11 新版菜单里（需要 Windows 11 22H2+）；
  - 安装版 / 便携版没有包标识，菜单项在「显示更多选项」里，这是 Windows 的系统限制；
  - Explorer 原生菜单的**外观由系统绘制**，第三方无法改；CloudLens 自己的 UI 体现在托盘菜单、上传通知和编辑器里。
- **MSIX 使用自签名证书**：仓库不包含代码签名证书。`build-msix.ps1` 会在本机生成 `CN=CloudLens` 自签名证书并签名；安装时需要运行 `install-msix.ps1` 把证书导入「受信任人」（管理员）。正式分发请换成受信任的代码签名证书。
- **MSIX 不能安装驱动**：WinFsp 是内核驱动，仍需单独安装（安装版会自动装；MSIX / 便携版需要手动运行包内 `installers\WinFsp-2.1.25156.msi`）。未安装时仪表盘、文档、同步、右键菜单都可用，只有「挂载虚拟盘」不可用。
- Google Docs/Sheets/Slides 是云端原生格式，`alt=media` 不能直接读取二进制；现在会在内嵌 WebView2 的官方编辑器里打开，下载这类文件仍然不可用。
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
- **Windows SDK**（`makeappx.exe` / `signtool.exe`）与 **MSVC**：只在构建 MSIX 和右键菜单扩展时使用。
- **安装向导简体中文语言文件**：来自 [kira-96/Inno-Setup-Chinese-Simplified-Translation](https://github.com/kira-96/Inno-Setup-Chinese-Simplified-Translation)，放在 `scripts/lang/`。
- Rust crates：`zip`（OOXML 包读写）、`quick-xml`（XML 解析）、`winreg`（右键菜单注册）。空白 Office 模板由 python-docx / openpyxl / python-pptx 生成后内嵌到引擎里。

## License

MIT（`winfsp` crate 为 GPL-3.0，动态链接 WinFsp 时请遵守其许可）。

# Microsoft Store 上架步骤

CloudLens 云镜改为通过 **Microsoft Store** 分发：个人开发者注册免费，Store 负责签名和分发，用户安装时不会看到“证书不受信任”，Release 里也只需要一个 MSIX。

## 已经准备好的东西

| 文件 | 作用 |
| --- | --- |
| `msix/AppxManifest.Store.xml` | Store 版清单，Identity / Publisher / PublisherDisplayName / DisplayName 用占位符，由构建脚本替换 |
| `scripts/build-store-msix.ps1` | 用 Partner Center 身份构建 `CloudLens-Store-<版本>.msix`；自动加 `store.marker`、排除 WinFsp MSI、用同 Subject 的本地开发证书签名（Store 会重新签名） |
| `PRIVACY.md` | Store 要求的隐私政策 |
| 应用内 Store 适配 | Store 版隐藏「一键安装 WinFsp」，改为引导到 winfsp.dev；`/api/winfsp/install` 在 Store 版直接拒绝 |

> **WinFsp 说明**：Microsoft Store 不允许应用自带或自动安装内核驱动。Store 版**不包含** WinFsp 的 MSI，挂载虚拟盘需要用户自己从 <https://winfsp.dev/rel/> 安装 WinFsp；文件管理、上传下载、Google 官方编辑器、右键菜单、自动同步都不受影响。

## 第 1 步：注册 Microsoft Store 个人开发者

1. 打开 <https://partner.microsoft.com/dashboard>，用 Microsoft 账号登录。
2. 选择 **Individual developer（个人开发者）**，当前注册**免费**（$19 费用已免除）。
3. 按提示完成身份验证（政府证件 + 自拍）。
4. 进入 **Apps and games** → **New product** → **MSIX or EXE app**。

## 第 2 步：预留应用名称并拿到身份

1. 预留名称：`CloudLens 云镜`（如果被占用，用 `CloudLens` 或 `CloudLens 云镜 - Google Drive`）。
2. 打开产品的 **Product identity / 产品身份** 页面，记下三个值：
   - **Package/Identity/Name**（形如 `12345KrATG.CloudLens`）
   - **Package/Identity/Publisher**（形如 `CN=01234567-89ab-cdef-0123-456789abcdef`）
   - **Package/Properties/PublisherDisplayName**（你的开发者显示名）
3. 清单里的 DisplayName 必须和预留的名称一致（脚本的 `-DisplayName` 参数）。

## 第 3 步：构建 Store 包

在仓库根目录运行（把三个值换成 Partner Center 的）：

```powershell
powershell -ExecutionPolicy Bypass -File scripts\build-store-msix.ps1 `
  -IdentityName "12345KrATG.CloudLens" `
  -Publisher "CN=01234567-89ab-cdef-0123-456789abcdef" `
  -PublisherDisplayName "Kr-ATG" `
  -DisplayName "CloudLens 云镜"
```

产物：`dist\CloudLens-Store-<版本>.msix`。这个包：
- 不含 `installers\WinFsp-*.msi`；
- 含 `store.marker`，应用会显示「Microsoft Store 版请手动安装 WinFsp」；
- 用与 Publisher 同 Subject 的本地开发证书签名，**仅用于本机测试/上传**；提交后 Store 会重新签名。

## 第 4 步：在 Partner Center 提交

1. **Packages**：上传 `dist\CloudLens-Store-<版本>.msix`，等待验证通过。
2. **Properties**：
   - Category：Productivity
   - Privacy policy：`https://github.com/Kr-ATG/CloudLens/blob/main/PRIVACY.md`
   - Support contact：你的邮箱或 GitHub Issues
   - System requirements：Windows 10 19041+ / Windows 11；x64
3. **Age ratings**：填写问卷（无暴力/成人内容，预计 3+）。
4. **Store listing**：
   - 描述用下面的中英文文案；
   - 截图至少 1 张，建议 4 张，**1366×768 或 1920×1080 的 PNG**；
   - 应用图标使用包内 `Assets`（StoreLogo / Square150 / Square44）。
5. **Pricing**：Free。
6. **Notes for certification**：复制下面的英文说明（解释 WinFsp 不随包安装）。
7. 提交审核；通过后 Store 会签名并上架。

## 认证备注（英文，复制到 Notes for certification）

```
CloudLens is a Google Drive client for Windows. The app does NOT install, bundle, or deploy any kernel driver.

The optional "Mount virtual drive" feature requires WinFsp, a third-party kernel driver. In the Microsoft Store build, the app does not include the WinFsp installer and does not attempt to install it; it only shows a link to https://winfsp.dev/rel/ and explains that the user can install WinFsp manually if they want the virtual drive.

All other features work without WinFsp: Google Drive file browser, upload/download, Google Docs/Sheets/Slides official editor embedded via WebView2 (with Gemini), Windows Explorer context menu integration, and folder auto-sync.

The app uses Google OAuth 2.0 with a loopback redirect for the user's own Google account. No credentials are bundled.
```

## Store 文案（中文）

**短描述**

```
Google Drive 真实配额、官方 Google 文档编辑器（含 Gemini）、右键上传与自动同步。
```

**详细描述**

```
CloudLens 云镜把 Google Drive 带到 Windows 桌面：

• 真实容量：显示 Google 账号的真实总容量、已用和剩余空间，而不是本地缓存磁盘大小。
• 文件管理：浏览、搜索、上传、下载、新建文件夹、重命名、移到回收站。
• Google 官方编辑器：在「文件」页的「新建」菜单直接新建 Google 文档 / 表格 / 演示文稿，内嵌 WebView2 打开 docs.google.com 官方编辑器，自带 Gemini AI；文件页双击 Google 原生文档也能直接打开。
• Windows 右键菜单：一个「CloudLens 云镜」子菜单，包含「上传到 CloudLens 云盘」和「设置为自动同步」。
• 自动同步：指定本地文件夹，新增或修改的文件自动镜像上传到云端同名文件夹。
• 托盘与通知：关闭窗口隐藏到托盘，上传完成有桌面通知和提示音。

可选：安装 WinFsp 后可以把 Google Drive 挂载成本地盘（Store 版不包含 WinFsp 驱动安装包，需要从 winfsp.dev 手动安装）。
```

## Store 文案（English）

**Short description**

```
Real Google Drive quota, the official Google Docs editor with Gemini, Explorer upload and folder sync.
```

**Full description**

```
CloudLens brings Google Drive to your Windows desktop:

• Real quota: shows your Google account's actual total, used and free space instead of the local cache size.
• File manager: browse, search, upload, download, create folders, rename and trash files.
• Official Google editor: create Google Docs / Sheets / Slides and edit them in the embedded official editor (WebView2, with Gemini). Double-click Google-native files to open them in the app.
• Windows context menu: a "CloudLens" submenu with "Upload to CloudLens" and "Set as auto-sync folder".
• Auto-sync: pick a local folder and new or changed files are mirrored to the matching cloud folder.
• Tray and notifications: close to tray, desktop notification and chime when uploads finish.

Optional: install WinFsp to mount Google Drive as a local drive. The Store build does not include the WinFsp driver installer; install it manually from winfsp.dev if you want the virtual drive.
```

## 截图

Store 要求 **竖版** PNG：720×1080 或 1440×2160（横版 1920×1080 会被判「大小无效」），至少 1 张，建议 4 张。`store-assets/screenshots/portrait-*.png` 已按 1440×2160 生成（概览、文件、挂载、设置），截图使用内置演示账号，不含真实邮箱；重新生成脚本在 `_tmp/store-shots/make-portraits.ps1`。

## 常见审核问题

- **不要**在 Store 包里放 WinFsp MSI 或调用 `msiexec`；Store 版已经排除，API 也会拒绝。
- 清单的 `Identity Name / Publisher / PublisherDisplayName / DisplayName` 必须和 Partner Center 完全一致；不一致会在上传阶段被拒。
- Store 签名后包族名会变，本机测试前先卸载旧的自签名版本。
- Store 审核可能要求提供功能演示账号；演示模式 `demo@cloudlens.local` 可以在应用内使用，不需要真实 Google 账号即可查看界面。

# SignPath Foundation 申请与接入

CloudLens 云镜通过 **SignPath Foundation**（开源项目免费代码签名）申请受信任的 Authenticode 证书，签好的 MSIX 可以双击安装，不再需要导入自签名证书。

## 资格

| 要求 | CloudLens |
| --- | --- |
| 公开源码仓库 | ✅ <https://github.com/Kr-ATG/CloudLens> |
| OSI 认可的开源协议 | ✅ MIT（见仓库根目录 `LICENSE`） |
| 有已发布版本 | ✅ GitHub Releases |
| 隐私说明 | ✅ [PRIVACY.md](../PRIVACY.md) |
| 自动化构建 | ✅ `.github/workflows/build-msix.yml` |
| 无商业双许可 / 专有组件 | ✅ 纯开源依赖 |

## 申请步骤（只有仓库所有者能完成）

SignPath 的申请必须由仓库所有者用 GitHub 账号登录并接受条款，助手无法代替登录。下面每一步都已经准备好：

1. 用 GitHub 账号登录 <https://app.signpath.io>（首次会自动创建账号）。
2. 打开 <https://signpath.org/apply> 提交申请，表单内容可直接用下面的「申请文字」。
3. 安装 SignPath GitHub App：<https://github.com/apps/signpath>，授权仓库 `Kr-ATG/CloudLens`。
4. 等待人工审核（SignPath Foundation 会审核项目、构建和隐私；**不保证通过**）。
5. 审核通过后，在 SignPath 里创建：
   - **Project**：`CloudLens`
   - **Signing policy**：`release-signing`
   - **Artifact configuration**：把 `.signpath/artifact-configuration.xml` 的内容粘贴进去（或上传该文件）
6. 在 SignPath 生成 **API token**，然后在 GitHub 仓库的 Settings → Secrets and variables → Actions 添加：

   **Secret**
   - `SIGNPATH_API_TOKEN`

   **Variables**
   - `SIGNPATH_ENABLED` = `true`
   - `SIGNPATH_ORGANIZATION_ID` = SignPath 组织 ID
   - `SIGNPATH_PROJECT_SLUG` = `CloudLens`
   - `SIGNPATH_SIGNING_POLICY_SLUG` = `release-signing`
   - `SIGNPATH_ARTIFACT_CONFIG_SLUG` = artifact configuration 的 slug
   - `SIGNPATH_PUBLISHER` = SignPath 证书的 **Subject 原文**（审核通过后 SignPath 会给出；通常是 `CN=SignPath Foundation`）

7. 运行 GitHub Actions 的 **Build signed MSIX** workflow（或推送一个 `v*` tag）。签名后的 MSIX 会作为 artifact 产出。

> ⚠️ SignPath 证书的 Subject 必须与 MSIX 清单里的 `Identity Publisher` **完全一致**。工作流已经用 `SIGNPATH_PUBLISHER` 自动替换 Publisher；签名包的包族名（PFN）会变，旧的自签名版本需要先卸载一次。

## 申请文字（可直接粘贴到表单）

**Project name**

```
CloudLens
```

**Repository**

```
https://github.com/Kr-ATG/CloudLens
```

**License**

```
MIT
```

**Short description**

```
CloudLens is a Windows desktop client for Google Drive. It shows the real Google Drive quota through a WinFsp virtual drive, manages uploads/downloads, and embeds the official Google Docs/Sheets/Slides editor (with Gemini) through WebView2.
```

**Release / download page**

```
https://github.com/Kr-ATG/CloudLens/releases
```

**Privacy policy**

```
https://github.com/Kr-ATG/CloudLens/blob/main/PRIVACY.md
```

**Build instructions**

```
GitHub Actions workflow: .github/workflows/build-msix.yml
The workflow runs on windows-latest and executes:
  scripts/build.ps1 -SkipInstaller
  scripts/build-msix.ps1 -SkipAppBuild -NoSign
It produces a single MSIX package (CloudLens-<version>.msix); no EXE is distributed.
```

**What do you want to sign?**

```
The single MSIX installer package for CloudLens (CloudLens-<version>.msix). We only distribute the MSIX; there is no EXE installer. We want users to install it without manually trusting a self-signed certificate.
```

## 说明

- SignPath Foundation 的证书显示为 **SignPath Foundation**（不是 CloudLens）；这是免费签名的代价。
- 审核是人工的，可能被拒绝；如果被拒绝，只能改用 Microsoft Store（个人开发者免费注册，Store 签名）或 Azure Trusted Signing（约 $10/月）。
- 在 SignPath 审核通过前，仓库的 Release 仍然使用自签名证书 + `install-msix.ps1`。

# 隐私说明 / Privacy Policy

CloudLens 云镜是一个运行在用户 Windows 电脑上的本地应用。

- **Google 授权**：应用通过 Google OAuth 2.0 获取访问用户 Google Drive 的权限；OAuth 令牌只保存在本机 `%APPDATA%\CloudLens`，不会上传到 CloudLens 的任何服务器。
- **文件数据**：应用只访问用户在 Google Drive 中授权的文件，用于浏览、上传、下载、同步和在 Google 官方编辑器中打开；不会把文件内容发送到 Google 以外的第三方。
- **内嵌编辑器**：Google 文档编辑器通过 WebView2 直接访问 `docs.google.com`，登录态保存在本机 WebView2 数据目录，不经过 CloudLens 服务器。
- **遥测**：CloudLens 不收集、不上传任何使用统计、崩溃报告或诊断数据。
- **本地数据**：设置、令牌、缓存和日志都保存在本机；卸载应用后可手动删除 `%APPDATA%\CloudLens`。

如有隐私相关问题，请在 <https://github.com/Kr-ATG/CloudLens/issues> 提出。

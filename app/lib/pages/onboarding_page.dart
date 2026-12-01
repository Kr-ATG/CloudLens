import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'oauth_setup_page.dart';

class OnboardingPage extends StatelessWidget {
  const OnboardingPage({super.key});

  Future<void> _login(BuildContext context) async {
    final state = context.read<AppState>();
    try {
      await state.startLogin();
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _importClient(BuildContext context) async {
    final state = context.read<AppState>();
    try {
      final id = await state.importOAuthClientFromFile();
      if (id == null || !context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('OAuth 客户端已导入，正在重新登录…')));
      await state.startLogin();
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final busy = state.authBusy;
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: Theme.of(context).brightness == Brightness.dark
                ? [
                    AppPalette.darkBg,
                    const Color(0xFF1B1C21),
                    AppPalette.darkBg,
                  ]
                : [
                    AppPalette.lightBg,
                    const Color(0xFFEDEEF2),
                    AppPalette.lightBg,
                  ],
          ),
        ),
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(36, 54, 36, 36),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1080),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(flex: 11, child: _brandPanel(context)),
                    const SizedBox(width: 28),
                    Expanded(
                      flex: 10,
                      child: _loginPanel(context, state, busy),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _brandPanel(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(40),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: AppPalette.darkBrand,
        ),
        border: Border.all(color: Colors.white.withOpacity(0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            children: [
              _logo(46),
              const SizedBox(width: 14),
              const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'CloudLens',
                    style: TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                      letterSpacing: -0.5,
                    ),
                  ),
                  Text(
                    '云镜 · 看见真实的云盘容量',
                    style: TextStyle(fontSize: 13, color: Color(0xFFA1A1A1)),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 48),
          const Text(
            '你的 Google Drive\n应该显示 5 TB，而不是 475 GB。',
            style: TextStyle(
              fontSize: 31,
              height: 1.25,
              fontWeight: FontWeight.w600,
              color: Colors.white,
              letterSpacing: -0.6,
            ),
          ),
          const SizedBox(height: 18),
          const Text(
            'CloudLens 直连 Google Drive API 读取账号真实配额，并用 WinFsp 把云盘挂载成本地盘——资源管理器里的容量条终于和你的套餐一致。',
            style: TextStyle(
              fontSize: 14.5,
              height: 1.7,
              color: Color(0xFFB0B0B5),
            ),
          ),
          const SizedBox(height: 38),
          _feature(Icons.pie_chart_rounded, '真实配额仪表盘', '总容量、已用、回收站占用，一次看清'),
          _feature(
            Icons.storage_rounded,
            '挂载为本地磁盘',
            '资源管理器显示真实 5 TB，可像 U 盘一样浏览',
          ),
          _feature(Icons.swap_vert_rounded, '上传下载中心', '批量上传、进度、速度、失败提示'),
          _feature(Icons.people_alt_outlined, '多账号切换', '一个窗口管理多个 Google 账号'),
        ],
      ),
    );
  }

  Widget _feature(IconData icon, String title, String desc) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: kAccent.withOpacity(0.16),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 18, color: const Color(0xFFE5E5E5)),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  desc,
                  style: const TextStyle(
                    color: Color(0xFF8E8E93),
                    fontSize: 12.5,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _logo(double size) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.28),
        gradient: const LinearGradient(
          colors: [Colors.white, Color(0xFFB0B0B5)],
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.white.withOpacity(0.16),
            blurRadius: 20,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Icon(Icons.cloud_outlined, color: Colors.black, size: size * 0.52),
    );
  }

  Widget _loginPanel(BuildContext context, AppState state, bool busy) {
    return PanelCard(
      padding: const EdgeInsets.all(36),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Text(
            '登录 Google 账号',
            style: TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.4,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '点击下方按钮会弹出 Google 登录窗口。登录并授权后，CloudLens 会自动读取账号信息与真实 5 TB 配额，不需要手动填写任何客户端信息。',
            style: TextStyle(
              fontSize: 13.5,
              height: 1.6,
              color: Theme.of(context).colorScheme.onSurface.withOpacity(0.55),
            ),
          ),
          const SizedBox(height: 30),
          SizedBox(
            width: double.infinity,
            height: 54,
            child: FilledButton.icon(
              onPressed: busy ? null : () => _login(context),
              icon: busy
                  ? const SizedBox(
                      width: 17,
                      height: 17,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.black,
                      ),
                    )
                  : const Icon(Icons.login_rounded, size: 20),
              label: Text(
                busy ? '等待 Google 授权…' : '登录 Google 账号',
                style: const TextStyle(fontSize: 15),
              ),
            ),
          ),
          if (busy) ...[
            const SizedBox(height: 16),
            const Row(
              children: [
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 1.8),
                ),
                SizedBox(width: 10),
                Text(
                  '已打开 Google 登录窗口，请在窗口中完成授权。',
                  style: TextStyle(fontSize: 12, color: Color(0xFF8E8E93)),
                ),
              ],
            ),
          ],
          if (state.auth?.state == 'error') ...[
            const SizedBox(height: 16),
            Text(
              state.auth!.message ?? '授权失败',
              style: const TextStyle(fontSize: 12.5, color: kDanger),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: busy ? null : () => _importClient(context),
              icon: const Icon(Icons.upload_file_outlined, size: 17),
              label: const Text('导入 client_secret.json'),
            ),
          ],
          if (state.auth?.state != 'error') ...[
            const SizedBox(height: 8),
            TextButton(
              onPressed: busy ? null : () => _importClient(context),
              child: const Text(
                '已有 OAuth 客户端？导入 client_secret.json',
                style: TextStyle(fontSize: 11.5),
              ),
            ),
          ],
          TextButton.icon(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const OAuthSetupPage()),
            ),
            icon: const Icon(Icons.menu_book_outlined, size: 16),
            label: const Text(
              '查看 OAuth 配置教程（含测试用户设置）',
              style: TextStyle(fontSize: 11.5),
            ),
          ),
          const SizedBox(height: 28),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.onSurface.withOpacity(0.04),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: Theme.of(context).colorScheme.outline.withOpacity(0.5),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.lock_outline,
                  size: 17,
                  color: Theme.of(context).colorScheme.onSurface
                      .withOpacity(0.45),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    '登录凭据只保存在本机 Windows 凭据管理器；CloudLens 不经过任何中转服务器，也不会保存你的 Google 密码。',
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.55,
                      color: Theme.of(context).colorScheme.onSurface
                          .withOpacity(0.45),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

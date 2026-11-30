import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../theme.dart';
import '../utils.dart';
import '../widgets/common.dart';

class OAuthSetupPage extends StatefulWidget {
  const OAuthSetupPage({super.key});

  @override
  State<OAuthSetupPage> createState() => _OAuthSetupPageState();
}

class _OAuthSetupPageState extends State<OAuthSetupPage> {
  bool _importing = false;
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
    });
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _import() async {
    final state = context.read<AppState>();
    setState(() => _importing = true);
    try {
      final id = await state.importOAuthClientFromFile();
      if (id == null || !mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('client_secret.json 已导入，接下来点击「登录 Google 账号」完成一次授权。')),
      );
      if (Navigator.canPop(context)) {
        Navigator.pop(context);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('导入失败：$e')));
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final canPop = Navigator.canPop(context);
    return Scaffold(
      body: SingleChildScrollView(
        controller: _scrollController,
        padding: EdgeInsets.fromLTRB(34, canPop ? 26 : 54, 34, 34),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (canPop) ...[
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.arrow_back_rounded, size: 20),
                  ),
                  const SizedBox(width: 4),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('配置 Google OAuth', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, letterSpacing: -0.5)),
                      const SizedBox(height: 5),
                      Text('这是一次性设置。完成后回到 CloudLens 点一次登录即可，以后不需要再进入这里。',
                          style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.55))),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: kAccent.withOpacity(0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text('约 3 分钟', style: TextStyle(fontSize: 11.5, color: kAccent)),
                ),
              ],
            ),
            const SizedBox(height: 24),
            LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth > 900;
                final steps = _stepList(context);
                final side = _finishCard(context);
                if (!wide) {
                  return Column(children: [...steps, const SizedBox(height: 16), side]);
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 7, child: Column(children: steps)),
                    const SizedBox(width: 18),
                    Expanded(flex: 4, child: side),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _stepList(BuildContext context) {
    return [
      _stepCard(
        context,
        number: '01',
        title: '创建 Google Cloud 项目',
        body: '打开 Google Cloud Console，新建一个项目（名字可以叫 CloudLens）。如果已有项目，也可以直接选择它。',
        linkLabel: '打开 Google Cloud 新建项目',
        url: 'https://console.cloud.google.com/projectcreate',
      ),
      _stepCard(
        context,
        number: '02',
        title: '启用 Google Drive API',
        body: '在 API 库中搜索 Google Drive API，进入后点击「启用」。',
        linkLabel: '打开 Google Drive API',
        url: 'https://console.cloud.google.com/apis/library/drive.googleapis.com',
      ),
      _stepCard(
        context,
        number: '03',
        title: '配置 OAuth 同意屏幕',
        body: '进入 Google Auth Platform：应用名称填 CloudLens，用户类型选 External（外部），填写支持邮箱。',
        linkLabel: '打开 OAuth 同意屏幕',
        url: 'https://console.cloud.google.com/auth/overview',
      ),
      _stepCard(
        context,
        number: '04',
        title: '添加测试用户（重要）',
        body: '在「受众 / Audience」里把你要登录的 Google 邮箱加入测试用户，并保存。否则登录会报 403 access_denied。',
        linkLabel: '打开受众与测试用户',
        url: 'https://console.cloud.google.com/auth/audience',
      ),
      _stepCard(
        context,
        number: '05',
        title: '创建桌面应用 OAuth 客户端',
        body: '在「凭据」页点击创建凭据 → OAuth 客户端 ID，应用类型选择「桌面应用」，名称为 CloudLens，然后创建。',
        linkLabel: '打开凭据页面',
        url: 'https://console.cloud.google.com/apis/credentials',
      ),
      _stepCard(
        context,
        number: '06',
        title: '下载 client_secret.json',
        body: '创建完成后，在 OAuth 客户端右侧点击「下载 JSON」，会得到一个 client_secret_xxx.json 文件。',
        linkLabel: '回到凭据页面下载',
        url: 'https://console.cloud.google.com/apis/credentials',
      ),
    ];
  }

  Widget _stepCard(
    BuildContext context, {
    required String number,
    required String title,
    required String body,
    required String linkLabel,
    required String url,
  }) {
    return PanelCard(
      padding: const EdgeInsets.all(20),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: kAccent.withOpacity(0.1),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Text(number, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: kAccent)),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text(body, style: TextStyle(fontSize: 12.5, height: 1.6, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.55))),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () => openUrl(url),
                  icon: const Icon(Icons.open_in_new_rounded, size: 15),
                  label: Text(linkLabel, style: const TextStyle(fontSize: 12)),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _finishCard(BuildContext context) {
    return PanelCard(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeader(title: '完成配置', subtitle: '下载 JSON 后在这里导入'),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: kAccent.withOpacity(0.06),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.info_outline, size: 18, color: kAccent),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    '选中的 JSON 里只有应用标识，不会读取你的 Google 密码。导入后还需要在弹出的 Google 窗口里授权一次。',
                    style: TextStyle(fontSize: 11.5, height: 1.55, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.55)),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _importing ? null : _import,
              icon: _importing
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                  : const Icon(Icons.upload_file_outlined, size: 18),
              label: Text(_importing ? '正在读取…' : '选择 client_secret.json 并导入'),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            '如果已经导入过，直接返回登录页点「登录 Google 账号」。',
            style: TextStyle(fontSize: 11.5, height: 1.5, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.42)),
          ),
          const SizedBox(height: 22),
          Divider(color: Theme.of(context).colorScheme.outline.withOpacity(0.5)),
          const SizedBox(height: 16),
          Text('常见问题', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.75))),
          const SizedBox(height: 10),
          _faq(context, '登录时报 403 access_denied？', '回到第 04 步，把你登录用的邮箱加入「测试用户」。开发者也必须手动加。'),
          _faq(context, '测试模式能长期用吗？', '测试模式的 refresh token 通常 7 天过期；长期使用建议在 OAuth 同意屏幕点「发布应用」。'),
          _faq(context, '导入后为什么还弹登录？', '导入只是换 OAuth 应用凭据，Google 仍要求你授权一次；授权后会自动获取 5TB 配额。'),
        ],
      ),
    );
  }

  Widget _faq(BuildContext context, String question, String answer) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(question, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          const SizedBox(height: 3),
          Text(answer, style: TextStyle(fontSize: 11.5, height: 1.5, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.5))),
        ],
      ),
    );
  }
}

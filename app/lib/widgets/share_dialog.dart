import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../app_state.dart';
import '../theme.dart';
import '../utils.dart';

/// 打开「分享链接」弹窗：复制链接、在浏览器打开，以及设置链接访问权限。
Future<void> showShareDialog(BuildContext context, FileItem item) {
  return showDialog<void>(
    context: context,
    builder: (_) => _ShareDialog(item: item),
  );
}

class _ShareDialog extends StatefulWidget {
  const _ShareDialog({required this.item});

  final FileItem item;

  @override
  State<_ShareDialog> createState() => _ShareDialogState();
}

class _ShareDialogState extends State<_ShareDialog> {
  final TextEditingController _link = TextEditingController();
  ShareInfo? _info;
  String? _error;
  bool _loading = true;
  bool _saving = false;
  String _mode = 'restricted';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final info = await context.read<AppState>().getShareInfo(widget.item.id);
      if (!mounted) return;
      setState(() {
        _info = info;
        _mode = info.anyone ? (info.role ?? 'reader') : 'restricted';
        _link.text = info.link;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _changeMode(String? value) async {
    final info = _info;
    if (value == null || info == null || _saving) return;
    final previous = _mode;
    setState(() {
      _mode = value;
      _saving = true;
    });
    try {
      final next = await context.read<AppState>().setShareLink(
        widget.item.id,
        enabled: value != 'restricted',
        role: value == 'restricted' ? 'reader' : value,
      );
      if (!mounted) return;
      setState(() {
        _info = next;
        _mode = next.anyone ? (next.role ?? 'reader') : 'restricted';
        _link.text = next.link;
      });
      if (value != 'restricted') {
        await Clipboard.setData(ClipboardData(text: next.link));
        if (mounted) {
          _toast('已开启链接分享，链接已复制');
        }
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _mode = previous);
      _toast('设置失败：$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _copy() async {
    final link = _info?.link ?? widget.item.webViewLink ?? '';
    if (link.isEmpty) {
      _toast('这个文件暂时没有可复制的分享链接');
      return;
    }
    await Clipboard.setData(ClipboardData(text: link));
    if (mounted) {
      _toast(_info?.anyone == true ? '分享链接已复制' : '链接已复制（仅受邀用户可访问）');
    }
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  String get _modeDescription {
    switch (_mode) {
      case 'reader':
        return '任何拥有链接的人都可以查看。';
      case 'commenter':
        return '任何拥有链接的人都可以查看并发表评论。';
      case 'writer':
        return '任何拥有链接的人都可以查看并编辑。';
      default:
        return '只有你单独邀请的人才能打开这个链接。';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Theme.of(context).colorScheme.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: Theme.of(context).colorScheme.outline.withOpacity(0.8),
        ),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 22, 24, 18),
          child: _loading
              ? const SizedBox(
                  height: 190,
                  child: Center(
                    child: CircularProgressIndicator(strokeWidth: 2.4),
                  ),
                )
              : _error != null
              ? _errorBody()
              : _body(context),
        ),
      ),
    );
  }

  Widget _errorBody() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _header(context),
        const SizedBox(height: 20),
        Icon(
          Icons.cloud_off_rounded,
          size: 30,
          color: Theme.of(context).colorScheme.onSurface.withOpacity(0.45),
        ),
        const SizedBox(height: 10),
        const Text(
          '读取分享设置失败',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        Text(
          _error ?? '',
          style: TextStyle(
            fontSize: 12,
            height: 1.5,
            color: Theme.of(context).colorScheme.onSurface.withOpacity(0.55),
          ),
        ),
        const SizedBox(height: 18),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('关闭'),
            ),
            const SizedBox(width: 8),
            FilledButton(onPressed: _load, child: const Text('重试')),
          ],
        ),
      ],
    );
  }

  Widget _body(BuildContext context) {
    final info = _info!;
    final invited = info.permissions
        .where(
          (permission) =>
              permission.kind != 'anyone' &&
              permission.role != 'owner' &&
              permission.role != 'organizer',
        )
        .toList();
    final roles = <String>[
      'restricted',
      'reader',
      if (!info.isFolder) 'commenter',
      'writer',
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _header(context),
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _link,
                readOnly: true,
                style: const TextStyle(fontSize: 12),
                decoration: const InputDecoration(
                  labelText: '分享链接',
                  hintText: '暂无链接',
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 13,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filledTonal(
              tooltip: '复制链接',
              onPressed: _copy,
              icon: const Icon(Icons.copy_rounded, size: 18),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest
                .withOpacity(0.5),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: Theme.of(context).colorScheme.outline.withOpacity(0.55),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    _mode == 'restricted'
                        ? Icons.lock_outline_rounded
                        : Icons.public_rounded,
                    size: 17,
                    color: kAccent,
                  ),
                  const SizedBox(width: 8),
                  const Text(
                    '访问权限',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  const Spacer(),
                  if (_saving)
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else
                    DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: _mode,
                        borderRadius: BorderRadius.circular(12),
                        style: TextStyle(
                          fontSize: 12.5,
                          color: Theme.of(context).colorScheme.onSurface,
                        ),
                        items: [
                          for (final role in roles)
                            DropdownMenuItem(
                              value: role,
                              child: Text(_roleLabel(role)),
                            ),
                        ],
                        onChanged: info.canShare ? _changeMode : null,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                info.canShare ? _modeDescription : '当前账号没有修改这个文件分享设置的权限。',
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.5,
                  color: Theme.of(context).colorScheme.onSurface
                      .withOpacity(0.5),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Text(
              '已单独邀请',
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurface
                    .withOpacity(0.55),
              ),
            ),
            const Spacer(),
            Text(
              '${invited.length} 人',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (invited.isEmpty)
          Text(
            '还没有单独邀请其他人。开启上方链接分享后，任何拿到链接的人都能访问。',
            style: TextStyle(
              fontSize: 11.5,
              height: 1.5,
              color: Theme.of(context).colorScheme.onSurface.withOpacity(0.45),
            ),
          )
        else
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 116),
            child: SingleChildScrollView(
              child: Column(
                children: [
                  for (final permission in invited.take(6))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 12,
                            backgroundColor: Theme.of(context)
                                .colorScheme
                                .surfaceContainerHighest,
                            child: Icon(
                              permission.kind == 'domain'
                                  ? Icons.domain_rounded
                                  : Icons.person_outline_rounded,
                              size: 14,
                              color: Theme.of(context).colorScheme.onSurface
                                  .withOpacity(0.55),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              permission.email ??
                                  permission.name ??
                                  permission.domain ??
                                  permission.kind,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                          Text(
                            _roleLabel(permission.role),
                            style: TextStyle(
                              fontSize: 11,
                              color: Theme.of(context).colorScheme.onSurface
                                  .withOpacity(0.45),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 14),
        Row(
          children: [
            TextButton.icon(
              onPressed: _copy,
              icon: const Icon(Icons.copy_rounded, size: 16),
              label: const Text('复制链接'),
            ),
            const SizedBox(width: 4),
            TextButton.icon(
              onPressed: () => openUrl(info.link),
              icon: const Icon(Icons.open_in_browser_rounded, size: 16),
              label: const Text('在浏览器打开'),
            ),
            const Spacer(),
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('完成'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _header(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: kAccent.withOpacity(0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: const Icon(Icons.link_rounded, size: 19, color: kAccent),
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '分享「${widget.item.name}」',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                widget.item.isFolder ? '文件夹分享链接' : '文件分享链接',
                style: TextStyle(
                  fontSize: 11.5,
                  color: Theme.of(context).colorScheme.onSurface
                      .withOpacity(0.45),
                ),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: '关闭',
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.close_rounded, size: 18),
        ),
      ],
    );
  }

  String _roleLabel(String role) {
    switch (role) {
      case 'restricted':
        return '仅受邀用户';
      case 'reader':
        return '可查看';
      case 'commenter':
        return '可评论';
      case 'writer':
        return '可编辑';
      case 'owner':
        return '所有者';
      case 'organizer':
      case 'fileOrganizer':
        return '组织者';
      default:
        return role;
    }
  }
}

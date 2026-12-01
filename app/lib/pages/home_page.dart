import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../app_state.dart';
import '../theme.dart';
import 'dashboard_page.dart';
import 'files_page.dart';
import 'mount_page.dart';
import 'settings_page.dart';
import 'transfers_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _index = 0;
  AppState? _state;

  void _go(int index) => setState(() => _index = index);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final state = context.read<AppState>();
      _state = state;
      state.trayCommand.addListener(_onTrayCommand);
    });
  }

  @override
  void dispose() {
    _state?.trayCommand.removeListener(_onTrayCommand);
    super.dispose();
  }

  /// 托盘菜单：文件 / 传输中心 / 设置。
  void _onTrayCommand() {
    final command = _state?.trayCommand.value;
    if (command == 'files') _go(1);
    if (command == 'transfers') _go(2);
    if (command == 'settings') _go(4);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final pages = [
      DashboardPage(onNavigate: _go),
      FilesPage(active: _index == 1),
      const TransfersPage(),
      const MountPage(),
      const SettingsPage(),
    ];
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.digit1, control: true): () =>
            _go(0),
        const SingleActivator(LogicalKeyboardKey.digit2, control: true): () =>
            _go(1),
        const SingleActivator(LogicalKeyboardKey.digit3, control: true): () =>
            _go(2),
        const SingleActivator(LogicalKeyboardKey.digit4, control: true): () =>
            _go(3),
        const SingleActivator(LogicalKeyboardKey.digit5, control: true): () =>
            _go(4),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: Row(
            children: [
              _Sidebar(index: _index, onSelect: _go, state: state),
              Expanded(
                child: Container(
                  color: Theme.of(context).scaffoldBackgroundColor,
                  child: IndexedStack(index: _index, children: pages),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({
    required this.index,
    required this.onSelect,
    required this.state,
  });
  final int index;
  final ValueChanged<int> onSelect;
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final bg = AppPalette.sidebar(context);
    final account = state.currentAccount;
    return Container(
      width: 224,
      decoration: BoxDecoration(
        color: bg,
        border: Border(
          right: BorderSide(
            color: Theme.of(context).colorScheme.outline.withOpacity(0.55),
          ),
        ),
      ),
      child: Column(
        children: [
          const SizedBox(height: 26),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(11),
                    gradient: const LinearGradient(colors: [kAccent, kAccent2]),
                  ),
                  child: const Icon(
                    Icons.cloud_outlined,
                    color: Colors.white,
                    size: 21,
                  ),
                ),
                const SizedBox(width: 10),
                const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'CloudLens',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                      ),
                    ),
                    Text(
                      '云镜',
                      style: TextStyle(fontSize: 11, color: Color(0xFF8E8E93)),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 34),
          _navItem(context, 0, Icons.space_dashboard_rounded, '概览'),
          _navItem(context, 1, Icons.folder_rounded, '文件'),
          _navItem(context, 2, Icons.swap_vert_rounded, '传输'),
          _navItem(context, 3, Icons.storage_rounded, '挂载'),
          const Spacer(),
          if (state.mount.running) _mountBadge(context),
          const SizedBox(height: 10),
          if (account != null) _accountCard(context, account),
          _navItem(context, 4, Icons.settings_rounded, '设置'),
          const SizedBox(height: 18),
        ],
      ),
    );
  }

  Widget _navItem(BuildContext context, int i, IconData icon, String label) {
    final active = index == i;
    final color = active
        ? kAccent
        : Theme.of(context).colorScheme.onSurface.withOpacity(0.55);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      child: Material(
        color: active ? kAccent.withOpacity(0.1) : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => onSelect(i),
          child: Container(
            height: 42,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Icon(icon, size: 19, color: color),
                const SizedBox(width: 12),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13.5,
                    color: color,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
                if (active) ...[
                  const Spacer(),
                  Container(
                    width: 3,
                    height: 16,
                    decoration: BoxDecoration(
                      color: kAccent,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _mountBadge(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: kSuccess.withOpacity(0.08),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: kSuccess.withOpacity(0.2)),
      ),
      child: Row(
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: const BoxDecoration(
              color: kSuccess,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '已挂载 ${state.mount.driveLetter ?? ''}',
              style: const TextStyle(fontSize: 11.5, color: kSuccess),
            ),
          ),
        ],
      ),
    );
  }

  Widget _accountCard(BuildContext context, Account account) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
      child: MenuAnchor(
        menuChildren: [
          for (final a in state.accounts)
            MenuItemButton(
              onPressed: () => state.switchAccount(a.id),
              leadingIcon: Icon(
                Icons.person_outline,
                size: 17,
                color: a.id == state.activeAccount ? kAccent : null,
              ),
              child: Text(a.email),
            ),
          const Divider(height: 8),
          MenuItemButton(
            onPressed: () => onSelect(5),
            leadingIcon: const Icon(Icons.add, size: 17),
            child: const Text('添加账号 / 设置'),
          ),
        ],
        builder: (context, controller, child) => InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () =>
              controller.isOpen ? controller.close() : controller.open(),
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest
                  .withOpacity(0.5),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: Theme.of(context).colorScheme.outline.withOpacity(0.5),
              ),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 14,
                  backgroundColor: kAccent.withOpacity(0.18),
                  backgroundImage: account.picture != null
                      ? NetworkImage(account.picture!)
                      : null,
                  child: account.picture == null
                      ? Text(
                          account.name.isNotEmpty
                              ? account.name.characters.first.toUpperCase()
                              : 'G',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: kAccent,
                          ),
                        )
                      : null,
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        account.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        account.email,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10,
                          color: Theme.of(context).colorScheme.onSurface
                              .withOpacity(0.45),
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.unfold_more,
                  size: 15,
                  color: Theme.of(context).colorScheme.onSurface
                      .withOpacity(0.35),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

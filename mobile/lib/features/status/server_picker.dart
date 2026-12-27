import 'package:material_ui/material_ui.dart';

import '../../core/storage/record_controller.dart';
import '../../core/ui/console_ui.dart';
import '../connections/remembered_passwords.dart';
import '../connections/server_profile.dart';
import '../connections/ssh_credentials.dart';
import '../connections/ssh_dialogs.dart';
import 'server_connection_controller.dart';

class ServerPickerAction extends StatelessWidget {
  const ServerPickerAction({
    super.key,
    required this.connection,
    required this.profiles,
    this.passwords,
  });

  final ServerConnectionController connection;
  final RecordController<ServerProfile> profiles;
  final RememberedPasswords? passwords;

  Future<void> choose(BuildContext context) async {
    final profile = await showModalBottomSheet<ServerProfile>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (sheetContext) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * .62,
          ),
          child: ListenableBuilder(
            listenable: Listenable.merge([connection, profiles]),
            builder: (context, _) => ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              children: [
                const SectionTitle('选择服务器'),
                const SizedBox(height: 10),
                StorageStatus(
                  busy: profiles.busy,
                  failed: profiles.failed,
                  retry: profiles.load,
                ),
                if (profiles.loaded && profiles.items.isEmpty)
                  Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      '请先在设置中添加服务器。',
                      style: TextStyle(color: context.muted),
                    ),
                  ),
                for (final (index, option) in profiles.items.indexed) ...[
                  if (index > 0) Divider(height: 1, color: context.rule),
                  _ProfileChoice(
                    profile: option,
                    connected:
                        connection.snapshot != null &&
                        connection.selected?.id == option.id,
                    busy: connection.busy || profiles.busy,
                    select: () => Navigator.pop(sheetContext, option),
                    disconnect: () {
                      connection.clear();
                      Navigator.pop(sheetContext);
                    },
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    if (profile == null || !context.mounted || connection.busy) return;
    if (connection.snapshot != null && connection.selected?.id == profile.id) {
      return;
    }
    final vault = passwords;
    String? savedPassword;
    try {
      savedPassword = await vault?.read(profile);
    } catch (_) {
      if (context.mounted) _notice(context, '读取已保存的密码失败，请手动输入。');
    }
    if (!context.mounted || connection.busy) return;
    if (!profiles.items.contains(profile)) return;
    if (savedPassword != null) {
      await _connect(context, profile, SshCredentials.password(savedPassword));
      if (!context.mounted ||
          connection.selected != profile ||
          !connection.authenticationRejected ||
          !profiles.items.contains(profile)) {
        return;
      }
    }
    final login = await askSshCredentials(
      context,
      profile,
      canRemember: vault != null,
      retryPassword: savedPassword != null,
    );
    if (login == null ||
        !context.mounted ||
        connection.busy ||
        !profiles.items.contains(profile)) {
      return;
    }
    await _connect(context, profile, login.credentials);
    if (vault == null ||
        connection.selected != profile ||
        connection.snapshot == null ||
        !profiles.items.contains(profile)) {
      return;
    }
    try {
      if (login.rememberPassword && login.credentials.password != null) {
        await vault.save(profile, login.credentials.password!);
      } else if (savedPassword != null) {
        await vault.forget(profile);
      }
    } catch (_) {
      if (context.mounted) _notice(context, '已连接，但本机密码更新失败。');
    }
  }

  Future<void> _connect(
    BuildContext context,
    ServerProfile profile,
    SshCredentials credentials,
  ) => connection.connect(profile, credentials, (type, fingerprint) async {
    return context.mounted && await confirmSshHost(context, type, fingerprint);
  });

  void _notice(BuildContext context, String message) {
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 12),
    child: IconButton(
      tooltip: '选择服务器',
      onPressed: () => choose(context),
      style: IconButton.styleFrom(
        backgroundColor: context.colors.surfaceContainerLow,
        foregroundColor: context.accent,
      ),
      icon: const Icon(Icons.swap_horiz_rounded),
    ),
  );
}

class _ProfileChoice extends StatelessWidget {
  const _ProfileChoice({
    required this.profile,
    required this.connected,
    required this.busy,
    required this.select,
    required this.disconnect,
  });

  final ServerProfile profile;
  final bool connected;
  final bool busy;
  final VoidCallback select;
  final VoidCallback disconnect;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(profile.name),
    subtitle: Text('${profile.username}@${profile.address}'),
    leading: Icon(
      connected ? Icons.check_circle_outline_rounded : Icons.dns_outlined,
      color: connected ? context.accent : context.muted,
    ),
    trailing: connected
        ? TextButton(
            onPressed: busy ? null : disconnect,
            child: const Text('断开'),
          )
        : Icon(Icons.chevron_right_rounded, color: context.muted),
    selected: connected,
    enabled: !busy,
    onTap: busy ? null : select,
  );
}

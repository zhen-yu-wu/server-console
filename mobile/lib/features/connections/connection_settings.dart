import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../core/storage/record_controller.dart';
import '../../core/ui/console_ui.dart';
import 'monitor_settings_page.dart';
import 'remembered_passwords.dart';
import 'server_monitor_settings.dart';
import 'server_profile.dart';

enum _ServerAction { monitor, edit, forgetPassword, remove }

class ConnectionSettings extends StatelessWidget {
  const ConnectionSettings({super.key, required this.profiles, this.passwords});

  final RecordController<ServerProfile> profiles;
  final RememberedPasswords? passwords;

  void monitor(BuildContext context, ServerProfile profile) {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) =>
            MonitorSettingsPage(profile: profile, profiles: profiles),
      ),
    );
  }

  Future<void> edit(BuildContext context, [ServerProfile? profile]) async {
    final result = await showDialog<ServerProfile>(
      context: context,
      builder: (_) => _ProfileForm(profile: profile),
    );
    if (result == null || !context.mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    await profiles.save(result);
    if (profile != null &&
        profiles.items.contains(result) &&
        (profile.address.toLowerCase() != result.address.toLowerCase() ||
            profile.username != result.username)) {
      await _forgetPassword(messenger, profile, showSuccess: false);
    }
  }

  Future<void> remove(BuildContext context, ServerProfile profile) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除服务器配置？'),
        content: Text('将从此设备移除「${profile.name}」。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    await profiles.remove(profile);
    if (!profiles.items.any((item) => item.id == profile.id)) {
      await _forgetPassword(messenger, profile, showSuccess: false);
    }
  }

  Future<void> _forgetPassword(
    ScaffoldMessengerState? messenger,
    ServerProfile profile, {
    bool showSuccess = true,
  }) async {
    final vault = passwords;
    if (vault == null) return;
    String? notice;
    try {
      await vault.forget(profile);
      if (showSuccess) notice = '已清除「${profile.name}」保存的密码。';
    } catch (_) {
      notice = '清除本机保存的密码失败，请重试。';
    }
    if (messenger != null && messenger.mounted && notice != null) {
      messenger.showSnackBar(SnackBar(content: Text(notice)));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: profiles,
    builder: (context, _) => Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionTitle(
            '服务器配置',
            icon: Icons.lan_outlined,
            trailing: TextButton.icon(
              onPressed: profiles.busy || !profiles.loaded
                  ? null
                  : () => edit(context),
              icon: const Icon(Icons.add),
              label: const Text('添加'),
            ),
          ),
          Text('点选服务器可调整监控设置。', style: TextStyle(color: context.muted)),
          StorageStatus(
            busy: profiles.busy,
            failed: profiles.failed,
            retry: profiles.load,
          ),
          if (profiles.loaded && profiles.items.isEmpty)
            Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text('还没有服务器', style: TextStyle(color: context.muted)),
            ),
          for (final profile in profiles.items)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const IconBadge(Icons.dns_outlined),
              title: Text(profile.name),
              subtitle: Text('${profile.username}@${profile.address}'),
              onTap: profiles.busy ? null : () => monitor(context, profile),
              trailing: PopupMenuButton<_ServerAction>(
                enabled: !profiles.busy,
                tooltip: '管理 ${profile.name}',
                onSelected: (action) {
                  switch (action) {
                    case _ServerAction.monitor:
                      monitor(context, profile);
                    case _ServerAction.edit:
                      edit(context, profile);
                    case _ServerAction.forgetPassword:
                      _forgetPassword(
                        ScaffoldMessenger.maybeOf(context),
                        profile,
                      );
                    case _ServerAction.remove:
                      remove(context, profile);
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    value: _ServerAction.monitor,
                    child: Text('监控设置'),
                  ),
                  const PopupMenuItem(
                    value: _ServerAction.edit,
                    child: Text('编辑连接'),
                  ),
                  if (passwords != null)
                    const PopupMenuItem(
                      value: _ServerAction.forgetPassword,
                      child: Text('清除已保存的密码'),
                    ),
                  const PopupMenuItem(
                    value: _ServerAction.remove,
                    child: Text('删除'),
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
  );
}

class _ProfileForm extends StatelessWidget {
  const _ProfileForm({this.profile});

  final ServerProfile? profile;

  @override
  Widget build(BuildContext context) {
    final formKey = GlobalKey<FormState>();
    var name = profile?.name ?? '';
    var host = profile?.host ?? '';
    var port = profile?.port ?? 22;
    var username = profile?.username ?? '';

    String? requiredText(String? value) =>
        value == null || value.trim().isEmpty ? '请填写此项' : null;

    return AlertDialog(
      title: Text(profile == null ? '添加服务器' : '编辑服务器'),
      scrollable: true,
      content: Form(
        key: formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              initialValue: name,
              decoration: const InputDecoration(labelText: '名称'),
              validator: requiredText,
              onSaved: (value) => name = value!.trim(),
            ),
            TextFormField(
              initialValue: host,
              decoration: const InputDecoration(labelText: '公网 IP 或主机名'),
              keyboardType: TextInputType.url,
              autocorrect: false,
              validator: (value) {
                final text = value!.trim();
                if (InternetAddress.tryParse(text) != null ||
                    RegExp(r'^[a-zA-Z0-9]+[a-zA-Z0-9.-]*$').hasMatch(text)) {
                  return null;
                }
                return '请输入 IP 或主机名，端口单独填写';
              },
              onSaved: (value) => host = value!.trim(),
            ),
            TextFormField(
              initialValue: '$port',
              decoration: const InputDecoration(labelText: 'SSH 端口'),
              keyboardType: TextInputType.number,
              validator: (value) {
                final number = int.tryParse(value!.trim());
                return number != null && number >= 1 && number <= 65535
                    ? null
                    : '请输入 1–65535 的端口';
              },
              onSaved: (value) => port = int.parse(value!.trim()),
            ),
            TextFormField(
              initialValue: username,
              decoration: const InputDecoration(labelText: 'SSH 用户名'),
              autocorrect: false,
              validator: requiredText,
              onSaved: (value) => username = value!.trim(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            final form = formKey.currentState!;
            if (!form.validate()) return;
            form.save();
            Navigator.pop(
              context,
              ServerProfile(
                id: profile?.id ?? '${DateTime.now().microsecondsSinceEpoch}',
                name: name,
                host: host,
                port: port,
                username: username,
                monitor: profile?.monitor ?? const ServerMonitorSettings(),
              ),
            );
          },
          child: const Text('保存'),
        ),
      ],
    );
  }
}

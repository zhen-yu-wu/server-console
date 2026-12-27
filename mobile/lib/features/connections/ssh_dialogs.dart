import 'package:material_ui/material_ui.dart';

import 'server_profile.dart';
import 'ssh_credentials.dart';

typedef SshLogin = ({SshCredentials credentials, bool rememberPassword});

Future<SshLogin?> askSshCredentials(
  BuildContext context,
  ServerProfile profile, {
  required bool canRemember,
  bool retryPassword = false,
}) => showDialog<SshLogin>(
  context: context,
  builder: (_) => _CredentialsDialog(
    profile: profile,
    canRemember: canRemember,
    retryPassword: retryPassword,
  ),
);

Future<bool> confirmSshHost(
  BuildContext context,
  String type,
  String fingerprint,
) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('核对服务器指纹'),
      scrollable: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('请与服务器控制台或管理员提供的 SSH 主机指纹核对。'),
          const SizedBox(height: 12),
          SelectableText('$type\n$fingerprint'),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('已核对，连接'),
        ),
      ],
    ),
  );
  return result ?? false;
}

class _CredentialsDialog extends StatefulWidget {
  const _CredentialsDialog({
    required this.profile,
    required this.canRemember,
    required this.retryPassword,
  });

  final ServerProfile profile;
  final bool canRemember;
  final bool retryPassword;

  @override
  State<_CredentialsDialog> createState() => _CredentialsDialogState();
}

class _CredentialsDialogState extends State<_CredentialsDialog> {
  final _form = GlobalKey<FormState>();
  final _password = TextEditingController();
  final _privateKey = TextEditingController();
  final _passphrase = TextEditingController();
  bool _useKey = false;
  late bool _rememberPassword = widget.retryPassword;

  @override
  void dispose() {
    _password.dispose();
    _privateKey.dispose();
    _passphrase.dispose();
    super.dispose();
  }

  void submit() {
    if (!_form.currentState!.validate()) return;
    Navigator.pop(context, (
      credentials: _useKey
          ? SshCredentials.key(
              _privateKey.text.trim(),
              _passphrase.text.isEmpty ? null : _passphrase.text,
            )
          : SshCredentials.password(_password.text),
      rememberPassword: !_useKey && _rememberPassword,
    ));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('连接 ${widget.profile.name}'),
    scrollable: true,
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${widget.profile.username}@${widget.profile.address}'),
          if (widget.retryPassword)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('已保存的密码未通过验证，请重新输入。'),
            ),
          const SizedBox(height: 12),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('密码')),
              ButtonSegment(value: true, label: Text('私钥')),
            ],
            selected: {_useKey},
            onSelectionChanged: (value) =>
                setState(() => _useKey = value.single),
          ),
          if (_useKey) ...[
            TextFormField(
              controller: _privateKey,
              minLines: 2,
              maxLines: 4,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(labelText: 'SSH 私钥内容'),
              validator: (value) =>
                  value == null || value.trim().isEmpty ? '请填写私钥' : null,
            ),
            TextFormField(
              controller: _passphrase,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(labelText: '私钥口令（如有）'),
            ),
            const SizedBox(height: 12),
            const Text('私钥仅在本次 App 会话中使用。'),
          ] else ...[
            TextFormField(
              controller: _password,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(labelText: 'SSH 密码'),
              validator: (value) =>
                  value == null || value.isEmpty ? '请填写密码' : null,
              onFieldSubmitted: (_) => submit(),
            ),
            if (widget.canRemember)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('记住密码'),
                subtitle: const Text('连接成功后加密保存在此设备'),
                value: _rememberPassword,
                onChanged: (value) =>
                    setState(() => _rememberPassword = value ?? false),
              ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: submit, child: const Text('连接')),
    ],
  );
}

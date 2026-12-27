import 'package:material_ui/material_ui.dart';

import '../../core/ui/console_ui.dart';
import 'blog_admin_settings.dart';
import 'blog_settings.dart';

class BlogAdminSettingsCard extends StatefulWidget {
  const BlogAdminSettingsCard({super.key, required this.store});

  final BlogAdminStore store;

  @override
  State<BlogAdminSettingsCard> createState() => _BlogAdminSettingsCardState();
}

class _BlogAdminSettingsCardState extends State<BlogAdminSettingsCard> {
  final _form = GlobalKey<FormState>();
  final _address = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  BlogAdminSettings? _saved;
  bool _keepPassword = true;
  bool _failed = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _address.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final saved = await widget.store.read();
      if (!mounted) return;
      _address.text = saved.address?.toString() ?? '';
      _username.text = saved.username;
      setState(() => _saved = saved);
    } on Exception {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool get _hasSavedPassword =>
      _keepPassword && (_saved?.password.isNotEmpty ?? false);

  Future<void> _save() async {
    if (_busy || !_form.currentState!.validate()) return;
    final address = parseBlogAddress(_address.text);
    final username = _username.text.trim();
    final existing = _saved!;
    final keep =
        _hasSavedPassword &&
        existing.address == address &&
        existing.username == username;
    final password = _password.text.isNotEmpty
        ? _password.text
        : keep
        ? existing.password
        : '';
    final draft = BlogAdminSettings(
      address: address,
      username: username,
      password: password,
    );
    setState(() => _busy = true);
    var message = '后台设置已保存';
    try {
      await widget.store.save(draft);
      if (!mounted) return;
      _password.clear();
      setState(() {
        _saved = draft;
        _keepPassword = true;
      });
    } on Exception {
      message = '无法保存后台设置，请重试';
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(message)));
      }
    }
  }

  void _viewPassword() {
    final password = _saved!.password;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('已保存的管理员密码'),
        content: SelectableText(password),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('管理员凭据'),
        const SizedBox(height: 12),
        if (_saved == null)
          StorageStatus(busy: _busy, failed: _failed, retry: _load)
        else
          Form(
            key: _form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: _address,
                  enabled: !_busy,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: '管理后台网址',
                    hintText: 'http://公网 IP:8080/admin',
                  ),
                  validator: (value) {
                    if ((value ?? '').trim().isEmpty &&
                        _username.text.trim().isEmpty &&
                        _password.text.isEmpty) {
                      return null;
                    }
                    return parseBlogAddress(value ?? '') == null
                        ? '请输入完整的 HTTP 或 HTTPS 后台网址'
                        : null;
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _username,
                  enabled: !_busy,
                  autocorrect: false,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(labelText: '管理员账号'),
                  validator: (value) =>
                      _password.text.isNotEmpty && (value ?? '').trim().isEmpty
                      ? '请输入管理员账号'
                      : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _password,
                  enabled: !_busy,
                  obscureText: true,
                  enableSuggestions: false,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: '管理员密码',
                    hintText: _hasSavedPassword ? '已保存，留空保留' : null,
                    suffixIcon: _hasSavedPassword
                        ? IconButton(
                            tooltip: '查看已保存密码',
                            icon: const Icon(Icons.visibility_outlined),
                            onPressed: _busy ? null : _viewPassword,
                          )
                        : null,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  children: [
                    if (_hasSavedPassword)
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => setState(() {
                                _keepPassword = false;
                                _password.clear();
                              }),
                        child: const Text('清除密码'),
                      ),
                    FilledButton.tonal(
                      onPressed: _busy ? null : _save,
                      child: const Text('保存后台设置'),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    ),
  );
}

import 'package:material_ui/material_ui.dart';

import '../../core/ui/console_ui.dart';
import '../connections/server_profile.dart';
import '../connections/ssh_client_service.dart';
import 'blog_api.dart';
import 'blog_deployment.dart';
import 'blog_posts_page.dart';
import 'blog_reading_cache.dart';
import 'blog_settings.dart';

Future<void> showBlogDeployment(
  BuildContext context,
  BlogDeployment deployment, {
  BlogReadingCache? readingCache,
}) async {
  final access = deployment.access;
  if (access.profiles.items.isEmpty) {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('请先在设置中添加博客服务器。')));
    return;
  }

  var selected = access.boundTarget(deployment.settings.value);
  final target = await showDialog<ServerProfile>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        title: const Text('确认部署服务器'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (selected case final server?) ...[
              Text(server.name, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 6),
              Text(
                'IP 地址  ${server.host}',
                style: TextStyle(color: context.muted),
              ),
            ],
            TextButton(
              onPressed: () async {
                final choice = await showDialog<ServerProfile>(
                  context: context,
                  builder: (dialog) => SimpleDialog(
                    title: const Text('选择博客服务器'),
                    children: [
                      for (final server in access.profiles.items)
                        SimpleDialogOption(
                          onPressed: () => Navigator.pop(dialog, server),
                          child: Text('${server.name} · ${server.address}'),
                        ),
                    ],
                  ),
                );
                if (context.mounted && choice != null) {
                  update(() => selected = choice);
                }
              },
              child: Text(selected == null ? '选择博客服务器' : '更换服务器'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: selected == null
                ? null
                : () => Navigator.pop(context, selected),
            child: const Text('确认'),
          ),
        ],
      ),
    ),
  );
  if (!context.mounted || target == null) return;
  if (!access.isAvailable(target)) {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('服务器配置已变化，请重新选择部署目标。')));
    return;
  }
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => BlogDeploymentPage(
        target: target,
        deployment: deployment,
        readingCache: readingCache,
      ),
    ),
  );
}

class BlogDeploymentPage extends StatefulWidget {
  const BlogDeploymentPage({
    super.key,
    required this.target,
    required this.deployment,
    this.readingCache,
  });

  final ServerProfile target;
  final BlogDeployment deployment;
  final BlogReadingCache? readingCache;

  @override
  State<BlogDeploymentPage> createState() => _BlogDeploymentPageState();
}

class _BlogDeploymentPageState extends State<BlogDeploymentPage> {
  final _form = GlobalKey<FormState>();
  final _refresh = ValueNotifier(0);
  late final _address = TextEditingController(text: _initialAddress());
  late bool _allowHttpAdmin =
      widget.deployment.settings.value.allowHttpAdmin &&
      widget.deployment.access
              .boundTarget(widget.deployment.settings.value)
              ?.id ==
          widget.target.id;
  bool _startedHttpAdmin = false;
  bool _running = false;
  String? _status;
  String? _error;
  Uri? _started;
  Uri? _ready;

  String _initialAddress() {
    final settings = widget.deployment.settings.value;
    final existing = settings.address;
    final target = widget.deployment.access.boundTarget(settings);
    if (target?.id == widget.target.id &&
        existing != null &&
        _publicAddress(existing.toString()) != null) {
      return existing.toString();
    }
    return Uri(scheme: 'http', host: widget.target.host, port: 8080).toString();
  }

  @override
  void dispose() {
    _address.dispose();
    _refresh.dispose();
    super.dispose();
  }

  Uri? _publicAddress(String value) {
    final address = parseBlogAddress(value);
    if (address == null ||
        address.scheme != 'http' ||
        address.port < 1 ||
        address.port > 65535 ||
        (address.path.isNotEmpty && address.path != '/') ||
        address.hasQuery ||
        address.hasFragment) {
      return null;
    }
    return address;
  }

  void _report(String status) {
    if (mounted) setState(() => _status = status);
  }

  Future<void> _run({required bool connectionOnly}) async {
    if (_running || !_form.currentState!.validate()) return;
    final address = _publicAddress(_address.text)!;
    if (connectionOnly && address.port != _started?.port) {
      setState(() => _error = '端口已更改，请重新部署或填回刚才部署的端口。');
      return;
    }
    if (connectionOnly && _startedHttpAdmin && address.host != _started?.host) {
      setState(() => _error = '后台主机已更改，请重新部署或填回刚才部署的主机。');
      return;
    }
    final allowHttpAdmin = connectionOnly ? _startedHttpAdmin : _allowHttpAdmin;
    setState(() {
      _running = true;
      _ready = null;
      _error = null;
      _status = null;
      if (!connectionOnly) _started = null;
    });
    final deployment = widget.deployment;
    try {
      if (connectionOnly) {
        await deployment.connect(
          address,
          _report,
          server: widget.target,
          allowHttpAdmin: allowHttpAdmin,
        );
      } else {
        await deployment.deploy(
          context,
          widget.target,
          address,
          _report,
          allowHttpAdmin: allowHttpAdmin,
        );
      }
      if (mounted) {
        setState(() {
          _ready = address;
          _status = '博客已连接，地址已保存';
        });
      }
    } on BlogDeploymentConnectionError catch (error) {
      if (mounted) {
        setState(() {
          _started = error.address;
          _startedHttpAdmin = allowHttpAdmin;
          _error = error.toString();
        });
      }
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on SshConnectionException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Exception {
      if (mounted) setState(() => _error = '部署未完成。请检查 SSH、文件上传权限和服务器日志。');
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_running,
    child: Scaffold(
      appBar: AppBar(title: const Text('部署博客')),
      body: SafeArea(
        child: ConsolePage(
          children: [
            Panel(
              child: Form(
                key: _form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SectionTitle(widget.target.name, icon: Icons.dns_outlined),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _address,
                      enabled: !_running,
                      keyboardType: TextInputType.url,
                      decoration: const InputDecoration(
                        labelText: '博客公网地址',
                        hintText: 'http://公网 IP:8080',
                      ),
                      validator: (value) => _publicAddress(value ?? '') == null
                          ? '请填写有效的 HTTP 公网地址和端口'
                          : null,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      '使用 App 自带的部署包。IP 模式开放公开文章阅读。',
                      style: TextStyle(color: context.muted),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('允许 HTTP 后台登录'),
                      subtitle: const Text('适用于公网 IP 和端口。HTTP 不加密登录数据。'),
                      value: _allowHttpAdmin,
                      onChanged: _running || _ready != null
                          ? null
                          : (value) => setState(() => _allowHttpAdmin = value),
                    ),
                    const SizedBox(height: 14),
                    if (_running) const LinearProgressIndicator(),
                    if (_status case final status?) ...[
                      const SizedBox(height: 8),
                      Text(status),
                    ],
                    if (_error case final error?) ...[
                      const SizedBox(height: 8),
                      SelectableText(
                        error,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.end,
                      children: [
                        if (_started != null && _ready == null)
                          OutlinedButton(
                            onPressed: _running
                                ? null
                                : () => _run(connectionOnly: true),
                            child: const Text('重试连接'),
                          ),
                        if (_ready case final address?)
                          FilledButton(
                            onPressed: () => Navigator.of(context).push<void>(
                              MaterialPageRoute(
                                builder: (_) => Scaffold(
                                  appBar: AppBar(title: const Text('博客')),
                                  body: SafeArea(
                                    child: BlogPostsPage(
                                      api: BlogApi(address),
                                      refresh: _refresh,
                                      readingCache: widget.readingCache,
                                      markdownTheme: widget
                                          .deployment
                                          .settings
                                          .value
                                          .markdownTheme,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            child: const Text('阅读博客'),
                          )
                        else
                          FilledButton.icon(
                            onPressed: _running
                                ? null
                                : () => _run(connectionOnly: false),
                            icon: const Icon(Icons.cloud_upload_outlined),
                            label: const Text('上传并部署'),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

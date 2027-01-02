import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel, PlatformException;

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/ui/console_ui.dart';
import '../connections/ssh_client_service.dart';
import 'blog_admin_api.dart';
import 'blog_admin_settings.dart';
import 'blog_api.dart';
import 'blog_scroll_page.dart';
import 'blog_posts_page.dart';
import 'blog_markdown_controller.dart';
import 'blog_markdown_theme.dart';

typedef _SavedPost = ({bool published, bool isPrivate, bool deleted});

class BlogAdminPage extends StatefulWidget {
  const BlogAdminPage({
    super.key,
    required this.api,
    required this.address,
    required this.credentials,
    required this.openSettings,
    required this.onPublishedChange,
    this.writeOnLogin = false,
    this.initialPostId,
    this.loginOnly = false,
    this.markdownTheme,
  });

  final BlogAdminClient? api;
  final Uri? address;
  final BlogAdminStore credentials;
  final VoidCallback openSettings;
  final Future<void> Function(int? id, bool published) onPublishedChange;
  final bool writeOnLogin;
  final int? initialPostId;
  final bool loginOnly;
  final BlogMarkdownTheme Function()? markdownTheme;

  @override
  State<BlogAdminPage> createState() => _BlogAdminPageState();
}

class _BlogAdminPageState extends State<BlogAdminPage> {
  final _form = GlobalKey<FormState>();
  final _username = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  late bool _restoring = widget.api != null && !widget.loginOnly;
  bool _loggedIn = false;
  String? _error;
  Future<List<AdminBlogPost>>? _posts;
  _ArticleFilter _filter = _ArticleFilter.all;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (_loggedIn &&
            widget.initialPostId == null &&
            !_busy &&
            ModalRoute.of(context)?.isCurrent == true) {
          _reload();
        }
      },
    );
    if (_restoring) {
      _restoreSession();
    } else {
      _prefill();
    }
  }

  Future<void> _restoreSession() async {
    var restored = false;
    try {
      restored = await widget.api!.restoreSession();
    } on Exception {
      // Manual login remains available if secure storage cannot be read.
    }
    if (!mounted) return;
    setState(() => _restoring = false);
    if (restored) {
      await _enterAdmin();
    } else {
      await _prefill();
    }
  }

  Future<void> _prefill() async {
    try {
      final saved = await widget.credentials.read();
      final api = widget.api;
      final address = api is BlogBrowserAccess
          ? await (api as BlogBrowserAccess).browserEditor()
          : widget.address;
      if (!mounted || saved.address?.origin != address?.origin) return;
      if (_username.text.isEmpty) _username.text = saved.username;
      if (_password.text.isEmpty) _password.text = saved.password;
    } on Exception {
      // Credentials can still be entered for this session.
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _openWeb(BlogBrowserAccess access) async {
    if (_busy) return;
    setState(() {
      _error = null;
      _busy = true;
    });
    try {
      final address = await access.browserEditor();
      if (!mounted) return;
      if (!await launchUrl(address, mode: LaunchMode.externalApplication)) {
        throw const BlogAdminError('无法打开系统浏览器。');
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _error = _errorMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _login() async {
    if (_busy || !_form.currentState!.validate()) return;
    final api = widget.api!;
    setState(() {
      _busy = true;
      _error = null;
    });
    final username = _username.text.trim();
    final password = _password.text;
    var loggedIn = false;
    try {
      await api.login(username, password);
      if (!mounted) return;
      _password.clear();
      loggedIn = true;
    } on Exception catch (error) {
      if (mounted) {
        setState(() => _error = _errorMessage(error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (mounted && loggedIn) await _enterAdmin();
  }

  Future<void> _enterAdmin() async {
    if (widget.loginOnly) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _loggedIn = true;
      if (widget.initialPostId == null) _posts = widget.api!.posts();
    });
    if (widget.initialPostId case final id?) {
      await _edit(id);
    } else if (widget.writeOnLogin) {
      await _edit(null);
    }
  }

  void _requireLogin() {
    setState(() {
      _loggedIn = false;
      _posts = null;
      _error = const BlogAdminSessionExpired().message;
    });
    _prefill();
  }

  Future<bool> _reauthenticate() async =>
      await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => BlogAdminPage(
            api: widget.api,
            address: widget.address,
            credentials: widget.credentials,
            openSettings: widget.openSettings,
            onPublishedChange: widget.onPublishedChange,
            loginOnly: true,
            markdownTheme: widget.markdownTheme,
          ),
        ),
      ) ==
      true;

  Future<void> _resetPassword(BlogPasswordReset access) async {
    if (_busy || !_form.currentState!.validate()) return;
    final username = _username.text.trim();
    final password = _password.text;
    if (password.runes.length < 6) {
      setState(() => _error = '新密码至少需要 6 位。');
      return;
    }
    final target = access.resetTarget;
    if (target == null) {
      setState(() => _error = '没有匹配的博客部署服务器，请从「部署博客」选择并确认目标。');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('设置或重置管理员密码'),
        content: Text(
          '服务器  ${target.name}\nIP 地址  ${target.host}\n\n重置后，旧的后台登录会话将退出。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await access.resetPassword(context, username, password);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('管理员密码已更新')));
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _error = _errorMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _logout() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.api!.logout();
    } on Exception {
      // The local session is discarded even when the server is unreachable.
    } finally {
      if (mounted) {
        setState(() {
          _loggedIn = false;
          _busy = false;
          _posts = null;
          _filter = _ArticleFilter.all;
          _error = null;
        });
      }
    }
  }

  void _reload({bool? savedAsPublished}) {
    setState(() {
      _error = null;
      if (savedAsPublished != null && _filter != _ArticleFilter.all) {
        _filter = savedAsPublished
            ? _ArticleFilter.published
            : _ArticleFilter.drafts;
      }
      _posts = widget.api!.posts();
    });
  }

  Future<void> _deletePost(AdminBlogPost post) async {
    final id = post.id;
    if (_busy || id == null) return;
    if (!await _confirmDelete(context, post.title) || !mounted || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api!.delete(id);
      await widget.onPublishedChange(id, false);
      if (!mounted) return;
      _reload();
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('文章已删除')));
    } on BlogAdminSessionExpired {
      if (mounted) _requireLogin();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = _errorMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _readPrivate(int id) async {
    final address = widget.address;
    if (_busy || address == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final article = await widget.api!.readArticle(id);
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => BlogArticlePage.authenticated(
            api: BlogApi(address),
            post: article,
            loadImage: widget.api is BlogMediaClient
                ? (widget.api as BlogMediaClient).image
                : null,
            markdownTheme:
                widget.markdownTheme?.call() ?? BlogMarkdownTheme.github,
          ),
        ),
      );
    } on BlogAdminSessionExpired {
      if (mounted) _requireLogin();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = _errorMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit(int? id) async {
    if (_busy) return;
    final api = widget.api!;
    var post = const AdminBlogPost();
    if (id != null) {
      setState(() {
        _busy = true;
        _error = null;
      });
      try {
        post = await api.post(id);
      } on BlogAdminSessionExpired {
        if (mounted) _requireLogin();
        return;
      } on Exception catch (error) {
        if (mounted) setState(() => _error = _errorMessage(error));
        return;
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).removeCurrentSnackBar();
    final saved = await Navigator.of(context).push<_SavedPost>(
      MaterialPageRoute(
        builder: (_) => _PostEditor(
          api: api,
          post: post,
          reauthenticate: _reauthenticate,
          markdownTheme:
              widget.markdownTheme?.call() ?? BlogMarkdownTheme.github,
        ),
      ),
    );
    if (!mounted) return;
    final public = saved == null ? null : saved.published && !saved.isPrivate;
    if (saved != null && (saved.deleted || saved.published || post.published)) {
      await widget.onPublishedChange(post.id, public!);
      if (!mounted) return;
    }
    if (widget.initialPostId != null) {
      Navigator.of(context).pop(public);
      return;
    }
    if (saved != null) {
      _reload(savedAsPublished: saved.deleted ? null : saved.published);
      final message = saved.deleted
          ? '文章已删除'
          : saved.published
          ? (saved.isPrivate ? '私密文章已保存' : (post.published ? '文章已更新' : '文章已发布'))
          : (post.published ? '已转为草稿' : '草稿已保存');
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(
        title: Text(
          widget.loginOnly
              ? '重新登录'
              : widget.initialPostId != null
              ? '编辑文章'
              : (_loggedIn ? '文章管理' : '管理后台'),
        ),
        actions: [
          if (_loggedIn && widget.initialPostId == null)
            IconButton(
              tooltip: '刷新文章',
              onPressed: _busy ? null : () => _reload(),
              icon: const Icon(Icons.refresh_rounded),
            ),
          if (_loggedIn &&
              widget.initialPostId == null &&
              widget.api is BlogBrowserAccess)
            IconButton(
              tooltip: '在浏览器编辑',
              onPressed: _busy
                  ? null
                  : () => _openWeb(widget.api! as BlogBrowserAccess),
              icon: const Icon(Icons.open_in_new_rounded),
            ),
          if (_loggedIn && widget.initialPostId == null)
            IconButton(
              tooltip: '退出登录',
              onPressed: _busy ? null : _logout,
              icon: const Icon(Icons.logout_rounded),
            ),
        ],
      ),
      body: SafeArea(
        child: widget.api == null
            ? Center(
                child: OutlinedButton.icon(
                  onPressed: widget.openSettings,
                  icon: const Icon(Icons.settings_outlined),
                  label: const Text('先配置博客网址'),
                ),
              )
            : _restoring
            ? const Center(child: CircularProgressIndicator())
            : !_loggedIn
            ? _loginForm()
            : widget.initialPostId != null
            ? _openArticleStatus(widget.initialPostId!)
            : _articleList(),
      ),
    ),
  );

  Widget _openArticleStatus(int id) {
    final error = _error;
    if (error == null || _busy) {
      return const Center(child: CircularProgressIndicator());
    }
    return BlogScrollPage(
      children: [
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _ErrorText(error),
              TextButton(onPressed: () => _edit(id), child: const Text('重试')),
            ],
          ),
        ),
      ],
    );
  }

  Widget _loginForm() => BlogScrollPage(
    children: [
      Panel(
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SectionTitle(
                '管理员登录',
                icon: Icons.admin_panel_settings_outlined,
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _username,
                enabled: !_busy,
                autocorrect: false,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(labelText: '管理员账号'),
                validator: (value) =>
                    (value ?? '').trim().isEmpty ? '请输入管理员账号' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _password,
                enabled: !_busy,
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                decoration: const InputDecoration(labelText: '管理员密码'),
                validator: (value) => (value ?? '').isEmpty ? '请输入密码' : null,
                onFieldSubmitted: (_) => _login(),
              ),
              if (_error case final error?) _ErrorText(error),
              const SizedBox(height: 12),
              if (_busy) const LinearProgressIndicator(),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (widget.api case final BlogBrowserAccess access)
                    OutlinedButton(
                      onPressed: _busy ? null : () => _openWeb(access),
                      child: const Text('打开网页登录'),
                    ),
                  FilledButton(
                    onPressed: _busy ? null : () => _login(),
                    child: const Text('登录'),
                  ),
                ],
              ),
              if (widget.api case final BlogPasswordReset access)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: _busy ? null : () => _resetPassword(access),
                    child: const Text('设置或重置管理员密码'),
                  ),
                ),
            ],
          ),
        ),
      ),
    ],
  );

  Widget _articleList() => BlogScrollPage(
    children: [
      Align(
        alignment: Alignment.centerRight,
        child: FilledButton.tonalIcon(
          onPressed: _busy ? null : () => _edit(null),
          icon: const Icon(Icons.edit_outlined, size: 18),
          label: const Text('写文章'),
        ),
      ),
      const SizedBox(height: 8),
      if (_error case final error?) _ErrorText(error),
      if (_busy) const LinearProgressIndicator(),
      FutureBuilder(
        future: _posts,
        builder: (context, result) {
          if (result.connectionState != ConnectionState.done &&
              !result.hasData) {
            return const LinearProgressIndicator();
          }
          if (result.hasError) {
            final expired = result.error is BlogAdminSessionExpired;
            return Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _ErrorText(_errorMessage(result.error!)),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : (expired ? _requireLogin : () => _reload()),
                    child: Text(expired ? '重新登录' : '重试'),
                  ),
                ],
              ),
            );
          }
          final posts = result.data ?? const <AdminBlogPost>[];
          final visible = posts.where(_filter.matches).toList();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final filter in _ArticleFilter.values)
                    ChoiceChip(
                      label: Text(
                        '${filter.label} ${posts.where(filter.matches).length}',
                      ),
                      selected: filter == _filter,
                      showCheckmark: false,
                      onSelected: _busy
                          ? null
                          : (_) => setState(() => _filter = filter),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              if (result.connectionState != ConnectionState.done)
                const LinearProgressIndicator(),
              if (visible.isEmpty)
                Panel(child: Text(_filter.emptyMessage))
              else
                Panel(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Column(
                    children: [
                      for (final (index, post) in visible.indexed) ...[
                        if (index > 0) Divider(height: 1, color: context.rule),
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            post.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: _ArticleStatus(post),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (post.isPrivate &&
                                  post.published &&
                                  post.id != null)
                                IconButton(
                                  tooltip: '阅读 ${post.title}',
                                  onPressed: _busy
                                      ? null
                                      : () => _readPrivate(post.id!),
                                  icon: const Icon(
                                    Icons.visibility_outlined,
                                    size: 19,
                                  ),
                                  visualDensity: VisualDensity.compact,
                                ),
                              IconButton(
                                tooltip: '编辑 ${post.title}',
                                onPressed: _busy ? null : () => _edit(post.id),
                                icon: const Icon(Icons.edit_outlined, size: 19),
                                visualDensity: VisualDensity.compact,
                              ),
                              if (post.id != null)
                                IconButton(
                                  tooltip: '删除 ${post.title}',
                                  onPressed: _busy
                                      ? null
                                      : () => _deletePost(post),
                                  color: context.colors.error,
                                  icon: const Icon(
                                    Icons.delete_outline_rounded,
                                    size: 19,
                                  ),
                                  visualDensity: VisualDensity.compact,
                                ),
                            ],
                          ),
                          onTap: _busy ? null : () => _edit(post.id),
                        ),
                      ],
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    ],
  );
}

enum _ArticleFilter {
  all('全部', '还没有文章，可以从「写文章」开始。'),
  published('已发布', '还没有已发布的文章。'),
  drafts('草稿', '还没有草稿。');

  const _ArticleFilter(this.label, this.emptyMessage);
  final String label;
  final String emptyMessage;

  bool matches(AdminBlogPost post) => switch (this) {
    all => true,
    published => post.published,
    drafts => !post.published,
  };
}

class _ArticleStatus extends StatelessWidget {
  const _ArticleStatus(this.post);

  final AdminBlogPost post;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelSmall;
    final (background, foreground) = post.published
        ? (const Color(0xFFE8F5E9), const Color(0xFF2B623B))
        : (const Color(0xFFFFF3DA), const Color(0xFF805100));
    return Padding(
      padding: const EdgeInsets.only(top: 5),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: context.isDark ? context.tint(foreground) : background,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              child: Text(
                post.published ? '已发布' : '草稿',
                style: style?.copyWith(color: context.tone(foreground)),
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              color: post.isPrivate
                  ? context.tint(const Color(0xFF805100))
                  : context.colors.surfaceContainerLow,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    post.isPrivate
                        ? Icons.lock_outline_rounded
                        : Icons.public_rounded,
                    size: 12,
                    color: post.isPrivate
                        ? context.tone(const Color(0xFF805100))
                        : context.muted,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    post.isPrivate ? '私密' : '公开',
                    style: style?.copyWith(
                      color: post.isPrivate
                          ? context.tone(const Color(0xFF805100))
                          : context.muted,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (post.category.isNotEmpty)
            Text(post.category, style: style?.copyWith(color: context.muted)),
        ],
      ),
    );
  }
}

class _PostEditor extends StatefulWidget {
  const _PostEditor({
    required this.api,
    required this.post,
    required this.reauthenticate,
    required this.markdownTheme,
  });

  final BlogAdminClient api;
  final AdminBlogPost post;
  final Future<bool> Function() reauthenticate;
  final BlogMarkdownTheme markdownTheme;

  @override
  State<_PostEditor> createState() => _PostEditorState();
}

class _PostEditorState extends State<_PostEditor> {
  final _form = GlobalKey<FormState>();
  final _requestId = _newRequestId();
  late final _title = TextEditingController(text: widget.post.title);
  late final _category = TextEditingController(text: widget.post.category);
  late final _summary = TextEditingController(text: widget.post.summary);
  late BlogMarkdownTheme _theme =
      widget.post.markdownTheme ?? widget.markdownTheme;
  late final _body = BlogMarkdownController(
    text: widget.post.body,
    markdownTheme: _theme,
  );
  late bool _isPrivate = widget.post.isPrivate;
  bool _busy = false;
  bool _needsLogin = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _category.dispose();
    _summary.dispose();
    _body.dispose();
    super.dispose();
  }

  static const _files = MethodChannel('server_console/blog_files');

  Future<void> _preview() async {
    if (_busy || _needsLogin) return;
    final api = widget.api as BlogMediaClient;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final post = await api.preview(_title.text, _body.text);
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => BlogArticlePage.authenticated(
            api: BlogApi(api.readerHome),
            post: post,
            markdownTheme: _theme,
            loadImage: api.image,
          ),
        ),
      );
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _needsLogin = error is BlogAdminSessionExpired;
          _error = _errorMessage(error);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _fileAction({required bool export}) async {
    if (_busy || _needsLogin) return;
    final api = widget.api as BlogMediaClient;
    setState(() {
      _busy = true;
      _error = null;
    });
    final offset = _body.selection.isValid
        ? _body.selection.end
        : _body.text.length;
    try {
      if (export) {
        final id = widget.post.id!;
        final bytes = await api.exportZip(id);
        if (!mounted) return;
        final saved = await _files.invokeMethod<bool>('saveZip', {
          'name': 'article-$id.zip',
          'bytes': bytes,
        });
        if (mounted && saved == true) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('已导出上次保存的文章和图片')));
        }
      } else {
        final bytes = await _files.invokeMethod<Uint8List>('pickImage');
        if (bytes == null || !mounted) return;
        final url = await api.uploadImage(bytes);
        if (!mounted) return;
        final md = '\n\n![图片描述]($url)\n\n';
        if (_body.text.length + md.length > 100000) {
          throw const BlogAdminError('文章过长，请先缩短正文。');
        }
        _body.value = TextEditingValue(
          text: _body.text.replaceRange(offset, offset, md),
          selection: TextSelection.collapsed(offset: offset + md.length),
        );
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _needsLogin = error is BlogAdminSessionExpired;
          _error = error is PlatformException
              ? error.message
              : _errorMessage(error);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save({required bool publish}) async {
    if (_busy || _needsLogin || !_form.currentState!.validate()) return;
    if (publish && _body.text.trim().isEmpty) {
      setState(() => _error = '发布前请填写正文。');
      return;
    }
    if (!publish && widget.post.published) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('将文章撤回为草稿？'),
          content: const Text('撤回后，公开博客将隐藏这篇文章。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('撤回'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true || _busy) return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.save(
        AdminBlogPost(
          id: widget.post.id,
          title: _title.text.trim(),
          category: _category.text.trim(),
          summary: _summary.text.trim(),
          body: _body.text,
          markdownTheme: _theme,
          isPrivate: _isPrivate,
        ),
        publish: publish,
        requestId: _requestId,
      );
      if (!mounted) return;
      Navigator.pop<_SavedPost>(context, (
        published: publish,
        isPrivate: _isPrivate,
        deleted: false,
      ));
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _needsLogin = error is BlogAdminSessionExpired;
          _error = _errorMessage(error);
        });
      }
    }
  }

  Future<void> _delete() async {
    final id = widget.post.id;
    if (_busy || _needsLogin || id == null) return;
    if (!await _confirmDelete(context, widget.post.title) ||
        !mounted ||
        _busy) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.delete(id);
      if (!mounted) return;
      Navigator.pop<_SavedPost>(context, (
        published: false,
        isPrivate: _isPrivate,
        deleted: true,
      ));
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _needsLogin = error is BlogAdminSessionExpired;
          _error = _errorMessage(error);
        });
      }
    }
  }

  Future<void> _signInAgain() async {
    if (await widget.reauthenticate() && mounted) {
      setState(() {
        _needsLogin = false;
        _error = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      backgroundColor: context.paper,
      appBar: AppBar(
        title: Text(widget.post.id == null ? '写文章' : '编辑文章'),
        backgroundColor: context.paper,
        actions: [
          if (widget.api is BlogMediaClient)
            IconButton(
              tooltip: '预览正文',
              onPressed: _busy || _needsLogin ? null : _preview,
              icon: const Icon(Icons.visibility_outlined),
            ),
          if (widget.post.id != null && widget.api is BlogMediaClient)
            IconButton(
              tooltip: '导出上次保存的 ZIP',
              onPressed: _busy || _needsLogin
                  ? null
                  : () => _fileAction(export: true),
              icon: const Icon(Icons.file_download_outlined),
            ),
          if (widget.post.id != null)
            IconButton(
              tooltip: '删除文章',
              color: context.colors.error,
              onPressed: _busy || _needsLogin ? null : _delete,
              icon: const Icon(Icons.delete_outline_rounded),
            ),
        ],
      ),
      body: SafeArea(
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: BlogScrollPage(
                  children: [
                    TextFormField(
                      controller: _title,
                      enabled: !_busy,
                      maxLength: 120,
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(
                            color: context.ink,
                            fontWeight: FontWeight.w700,
                          ),
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                        labelText: '标题',
                        hintText: '输入文章标题',
                        counterText: '',
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        disabledBorder: InputBorder.none,
                        floatingLabelBehavior: FloatingLabelBehavior.always,
                        contentPadding: EdgeInsets.symmetric(vertical: 12),
                      ),
                      validator: (value) =>
                          (value ?? '').trim().isEmpty ? '请输入标题' : null,
                    ),
                    Divider(height: 1, color: context.rule),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: _VisibilityPicker(
                        isPrivate: _isPrivate,
                        onChanged: _busy
                            ? null
                            : (value) => setState(() => _isPrivate = value),
                      ),
                    ),
                    ExpansionTile(
                      leading: const Icon(Icons.sell_outlined, size: 18),
                      title: ValueListenableBuilder<TextEditingValue>(
                        valueListenable: _category,
                        builder: (_, value, _) => Text(
                          value.text.trim().isEmpty
                              ? '分类与摘要'
                              : '分类与摘要 · ${value.text.trim()}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      tilePadding: EdgeInsets.zero,
                      textColor: context.accent,
                      collapsedTextColor: context.muted,
                      collapsedIconColor: context.muted,
                      shape: const Border(),
                      collapsedShape: const Border(),
                      childrenPadding: const EdgeInsets.only(bottom: 14),
                      children: [
                        TextFormField(
                          controller: _category,
                          enabled: !_busy,
                          maxLength: 640,
                          maxLines: 2,
                          minLines: 1,
                          decoration: const InputDecoration(
                            labelText: '分类',
                            hintText: '用空格或逗号分隔分类',
                            counterText: '',
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _summary,
                          enabled: !_busy,
                          maxLength: 240,
                          maxLines: 2,
                          decoration: const InputDecoration(labelText: '摘要'),
                        ),
                      ],
                    ),
                    Divider(height: 1, color: context.rule),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButton<BlogMarkdownTheme>(
                            isExpanded: true,
                            value: _theme,
                            hint: const Text('文章主题'),
                            items: [
                              for (final theme in BlogMarkdownTheme.values)
                                DropdownMenuItem(
                                  value: theme,
                                  child: Text(theme.label),
                                ),
                            ],
                            onChanged: _busy
                                ? null
                                : (theme) {
                                    if (theme != null) {
                                      setState(() {
                                        _theme = theme;
                                        _body.markdownTheme = theme;
                                      });
                                    }
                                  },
                          ),
                        ),
                        if (widget.api is BlogMediaClient)
                          TextButton.icon(
                            onPressed: _busy || _needsLogin
                                ? null
                                : () => _fileAction(export: false),
                            icon: const Icon(
                              Icons.add_photo_alternate_outlined,
                            ),
                            label: const Text('图片'),
                          ),
                      ],
                    ),
                    TextFormField(
                      controller: _body,
                      enabled: !_busy,
                      minLines: 8,
                      maxLines: null,
                      maxLength: 100000,
                      keyboardType: TextInputType.multiline,
                      strutStyle: const StrutStyle(forceStrutHeight: false),
                      style: _theme.body(context),
                      decoration: const InputDecoration(
                        labelText: '正文',
                        hintText: '开始写正文，支持 Markdown',
                        counterText: '',
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        disabledBorder: InputBorder.none,
                        floatingLabelBehavior: FloatingLabelBehavior.always,
                        contentPadding: EdgeInsets.symmetric(vertical: 12),
                      ),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: context.rule),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_error case final error?) _ErrorText(error),
                    if (_busy) const LinearProgressIndicator(),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (_needsLogin)
                          TextButton(
                            onPressed: _signInAgain,
                            child: const Text('重新登录'),
                          ),
                        TextButton(
                          onPressed: _busy || _needsLogin
                              ? null
                              : () => _save(publish: false),
                          child: Text(widget.post.published ? '转为草稿' : '保存草稿'),
                        ),
                        TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: context.tone(
                              const Color(0xFF176957),
                            ),
                          ),
                          onPressed: _busy || _needsLogin
                              ? null
                              : () => _save(publish: true),
                          child: Text(
                            widget.post.published
                                ? '更新文章'
                                : (_isPrivate ? '保存为私密文章' : '发布文章'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _VisibilityPicker extends StatelessWidget {
  const _VisibilityPicker({required this.isPrivate, required this.onChanged});

  final bool isPrivate;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 12,
    runSpacing: 6,
    children: [
      Text(
        '可见范围',
        style: Theme.of(context).textTheme.bodyMedium
            ?.copyWith(color: context.muted),
      ),
      DecoratedBox(
        decoration: BoxDecoration(
          color: context.colors.surfaceContainerLow,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final private in [false, true]) _option(context, private),
            ],
          ),
        ),
      ),
    ],
  );

  Widget _option(BuildContext context, bool private) {
    final selected = isPrivate == private;
    final color = private ? const Color(0xFF805100) : context.accent;
    final foreground = selected ? context.tone(color) : context.muted;
    return ChoiceChip(
      label: Text(private ? '私密' : '公开'),
      avatar: Icon(
        private ? Icons.lock_outline_rounded : Icons.public_rounded,
        color: foreground,
        size: 16,
      ),
      selected: selected,
      showCheckmark: false,
      onSelected: onChanged == null ? null : (_) => onChanged!(private),
      labelStyle: Theme.of(context).textTheme.labelMedium?.copyWith(
        color: foreground,
        fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
      ),
      backgroundColor: Colors.transparent,
      selectedColor: context.tint(color),
      disabledColor: Colors.transparent,
      side: BorderSide.none,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      labelPadding: const EdgeInsetsDirectional.only(start: 2, end: 3),
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.padded,
    );
  }
}

Future<bool> _confirmDelete(BuildContext context, String title) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: Icon(Icons.delete_outline_rounded, color: context.colors.error),
        title: const Text('删除文章？'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            const Text('删除后文章内容将无法恢复。'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: context.colors.error,
              foregroundColor: context.colors.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    ) ??
    false;

class _ErrorText extends StatelessWidget {
  const _ErrorText(this.error);

  final String error;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Text(
      error,
      style: TextStyle(color: Theme.of(context).colorScheme.error),
    ),
  );
}

String _errorMessage(Object error) => switch (error) {
  BlogAdminError(:final message) ||
  SshConnectionException(:final message) => message,
  _ => '无法连接博客后台，请检查网络和服务器状态。',
};

String _newRequestId() {
  final random = Random.secure();
  return base64UrlEncode(List.generate(24, (_) => random.nextInt(256)));
}

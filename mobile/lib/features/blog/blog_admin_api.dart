import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/widgets.dart';

import '../connections/server_profile.dart';
import 'blog_admin_settings.dart';
import 'blog_api.dart';
import 'blog_markdown_theme.dart';
import 'blog_settings.dart';
import 'blog_ssh_access.dart';

abstract interface class BlogAdminClient {
  Future<bool> restoreSession();
  Future<void> login(String username, String password);
  Future<void> logout();
  Future<List<AdminBlogPost>> posts();
  Future<AdminBlogPost> post(int id);
  Future<BlogPost> readArticle(int id);
  Future<void> delete(int id);
  Future<void> save(
    AdminBlogPost post, {
    required bool publish,
    String? requestId,
  });
}

abstract interface class BlogMediaClient {
  Uri get readerHome;
  Future<BlogPost> preview(String title, String body);
  Future<String> uploadImage(Uint8List bytes);
  Future<Uint8List> exportZip(int id);
  Future<Uint8List> image(String name);
}

abstract interface class BlogBrowserAccess {
  Future<Uri> browserEditor();
}

abstract interface class BlogPasswordReset {
  ServerProfile? get resetTarget;
  Future<void> resetPassword(
    BuildContext context,
    String username,
    String password,
  );
}

class BlogAdminApi
    implements
        BlogAdminClient,
        BlogMediaClient,
        BlogBrowserAccess,
        BlogPasswordReset {
  BlogAdminApi({
    required this.settings,
    required this.access,
    this.adminSettings = const BlogAdminStore(),
  });

  final BlogSettings settings;
  final BlogSshAccess access;
  final BlogAdminStore adminSettings;
  static final _tokenFormat = RegExp(r'^[A-Za-z0-9_-]{43}$');
  static const _sessionLifetime = Duration(hours: 12);
  SavedBlogAdminSession? _session;

  Uri? get _blogRoot =>
      settings.address == null ? null : BlogApi(settings.address!).home;

  Uri _adminRoot(Uri? configured) {
    final site = configured ?? settings.address;
    if (site == null ||
        (configured == null &&
            site.scheme == 'http' &&
            !settings.allowHttpAdmin)) {
      throw const BlogAdminError('请在「博客设置」填写 HTTP 或 HTTPS 管理后台网址。');
    }
    final siteRoot = site.replace(
      path: site.path.replaceFirst(RegExp(r'/admin(?:/.*)?$'), ''),
    );
    return BlogApi(siteRoot).home;
  }

  @override
  Future<Uri> browserEditor() async =>
      _adminRoot((await adminSettings.read()).address).resolve('admin');

  @override
  Future<bool> restoreSession() async {
    _session = null;
    final saved = await adminSettings.readSession();
    if (saved == null) return false;
    final configured = await adminSettings.read();
    final root = _adminRoot(configured.address);
    if (saved.blog != _blogRoot ||
        saved.root != root ||
        saved.configuredUsername != configured.username ||
        !_tokenFormat.hasMatch(saved.token) ||
        !DateTime.now().isBefore(saved.expiresAt)) {
      await _forgetSession(saved.token);
      return false;
    }
    _session = saved;
    return true;
  }

  @override
  Future<void> login(String username, String password) async {
    final configured = await adminSettings.read();
    final root = _adminRoot(configured.address);
    final expiresAt = DateTime.now().add(_sessionLifetime);
    final result = await _request(
      'login',
      root: root,
      data: {'username': username, 'password': password},
    );
    final token = result['token'];
    if (token is! String || !_tokenFormat.hasMatch(token)) {
      throw const BlogAdminError('博客后台没有返回有效的登录会话。');
    }
    final session = SavedBlogAdminSession(
      blog: _blogRoot,
      root: root,
      configuredUsername: configured.username,
      token: token,
      expiresAt: expiresAt,
    );
    _session = session;
    try {
      await adminSettings.saveSession(session);
    } on Exception {
      // The current route can still use the in-memory session.
    }
  }

  @override
  Future<void> logout() async {
    final session = _session;
    if (session == null) return;
    try {
      await _request('logout', data: const {});
    } finally {
      await _forgetSession(session.token);
    }
  }

  Future<void> _forgetSession(String token) async {
    if (_session?.token == token) _session = null;
    try {
      if ((await adminSettings.readSession())?.token == token) {
        await adminSettings.deleteSession();
      }
    } on Exception {
      // A server-rejected token cannot authorize another request.
    }
  }

  @override
  Future<List<AdminBlogPost>> posts() async {
    final result = await _request('posts');
    return (result['posts'] as List)
        .map((post) => AdminBlogPost.fromJson(post as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<AdminBlogPost> post(int id) async =>
      AdminBlogPost.fromJson(await _request('posts/$id'));

  @override
  Future<BlogPost> readArticle(int id) async =>
      BlogPost(await _request('posts/$id/read'));

  @override
  Future<void> delete(int id) async {
    await _request('posts/$id/delete', data: const {});
  }

  @override
  Future<void> save(
    AdminBlogPost post, {
    required bool publish,
    String? requestId,
  }) async {
    final id = post.id;
    final collection = post.isPrivate ? 'private-posts' : 'posts';
    await _request(
      id == null ? collection : '$collection/$id',
      data: {
        'title': post.title,
        'category': post.category,
        'summary': post.summary,
        'body': post.body,
        'action': publish ? 'publish' : 'draft',
        'visibility': post.isPrivate ? 'private' : 'public',
        if (post.markdownTheme != null)
          'markdown_theme': post.markdownTheme!.name,
        if (id == null && requestId != null) 'request_id': requestId,
      },
    );
  }

  @override
  ServerProfile? get resetTarget => access.boundTarget(settings);

  @override
  Future<void> resetPassword(
    BuildContext context,
    String username,
    String password,
  ) async {
    if (username.trim().isEmpty ||
        username.length > 64 ||
        password.runes.length < 6) {
      throw const BlogAdminError('请输入管理员账号和至少 6 位的新密码。');
    }
    final site = settings.address;
    final target = resetTarget;
    if (site == null || target == null) {
      throw const BlogAdminError('没有匹配的博客部署服务器。请从「部署博客」选择并确认目标。');
    }
    await access.withClient(context, target, (client) async {
      if (site.scheme == 'http') await _checkManagedPort(client, site.port);
      final session = await client
          .execute(r'''
set -eu
root="$HOME/.personal-blog-native"
IFS= read -r release < "$root/runtime/state/current"
BLOG_DATA_DIR="$root/data/database"
if [ -f "$root/data/blog.sqlite3" ] && [ ! -f "$BLOG_DATA_DIR/blog.sqlite3" ]; then
    BLOG_DATA_DIR="$root/data"
fi
export BLOG_DATA_DIR PYTHONDONTWRITEBYTECODE=1
exec "$release/venv/bin/python" "$release/app.py" admin-reset
''')
          .timeout(const Duration(seconds: 15));
      try {
        final stderr = utf8.decoder.bind(session.stderr).join();
        final stdout = session.stdout.drain<void>();
        session.stdin.add(
          Uint8List.fromList(
            utf8.encode(
              jsonEncode({'username': username.trim(), 'password': password}),
            ),
          ),
        );
        await Future.wait<void>([
          session.stdin.close().then<void>((_) {}),
          stdout,
          session.done,
        ]).timeout(const Duration(seconds: 20));
        final message = (await stderr).trim();
        if (session.exitCode != 0 || session.exitSignal != null) {
          throw BlogAdminError(
            message.contains("invalid choice") || message.isEmpty
                ? '无法重置管理员密码，请先更新服务器上的博客服务。'
                : message,
          );
        }
      } finally {
        session.close();
      }
    });
    _session = null;
    try {
      final saved = await adminSettings.readSession();
      if (saved != null && saved.blog == _blogRoot) {
        await _forgetSession(saved.token);
      }
    } on Exception {
      // The server already revoked sessions during the reset.
    }
  }

  Future<void> _checkManagedPort(SSHClient client, int port) async {
    final result = await client
        .runWithResult(r'''
set -eu
root="$HOME/.personal-blog-native"
IFS= read -r release < "$root/runtime/state/current"
cat "$release/port"
''')
        .timeout(const Duration(seconds: 8));
    if (result.exitCode != 0 || utf8.decode(result.stdout).trim() != '$port') {
      throw const BlogAdminError('当前 SSH 服务器的博客端口与已配置的网址不匹配。');
    }
  }

  @override
  Uri get readerHome => settings.address!;

  @override
  Future<BlogPost> preview(String title, String body) async {
    final result = await _request('preview', data: {'body': body});
    return BlogPost({
      ...result,
      'id': 0,
      'title': title.trim().isEmpty ? '未命名文章' : title,
    });
  }

  @override
  Future<String> uploadImage(Uint8List bytes) async {
    final json = await _request('images', upload: bytes);
    final url = json['url'];
    if (url is! String ||
        !RegExp(r'^/media/[a-f0-9]{64}\.(jpg|png|webp)$').hasMatch(url)) {
      throw const BlogAdminError('博客返回了无效的图片地址。');
    }
    return url;
  }

  @override
  Future<Uint8List> exportZip(int id) async =>
      (await _request('posts/$id/export', binary: true))['bytes'] as Uint8List;

  @override
  Future<Uint8List> image(String name) async =>
      (await _request('images/$name', binary: true))['bytes'] as Uint8List;

  Future<List<BlogEntry>> timeline() async =>
      BlogEntry.decode(await _request('timeline'));

  Future<void> saveEntry(Map<String, dynamic> data) async {
    await _request('timeline', data: data);
  }

  Future<Map<String, dynamic>> _request(
    String path, {
    Uri? root,
    Map<String, dynamic>? data,
    Uint8List? upload,
    bool binary = false,
  }) async {
    final session = root == null ? _session : null;
    final site = root ?? session?.root;
    if (site == null) throw const BlogAdminSessionExpired();
    if (session != null && !DateTime.now().isBefore(session.expiresAt)) {
      await _forgetSession(session.token);
      throw const BlogAdminSessionExpired();
    }
    final endpoint = site.resolve('api/v1/admin/$path');
    final body = data == null ? null : jsonEncode(data);
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      return await (() async {
        final request = await client.openUrl(
          body == null && upload == null ? 'GET' : 'POST',
          endpoint,
        );
        request.followRedirects = false;
        if (session != null) {
          request.headers.set('Authorization', 'Bearer ${session.token}');
        }
        if (upload != null) {
          request.headers.contentType = ContentType.binary;
          request.contentLength = upload.length;
          request.add(upload);
        } else if (body != null) {
          request.headers.contentType = ContentType.json;
          request.add(utf8.encode(body));
        }
        final response = await request.close();
        if (binary && response.statusCode == 200) {
          final bytes = BytesBuilder(copy: false);
          await for (final chunk in response) {
            if (bytes.length + chunk.length > 32 * 1024 * 1024) {
              throw const BlogAdminError('文件超过 32 MB，请在网页后台导出。');
            }
            bytes.add(chunk);
          }
          return <String, dynamic>{'bytes': bytes.takeBytes()};
        }
        if ((binary || upload != null) && response.statusCode == 404) {
          throw const BlogAdminError('资源不存在或博客服务需要更新。');
        }
        final responseBody = await utf8.decoder.bind(response).join();
        if (session != null && response.statusCode == HttpStatus.unauthorized) {
          await _forgetSession(session.token);
          throw const BlogAdminSessionExpired();
        }
        if (response.statusCode == HttpStatus.notFound &&
            path.startsWith('private-posts')) {
          throw const BlogAdminError('无法保存私密文章，请确认博客服务已更新。');
        }
        if (response.statusCode == HttpStatus.notFound &&
            path.endsWith('/delete')) {
          throw const BlogAdminError('无法删除文章，请确认博客服务已更新并刷新文章列表。');
        }
        return _decode(response.statusCode, responseBody);
      })().timeout(const Duration(seconds: 20));
    } finally {
      client.close(force: true);
    }
  }

  Map<String, dynamic> _decode(int status, String body) {
    Map<String, dynamic>? result;
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) result = decoded;
    } on FormatException {
      // Gateways can return an HTML error page instead of JSON.
    }
    if (status == 204) return const {};
    if (status >= 200 && status < 300 && result != null) return result;
    throw BlogAdminError(
      result?['error'] as String? ?? '博客后台请求失败（HTTP $status）。',
    );
  }
}

class BlogAdminError implements Exception {
  const BlogAdminError(this.message);

  final String message;
}

class BlogAdminSessionExpired extends BlogAdminError {
  const BlogAdminSessionExpired() : super('登录已失效，请重新登录。');
}

class AdminBlogPost {
  const AdminBlogPost({
    this.id,
    this.title = '',
    this.category = '',
    this.summary = '',
    this.body = '',
    this.published = false,
    this.isPrivate = false,
    this.markdownTheme,
  });

  factory AdminBlogPost.fromJson(Map<String, dynamic> json) => AdminBlogPost(
    id: json['id'] as int,
    title: json['title'] as String,
    category: (json['category_input'] ?? json['category']) as String? ?? '',
    summary: json['summary'] as String? ?? '',
    body: json['body'] as String? ?? '',
    published: json['published_at'] != null,
    isPrivate: json['visibility'] == 'private',
    markdownTheme: BlogMarkdownTheme.tryParse(json['markdown_theme']),
  );

  final int? id;
  final String title;
  final String category;
  final String summary;
  final String body;
  final bool published;
  final bool isPrivate;
  final BlogMarkdownTheme? markdownTheme;
}

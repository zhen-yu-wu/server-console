import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'blog_settings.dart';

class BlogAdminSettings {
  const BlogAdminSettings({
    this.address,
    this.username = '',
    this.password = '',
  });

  final Uri? address;
  final String username;
  final String password;
}

class SavedBlogAdminSession {
  const SavedBlogAdminSession({
    required this.blog,
    required this.root,
    required this.configuredUsername,
    required this.token,
    required this.expiresAt,
  });

  final Uri? blog;
  final Uri root;
  final String configuredUsername;
  final String token;
  final DateTime expiresAt;
}

class BlogAdminStore {
  const BlogAdminStore();

  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(storageNamespace: 'blog_admin_credentials'),
  );
  static const _key = 'blog-admin-settings';
  static const _sessionKey = 'blog-admin-session';

  Future<BlogAdminSettings> read() async {
    final stored = await _storage.read(key: _key);
    if (stored == null) return const BlogAdminSettings();
    final fields = jsonDecode(stored) as Map<String, dynamic>;
    return BlogAdminSettings(
      address: parseBlogAddress(fields['address'] as String? ?? ''),
      username: fields['username'] as String? ?? '',
      password: fields['password'] as String? ?? '',
    );
  }

  Future<void> save(BlogAdminSettings settings) {
    if (settings.address == null) return _storage.delete(key: _key);
    return _storage.write(
      key: _key,
      value: jsonEncode({
        'address': settings.address.toString(),
        'username': settings.username,
        'password': settings.password,
      }),
    );
  }

  Future<SavedBlogAdminSession?> readSession() async {
    final stored = await _storage.read(key: _sessionKey);
    if (stored == null) return null;
    try {
      final fields = jsonDecode(stored);
      if (fields is! Map<String, dynamic>) return null;
      final root = parseBlogAddress(fields['root'] as String? ?? '');
      final expiresAt = DateTime.tryParse(fields['expiresAt'] as String? ?? '');
      final token = fields['token'];
      if (root == null || expiresAt == null || token is! String) return null;
      return SavedBlogAdminSession(
        blog: parseBlogAddress(fields['blog'] as String? ?? ''),
        root: root,
        configuredUsername: fields['configuredUsername'] as String? ?? '',
        token: token,
        expiresAt: expiresAt,
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  Future<void> saveSession(SavedBlogAdminSession session) => _storage.write(
    key: _sessionKey,
    value: jsonEncode({
      'blog': session.blog?.toString(),
      'root': session.root.toString(),
      'configuredUsername': session.configuredUsername,
      'token': session.token,
      'expiresAt': session.expiresAt.toUtc().toIso8601String(),
    }),
  );

  Future<void> deleteSession() => _storage.delete(key: _sessionKey);
}

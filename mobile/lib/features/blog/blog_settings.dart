import '../../core/storage/record_controller.dart';
import '../../core/storage/record_store.dart';
import 'blog_markdown_theme.dart';

const blogModuleId = 'blog';

Uri? parseBlogAddress(String value) {
  final address = Uri.tryParse(value.trim());
  if (address == null ||
      !const {'http', 'https'}.contains(address.scheme) ||
      address.host.isEmpty ||
      address.authority.contains('@') ||
      address.port <= 0 ||
      address.port > 65535) {
    return null;
  }
  return address;
}

class BlogSettings {
  const BlogSettings({
    required this.name,
    required this.address,
    this.sshServerId,
    this.sshServerAddress,
    this.sshUsername,
    this.allowHttpAdmin = false,
    this.markdownTheme = BlogMarkdownTheme.github,
  });

  final String name;
  final Uri? address;
  final String? sshServerId;
  final String? sshServerAddress;
  final String? sshUsername;
  final bool allowHttpAdmin;
  final BlogMarkdownTheme markdownTheme;

  String get title => name.isEmpty ? '博客' : name;

  static BlogSettings fromJson(RecordJson json) => BlogSettings(
    name: json['name'] as String? ?? '',
    address: parseBlogAddress(json['address'] as String? ?? ''),
    sshServerId: json['sshServerId'] as String?,
    sshServerAddress: json['sshServerAddress'] as String?,
    sshUsername: json['sshUsername'] as String?,
    allowHttpAdmin: json['allowHttpAdmin'] == true,
    markdownTheme: BlogMarkdownTheme.fromName(json['markdownTheme']),
  );

  RecordJson toJson() => {
    'name': name,
    if (markdownTheme != BlogMarkdownTheme.github)
      'markdownTheme': markdownTheme.name,
    'address': address?.toString(),
    if (sshServerId != null) 'sshServerId': sshServerId,
    if (sshServerAddress != null) 'sshServerAddress': sshServerAddress,
    if (sshUsername != null) 'sshUsername': sshUsername,
    if (allowHttpAdmin) 'allowHttpAdmin': true,
  };
}

class BlogSettingsController extends RecordController<BlogSettings> {
  BlogSettingsController(RecordStore store)
    : super(
        store: store,
        collection: 'blog_settings',
        decode: BlogSettings.fromJson,
        encode: (record) => record.toJson(),
        idOf: (_) => 'main',
      );

  BlogSettings get value => items.isEmpty
      ? const BlogSettings(name: '', address: null)
      : items.single;

  Future<void> setMarkdownTheme(BlogMarkdownTheme theme) => save(
    BlogSettings(
      name: value.name,
      address: value.address,
      sshServerId: value.sshServerId,
      sshServerAddress: value.sshServerAddress,
      sshUsername: value.sshUsername,
      allowHttpAdmin: value.allowHttpAdmin,
      markdownTheme: theme,
    ),
  );
}

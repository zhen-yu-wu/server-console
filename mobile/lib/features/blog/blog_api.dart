import 'dart:convert';
import 'dart:io';

import 'blog_markdown_theme.dart';

class BlogPost {
  BlogPost(Map<String, dynamic> json)
    : id = json['id'] as int,
      title = json['title'] as String,
      summary = json['summary'] as String? ?? '',
      category = json['category'] as String? ?? '',
      categoryTone = json['category_tone'] as String?,
      html = json['html'] as String? ?? '',
      isPrivate = json['visibility'] == 'private',
      markdownTheme = BlogMarkdownTheme.tryParse(json['markdown_theme']),
      published = DateTime.fromMillisecondsSinceEpoch(
        (json['published_at'] as int? ?? 0) * 1000,
        isUtc: true,
      ).toLocal();

  final int id;
  final String title;
  final String summary;
  final String category;
  final String? categoryTone;
  final String html;
  final bool isPrivate;
  final BlogMarkdownTheme? markdownTheme;
  final DateTime published;

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'summary': summary,
    'category': category,
    'category_tone': categoryTone,
    'html': html,
    'visibility': isPrivate ? 'private' : 'public',
    if (markdownTheme != null) 'markdown_theme': markdownTheme!.name,
    'published_at': published.millisecondsSinceEpoch ~/ 1000,
  };
}

class BlogHttpException extends HttpException {
  BlogHttpException(this.statusCode) : super('博客接口返回 HTTP $statusCode。');

  final int statusCode;

  bool get isRemoved =>
      statusCode == HttpStatus.notFound || statusCode == HttpStatus.gone;
}

class BlogApi {
  const BlogApi(this.site);

  final Uri site;

  Uri get home => Uri(
    scheme: site.scheme,
    host: site.host,
    port: site.hasPort ? site.port : null,
    path: site.path.endsWith('/') ? site.path : '${site.path}/',
  );

  Uri _endpoint(String path) {
    final base = home.path.replaceFirst(RegExp(r'/+$'), '');
    return home.replace(path: '$base/api/v1/$path');
  }

  Future<({List<BlogPost> posts, int pages})> feed({int page = 1}) async {
    final json = await _get(
      _endpoint('posts').replace(queryParameters: {'page': '$page'}),
    );
    if (json['api'] != 'mountain-blog-v1') {
      throw const FormatException('此地址未提供博客接口。');
    }
    return (
      posts: (json['posts'] as List)
          .map((item) => BlogPost(item as Map<String, dynamic>))
          .toList(),
      pages: json['pages'] as int,
    );
  }

  Future<BlogPost> article(int id) async =>
      BlogPost(await _get(_endpoint('posts/$id')));

  Future<Map<String, dynamic>> _get(Uri address) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      return await (() async {
        final request = await client.getUrl(address);
        request.headers.set(HttpHeaders.acceptHeader, 'application/json');
        final response = await request.close();
        if (response.statusCode != HttpStatus.ok) {
          throw BlogHttpException(response.statusCode);
        }
        var length = 0;
        final body = StringBuffer();
        final bytes = response.map((chunk) {
          length += chunk.length;
          if (length > 8 * 1024 * 1024) throw const FormatException('博客响应过大。');
          return chunk;
        });
        await for (final chunk in utf8.decoder.bind(bytes)) {
          body.write(chunk);
        }
        return jsonDecode(body.toString()) as Map<String, dynamic>;
      })().timeout(const Duration(seconds: 12));
    } finally {
      client.close(force: true);
    }
  }
}

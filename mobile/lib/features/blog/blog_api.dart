import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show compute;

import 'blog_markdown_theme.dart';

Map<String, dynamic> _decodeArticle(String text) =>
    jsonDecode(text) as Map<String, dynamic>;

class BlogPost {
  BlogPost(Map<String, dynamic> json)
    : id = json['id'] as int,
      title = json['title'] as String,
      summary = json['summary'] as String? ?? '',
      category = json['category'] as String? ?? '',
      categoryTone = json['category_tone'] as String?,
      categoryTones = (json['category_tones'] as List? ?? []).cast<String>(),
      html = json['html'] as String? ?? '',
      etag = json['etag'] as String?,
      readingMinutes = json['reading_minutes'] as int?,
      isPrivate = json['visibility'] == 'private',
      markdownTheme = BlogMarkdownTheme.tryParse(json['markdown_theme']),
      published = DateTime.fromMillisecondsSinceEpoch(
        (json['published_at'] as int? ?? 0) * 1000,
        isUtc: true,
      ).toLocal();

  final int id;
  final int? readingMinutes;
  final String? etag;
  final String title;
  final String summary;
  final String category;
  final String? categoryTone;
  final List<String> categoryTones;
  List<String> get categories => category
      .split(RegExp('[,，、]'))
      .map((v) => v.trim())
      .where((v) => v.isNotEmpty)
      .toSet()
      .toList();
  final String html;
  final bool isPrivate;
  final BlogMarkdownTheme? markdownTheme;
  final DateTime published;

  Map<String, Object?> toJson() => {
    'id': id,
    if (etag != null) 'etag': etag,
    'reading_minutes': readingMinutes,
    'title': title,
    'summary': summary,
    'category': category,
    'category_tone': categoryTone,
    'category_tones': categoryTones,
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

  Future<({List<BlogPost> posts, int pages})> feed({
    int page = 1,
    String query = '',
  }) async {
    final json = await _get(
      _endpoint('posts').replace(
        queryParameters: {'page': '$page', if (query.isNotEmpty) 'q': query},
      ),
    );
    if (json['api'] != 'mountain-blog-v1') {
      throw const FormatException('此地址未提供博客接口。');
    }
    if (query.isNotEmpty && json['query'] != query) {
      throw UnsupportedError('请更新博客服务以启用搜索。');
    }
    return (
      posts: (json['posts'] as List)
          .map((item) => BlogPost(item as Map<String, dynamic>))
          .toList(),
      pages: json['pages'] as int,
    );
  }

  Future<List<BlogEntry>> timeline() async =>
      BlogEntry.decode(await _get(_endpoint('timeline')));

  Future<BlogPost> article(int id) async =>
      BlogPost(await _get(_endpoint('posts/$id')));

  Future<BlogPost> revalidate(BlogPost cached) async {
    if (cached.etag == null) return article(cached.id);
    final data = await _get(_endpoint('posts/${cached.id}'), cached: cached);
    return data.isEmpty ? cached : BlogPost(data);
  }

  Future<Map<String, dynamic>> _get(Uri address, {BlogPost? cached}) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      return await (() async {
        final request = await client.getUrl(address);
        request.headers.set(HttpHeaders.acceptHeader, 'application/json');
        if (cached?.etag case final tag?) {
          request.headers.set(HttpHeaders.ifNoneMatchHeader, tag);
        }
        final response = await request.close();
        if (cached != null && response.statusCode == HttpStatus.notModified) {
          await response.drain<void>();
          return <String, dynamic>{};
        }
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
        final text = body.toString();
        final decoded = text.length > 32768
            ? await compute(_decodeArticle, text)
            : _decodeArticle(text);
        if (response.headers.value(HttpHeaders.etagHeader) case final tag?) {
          decoded['etag'] = tag;
        }
        return decoded;
      })().timeout(const Duration(seconds: 12));
    } finally {
      client.close(force: true);
    }
  }
}

class BlogEntry {
  BlogEntry(Map<String, dynamic> json)
    : id = json['id'] as int,
      kind = json['kind'] as String,
      date = DateTime.parse((json['date'] as String).split('+').first),
      title = json['title'] as String,
      note = (json['note'] ?? json['body'] ?? '') as String,
      category = json['category'] as String? ?? '',
      photos = (json['photos'] as List? ?? []).cast<String>(),
      pinned = json['pinned'] == 1,
      isPrivate = json['private'] == 1;
  final int id;
  final String kind, title, note, category;
  final DateTime date;
  final List<String> photos;
  final bool pinned, isPrivate;
  static List<BlogEntry> decode(Map<String, dynamic> json) =>
      (json['entries'] as List)
          .map((e) => BlogEntry(e as Map<String, dynamic>))
          .toList();
}

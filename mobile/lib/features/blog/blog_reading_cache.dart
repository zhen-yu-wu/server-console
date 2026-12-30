import '../../core/storage/record_store.dart';
import 'blog_api.dart';

/// Keeps the last fifteen opened articles across blogs, with a separate key per site.
class BlogReadingCache {
  BlogReadingCache(this._store);

  static const _collection = 'blog_recent_articles';
  static const _limit = 15;

  final RecordStore _store;
  List<_CachedArticle>? _index;
  Future<void> _pending = Future<void>.value();

  String _key(Uri site, int id) => '$site#$id';

  Future<List<BlogPost>> recent(Uri site) async {
    await _pending;
    try {
      return [
        for (final entry in (await _entries()).take(_limit))
          if (entry.site == site.toString()) entry.post,
      ];
    } on Exception {
      return const [];
    }
  }

  Future<BlogPost?> find(Uri site, int id) async {
    if (_index == null && _store is SqliteRecordStore) {
      await _pending;
      try {
        final entry = await _store.readOne(_collection, _key(site, id));
        if (entry == null) return null;
        final post = BlogPost(entry['post'] as Map<String, dynamic>);
        return !post.isPrivate &&
                post.id == id &&
                entry['site'] == site.toString()
            ? post
            : null;
      } on Exception {
        return null;
      } on TypeError {
        return null;
      }
    }
    for (final post in await recent(site)) {
      if (post.id == id) return post;
    }
    return null;
  }

  Future<void> remember(Uri site, BlogPost post) => _enqueue(() async {
    final key = _key(site, post.id);
    if (post.isPrivate) {
      await _store.remove(_collection, key);
      _index?.removeWhere((entry) => entry.key == key);
      return;
    }
    final entries = await _entries();
    final now = DateTime.now().microsecondsSinceEpoch;
    final previous = entries.firstOrNull?.viewedAt;
    final viewedAt = previous != null && previous >= now ? previous + 1 : now;
    await _store.put(_collection, key, {
      'key': key,
      'site': site.toString(),
      'viewedAt': viewedAt,
      'post': post.toJson(),
    });
    entries.removeWhere((entry) => entry.key == key);
    entries.insert(0, _CachedArticle(key, site.toString(), viewedAt, post));
    while (entries.length > _limit) {
      await _store.remove(_collection, entries.last.key);
      entries.removeLast();
    }
  });

  Future<void> forget(Uri site, int id) => _enqueue(() async {
    final key = _key(site, id);
    await _store.remove(_collection, key);
    _index?.removeWhere((entry) => entry.key == key);
  });

  Future<void> _enqueue(Future<void> Function() change) {
    return _pending = _pending.then((_) async {
      try {
        await change();
      } on Exception {
        // Reading can continue without an offline copy.
      }
    });
  }

  Future<List<_CachedArticle>> _entries() async {
    if (_index case final existing?) return existing;
    final entries = <_CachedArticle>[];
    for (final record in await _store.readAll(_collection)) {
      final key = record['key'];
      final site = record['site'];
      final viewedAt = record['viewedAt'];
      final post = record['post'];
      if (key is! String ||
          site is! String ||
          viewedAt is! int ||
          post is! Map<String, dynamic>) {
        continue;
      }
      try {
        final article = BlogPost(post);
        if (!article.isPrivate) {
          entries.add(_CachedArticle(key, site, viewedAt, article));
        }
      } on TypeError {
        // Ignore an invalid cached post without discarding the other entries.
      }
    }
    return _index ??= entries..sort((a, b) => b.viewedAt.compareTo(a.viewedAt));
  }
}

class _CachedArticle {
  const _CachedArticle(this.key, this.site, this.viewedAt, this.post);

  final String key;
  final String site;
  final int viewedAt;
  final BlogPost post;
}

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show compute, mapEquals;
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/ui/console_ui.dart';
import 'blog_api.dart';
import 'blog_admin_api.dart';
import 'blog_timeline.dart';
import 'blog_scroll_page.dart';
import 'blog_quick_menu.dart';
import 'blog_reading_cache.dart';
import 'blog_markdown_theme.dart';

typedef _PostList = ({List<BlogPost> posts, int pages, bool offline});
typedef _Article = ({BlogPost? post, bool offline, bool removed});

class BlogPostsPage extends StatefulWidget {
  const BlogPostsPage({
    super.key,
    required this.api,
    required this.refresh,
    this.adminClient,
    this.onWrite,
    this.readingCache,
    this.onEdit,
    this.markdownTheme = BlogMarkdownTheme.github,
  });

  final BlogApi api;
  final Listenable refresh;
  final VoidCallback? onWrite;
  final BlogAdminClient? Function()? adminClient;
  final BlogMarkdownTheme markdownTheme;
  final BlogReadingCache? readingCache;
  final Future<bool?> Function(BuildContext, int)? onEdit;

  @override
  State<BlogPostsPage> createState() => _BlogPostsPageState();
}

class _BlogPostsPageState extends State<BlogPostsPage> {
  var _tab = 0;
  var _page = 1;
  String _query = '';
  final _search = TextEditingController();
  bool _searching = false;

  late Future<_PostList> _feed;

  @override
  void initState() {
    super.initState();
    _feed = _loadFeed(1);
    widget.refresh.addListener(_reload);
  }

  @override
  void dispose() {
    _search.dispose();
    widget.refresh.removeListener(_reload);
    super.dispose();
  }

  void _reload() => _show(_page);

  void _show(int page) => setState(() {
    _page = page;
    _feed = _loadFeed(page);
  });

  Future<_PostList> _loadFeed(int page) async {
    try {
      final result = await widget.api.feed(page: page, query: _query);
      return (posts: result.posts, pages: result.pages, offline: false);
    } on UnsupportedError {
      rethrow;
    } catch (_) {
      if (_query.isNotEmpty) throw StateError('搜索需要连接博客服务，请检查网络。');
      return _offlineFeed();
    }
  }

  Future<_PostList> _offlineFeed() async => (
    posts: await widget.readingCache?.recent(widget.api.home) ?? [],
    pages: 1,
    offline: true,
  );

  Future<void> _openArticle(BlogPost post, {required bool offline}) async {
    final oldFeed = _feed;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => BlogArticlePage(
          api: widget.api,
          post: post,
          readingCache: widget.readingCache,
          initiallyOffline: offline,
          markdownTheme: widget.markdownTheme,
          onEdit: widget.onEdit,
        ),
      ),
    );
    if (!mounted || !offline || !identical(_feed, oldFeed)) return;
    final previous = await oldFeed;
    if (mounted && previous.offline && identical(_feed, oldFeed)) {
      setState(() {
        _feed = _offlineFeed();
      });
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsetsDirectional.only(start: 20, end: 8),
        child: Row(
          children: [
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                child: _searching
                    ? TextField(
                        controller: _search,
                        autofocus: true,
                        maxLength: 100,
                        textInputAction: TextInputAction.search,
                        decoration: InputDecoration(
                          isDense: true,
                          counterText: '',
                          hintText: '文章、分类或日期',
                          prefixIcon: IconButton(
                            icon: const Icon(Icons.search),
                            onPressed: _submitSearch,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        onSubmitted: (_) => _submitSearch(),
                      )
                    : Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (final (i, label) in [
                                '文章',
                                '动态',
                                '时间线',
                              ].indexed)
                                InkWell(
                                  onTap: () => setState(() => _tab = i),
                                  child: Padding(
                                    padding: const EdgeInsets.only(
                                      right: 18,
                                      top: 12,
                                      bottom: 12,
                                    ),
                                    child: Text(
                                      label,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium
                                          ?.copyWith(
                                            fontWeight: _tab == i
                                                ? FontWeight.bold
                                                : FontWeight.normal,
                                            color: _tab == i
                                                ? null
                                                : context.muted,
                                          ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
              ),
            ),
            if (_tab == 0)
              IconButton(
                tooltip: _searching ? '取消搜索' : '搜索文章',
                icon: Icon(_searching ? Icons.close : Icons.search),
                onPressed: () {
                  setState(() => _searching = !_searching);
                  if (!_searching) {
                    _search.clear();
                    if (_query.isNotEmpty) {
                      _query = '';
                      _show(1);
                    }
                  }
                },
              ),
          ],
        ),
      ),
      Expanded(
        child: _tab == 0
            ? BlogQuickMenu(
                enabled: !_searching,
                actions: [
                  if (widget.onWrite case final write?)
                    BlogShortcut('写文章', Icons.edit_outlined, write),
                  BlogShortcut('刷新文章', Icons.refresh_rounded, _reload),
                ],
                child: _list(),
              )
            : BlogTimeline(
                moments: _tab == 1,
                api: widget.api,
                adminClient: widget.adminClient,
                refresh: widget.refresh,
                openArticle: (post, client) async {
                  if (client == null) return _openArticle(post, offline: false);
                  await Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => BlogArticlePage.authenticated(
                        api: widget.api,
                        post: post,
                        loadImage: client.image,
                        markdownTheme: widget.markdownTheme,
                      ),
                    ),
                  );
                },
              ),
      ),
    ],
  );

  void _submitSearch() {
    FocusScope.of(context).unfocus();
    _query = _search.text.trim();
    _show(1);
  }

  Widget _list() => FutureBuilder(
    future: _feed,
    builder: (context, result) {
      final retrying = result.connectionState != ConnectionState.done;
      final feed = result.data;
      if (retrying && feed?.offline != true) {
        return const Center(child: CircularProgressIndicator());
      }
      if (result.hasError) {
        return Center(
          child: Text(
            result.error is UnsupportedError
                ? '请先更新服务器上的博客服务以启用搜索。'
                : '搜索需要连接博客服务，请检查网络。',
          ),
        );
      }
      if (feed == null || (feed.offline && feed.posts.isEmpty)) {
        return BlogScrollPage(
          children: [
            _RequestNotice(
              message: '当前博客还没有可离线阅读的文章。',
              retrying: retrying,
              retry: _reload,
            ),
          ],
        );
      }
      if (feed.posts.isEmpty) {
        return Center(child: Text(_query.isEmpty ? '还没有发布的文章' : '没有匹配的文章'));
      }
      return BlogScrollPage(
        key: ValueKey(_page),
        children: [
          if (feed.offline) ...[
            _RequestNotice(
              message: '以下是已缓存的最近阅读文章。',
              retrying: retrying,
              retry: _reload,
            ),
            const SizedBox(height: 8),
          ],
          for (final post in feed.posts) ...[
            _PostCard(
              post: post,
              onTap: () => _openArticle(post, offline: feed.offline),
            ),
            const SizedBox(height: 8),
          ],
          if (feed.pages > 1)
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: '上一页',
                  onPressed: _page > 1 ? () => _show(_page - 1) : null,
                  icon: const Icon(Icons.chevron_left),
                ),
                Text('$_page / ${feed.pages}'),
                IconButton(
                  tooltip: '下一页',
                  onPressed: _page < feed.pages ? () => _show(_page + 1) : null,
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          const SizedBox(height: 60),
        ],
      );
    },
  );
}

class _PostCard extends StatelessWidget {
  const _PostCard({required this.post, required this.onTap});

  final BlogPost post;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return Panel(
      padding: EdgeInsets.zero,
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        post.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.titleMedium?.copyWith(
                          color: context.ink,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (post.summary.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          post.summary,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.bodySmall?.copyWith(
                            color: context.muted,
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      _PostMetadata(post: post),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  Icons.chevron_right_rounded,
                  color: context.muted,
                  size: 18,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PostMetadata extends StatelessWidget {
  const _PostMetadata({required this.post});

  final BlogPost post;

  // Keep the text and background colors in sync with the blog's web labels.
  static const _colors = <String, (Color, Color)>{
    'teal': (Color(0xFFE5F7F5), Color(0xFF11645F)),
    'violet': (Color(0xFFF2EBFF), Color(0xFF632DAA)),
    'amber': (Color(0xFFFFF3DA), Color(0xFF805100)),
    'blue': (Color(0xFFE5F0FF), Color(0xFF244E91)),
    'rose': (Color(0xFFFDEBF0), Color(0xFF9C2A52)),
    'green': (Color(0xFFE8F5E9), Color(0xFF2B623B)),
    'rust': (Color(0xFFFFEBDF), Color(0xFF954425)),
    'indigo': (Color(0xFFE9EBFF), Color(0xFF373B8C)),
    'plum': (Color(0xFFFAE9FA), Color(0xFF793779)),
    'olive': (Color(0xFFEDF2D7), Color(0xFF4B5E18)),
    'slate': (Color(0xFFEAF0F3), Color(0xFF405865)),
    'cyan': (Color(0xFFDFF4FF), Color(0xFF175B76)),
  };

  Widget _categoryTag(BuildContext context, int index, String name) {
    final textStyle = Theme.of(context).textTheme.labelSmall;
    final tone = index < post.categoryTones.length
        ? post.categoryTones[index]
        : index == 0
        ? post.categoryTone
        : null;
    final fallback = name.runes.fold(
      0,
      (index, rune) => (index * 31 + rune) % _colors.length,
    );
    final (background, foreground) =
        _colors[tone] ?? _colors.values.elementAt(fallback);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: context.isDark ? context.tint(foreground) : background,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Text(
          name,
          style: textStyle?.copyWith(
            color: context.tone(foreground),
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final textStyle = Theme.of(context).textTheme.labelSmall;
    final date = post.published.toUtc().add(const Duration(hours: 8));
    final month = date.month.toString().padLeft(2, '0');
    final day = date.day.toString().padLeft(2, '0');
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final (index, name) in post.categories.indexed)
          _categoryTag(context, index, name),
        if (post.isPrivate)
          Icon(
            Icons.lock_outline_rounded,
            size: 15,
            color: context.tone(const Color(0xFF805100)),
            semanticLabel: '私密文章',
          ),
        if (post.published.millisecondsSinceEpoch != 0)
          Text(
            '${date.year}.$month.$day',
            style: textStyle?.copyWith(color: context.muted),
          ),
        if (post.readingMinutes case final minutes?)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.schedule_outlined, size: 14, color: context.muted),
              const SizedBox(width: 4),
              Text(
                '约 $minutes 分钟',
                style: textStyle?.copyWith(color: context.muted),
              ),
            ],
          ),
      ],
    );
  }
}

class BlogArticlePage extends StatefulWidget {
  const BlogArticlePage({
    super.key,
    required this.api,
    required this.post,
    required this.readingCache,
    required this.initiallyOffline,
    this.onEdit,
    this.markdownTheme = BlogMarkdownTheme.github,
  }) : loadImage = null,
       authenticated = false;

  const BlogArticlePage.authenticated({
    this.loadImage,
    super.key,
    required this.api,
    required this.post,
    this.markdownTheme = BlogMarkdownTheme.github,
  }) : readingCache = null,
       initiallyOffline = false,
       onEdit = null,
       authenticated = true;

  final BlogApi api;
  final BlogPost post;
  final bool authenticated;
  final Future<Uint8List> Function(String)? loadImage;
  final BlogMarkdownTheme markdownTheme;
  final BlogReadingCache? readingCache;
  final bool initiallyOffline;
  final Future<bool?> Function(BuildContext, int)? onEdit;

  @override
  State<BlogArticlePage> createState() => _ArticlePageState();
}

class _ArticlePageState extends State<BlogArticlePage> {
  _Article? _article;
  _ArticleDocument? _document;
  bool _retrying = true;
  int _request = 0;
  int _anchor = 0;
  final _center = GlobalKey();

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _showPost(
    BlogPost post,
    int request, {
    bool offline = false,
  }) async {
    final existing = _document;
    final document = existing?.source == post.html
        ? existing!
        : (post.html.length > 4096
              ? await compute(_parseArticle, post.html)
              : _parseArticle(post.html));
    if (!mounted || request != _request) return;
    setState(() {
      if (existing != document) _anchor = 0;
      _document = document;
      _article = (post: post, offline: offline, removed: false);
      _retrying = false;
    });
  }

  Future<void> _load({bool retry = false}) async {
    final request = ++_request;
    final cache = widget.readingCache;
    final home = widget.api.home;
    final id = widget.post.id;
    if (widget.authenticated) {
      await _showPost(widget.post, request);
      return;
    }
    final cached = widget.initiallyOffline && !retry
        ? widget.post
        : await cache?.find(home, id);
    if (!mounted || request != _request) return;
    final offline = widget.initiallyOffline && !retry;
    if (cached != null && !retry) {
      await _showPost(cached, request, offline: offline);
      if (!mounted || request != _request) return;
      unawaited(cache?.remember(home, cached));
      if (offline) return;
    }
    try {
      final post = cached == null
          ? await widget.api.article(id)
          : await widget.api.revalidate(cached);
      if (!mounted || request != _request) return;
      if (cached != null &&
          !retry &&
          (identical(post, cached) ||
              mapEquals(post.toJson(), cached.toJson()))) {
        return;
      }
      await _showPost(post, request);
      if (mounted && request == _request) {
        unawaited(cache?.remember(home, post));
      }
    } catch (error) {
      if (!mounted || request != _request) return;
      final removed = error is BlogHttpException && error.isRemoved;
      if (removed) unawaited(cache?.forget(home, id));
      if (!removed && cached != null) {
        await _showPost(cached, request, offline: true);
        return;
      }
      setState(() {
        _article = (post: null, offline: false, removed: removed);
        _document = null;
        _retrying = false;
      });
    }
  }

  void _reload() {
    setState(() => _retrying = true);
    unawaited(_load(retry: true));
  }

  Future<void> _edit() async {
    final published = await widget.onEdit!(context, widget.post.id);
    if (!mounted || published == null) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(published ? '文章已更新' : '已从公开列表移除')));
    if (published) {
      _reload();
    } else {
      Navigator.of(context).pop();
    }
  }

  Future<void> _showOutline(_ArticleDocument document) async {
    final heading = await showGeneralDialog<_ArticleHeading>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '关闭目录',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (context, _, _) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, kToolbarHeight + 8, 12, 16),
          child: Align(
            alignment: Alignment.topRight,
            child: _ArticleOutline(
              headings: document.headings.values.toList(growable: false),
            ),
          ),
        ),
      ),
      transitionBuilder: (context, animation, _, child) {
        final curved = animation.drive(CurveTween(curve: Curves.easeOutCubic));
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            alignment: Alignment.topRight,
            scale: curved.drive(Tween(begin: .96, end: 1.0)),
            child: child,
          ),
        );
      },
    );
    if (!mounted || heading == null || _document != document) return;
    if (heading.anchor.currentContext == null) {
      setState(
        () => _anchor =
            document.headings.entries
                .firstWhere((e) => e.value == heading)
                .key +
            1,
      );
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || document != _document) return;
    }
    final target = heading.anchor.currentContext;
    if (target == null || !target.mounted) return;
    await Scrollable.ensureVisible(
      target,
      alignment: .05,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final article = _article;
    final retrying = _retrying;
    final canKeepReading = article != null;
    final document = _document;
    final theme = widget.markdownTheme;
    return Scaffold(
      backgroundColor: theme.background(context),
      appBar: AppBar(centerTitle: false, title: const Text('文章')),
      body: SafeArea(
        child: BlogQuickMenu(
          enabled: document != null,
          resetAnchor: _anchor == 0 ? null : () => setState(() => _anchor = 0),
          actions: [
            if (document != null && document.headings.isNotEmpty)
              BlogShortcut(
                '文章目录',
                Icons.format_list_bulleted_rounded,
                () => _showOutline(document),
              ),
            if (widget.onEdit != null)
              BlogShortcut('编辑文章', Icons.edit_outlined, _edit),
          ],
          child: _articleBody(
            context,
            article,
            document,
            retrying,
            canKeepReading,
            theme,
          ),
        ),
      ),
    );
  }

  Widget _articleBody(
    BuildContext context,
    _Article? article,
    _ArticleDocument? document,
    bool retrying,
    bool canKeepReading,
    BlogMarkdownTheme theme,
  ) {
    if (retrying && !canKeepReading) {
      return const Center(
        child: SizedBox.square(
          dimension: 30,
          child: CircularProgressIndicator(
            strokeWidth: 2.6,
            semanticsLabel: '正在加载文章',
          ),
        ),
      );
    }
    if (article?.removed == true) {
      return const Center(child: Text('这篇文章已下架或不存在。'));
    }
    final post = article?.post;
    if (article == null || post == null || document == null) {
      return BlogScrollPage(
        children: [
          _RequestNotice(
            message: '这篇文章还没有离线缓存。',
            retrying: retrying,
            retry: _reload,
          ),
        ],
      );
    }
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (article.offline)
          _RequestNotice(
            message: '正在阅读离线缓存。',
            retrying: retrying,
            retry: _reload,
          ),
        const SizedBox(height: 12),
        SelectableText(
          post.title,
          textAlign: TextAlign.start,
          style: theme.heading(context, 1),
        ),
        if (theme == BlogMarkdownTheme.vue)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Container(
              width: 64,
              height: 2,
              margin: const EdgeInsets.only(top: 10),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [theme.accent(context), Colors.transparent],
                ),
              ),
            ),
          ),
        const SizedBox(height: 8),
        _PostMetadata(post: post),
        if (post.summary.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            post.summary,
            style: theme
                .body(context)
                .copyWith(color: context.muted, fontSize: 14),
          ),
        ],
        const SizedBox(height: 20),
      ],
    );
    Widget item(int index) {
      Widget child = header;
      if (index > 0) {
        child = _block(context, document.nodes[index - 1], theme);
        if (document.headings[index - 1] case final heading?) {
          child = Semantics(key: heading.anchor, header: true, child: child);
        }
      }
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: SizedBox(width: double.infinity, child: child),
        ),
      );
    }

    // Jump to an unbuilt heading without laying out every earlier paragraph.
    return BlogScrollPage.scrollable(
      child: CustomScrollView(
        key: ValueKey(_anchor),
        center: _center,
        slivers: [
          if (_anchor > 0)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              sliver: SliverList.builder(
                itemCount: _anchor,
                itemBuilder: (_, i) => item(_anchor - 1 - i),
              ),
            ),
          SliverPadding(
            key: _center,
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 88),
            sliver: SliverList.builder(
              itemCount: document.nodes.length + 1 - _anchor,
              itemBuilder: (_, i) => item(i + _anchor),
            ),
          ),
        ],
      ),
    );
  }

  Uri? _link(dom.Element element, String attribute) {
    final value = element.attributes[attribute];
    if (value == null || value.isEmpty) return null;
    final uri = Uri.tryParse(value);
    if (uri == null) return null;
    final resolved = widget.api.home.resolveUri(uri);
    return const {'http', 'https'}.contains(resolved.scheme) ? resolved : null;
  }

  Widget _formattedText(
    BuildContext context,
    dom.Element element,
    BlogMarkdownTheme theme,
    TextStyle style,
  ) {
    if (element.children.isEmpty) {
      return SelectableText(element.text, style: style);
    }
    return SelectableText.rich(
      TextSpan(
        children: [
          for (final node in element.nodes) _inline(context, node, theme),
        ],
      ),
      style: style,
    );
  }

  TextSpan _inline(
    BuildContext context,
    dom.Node node,
    BlogMarkdownTheme theme,
  ) {
    if (node is dom.Text) return TextSpan(text: node.text);
    if (node is! dom.Element) return const TextSpan();
    if (node.localName == 'br') return const TextSpan(text: '\n');
    final style = switch (node.localName) {
      'strong' || 'b' => const TextStyle(fontWeight: FontWeight.w700),
      'em' || 'i' => const TextStyle(fontStyle: FontStyle.italic),
      'del' || 's' => const TextStyle(decoration: TextDecoration.lineThrough),
      'code' =>
        theme
            .code(context)
            .copyWith(backgroundColor: theme.codeBackground(context)),
      'a' => TextStyle(
        color: theme.link(context),
        decoration: TextDecoration.underline,
      ),
      _ => null,
    };
    return TextSpan(
      style: style,
      children: [
        for (final child in node.nodes) _inline(context, child, theme),
      ],
    );
  }

  Widget _table(
    BuildContext context,
    dom.Element node,
    BlogMarkdownTheme theme,
  ) {
    final rows = node.querySelectorAll('tr');
    if (rows.isEmpty) return const SizedBox.shrink();
    final count = rows
        .map((row) => row.children.length)
        .reduce((a, b) => a > b ? a : b);
    if (count == 0) return const SizedBox.shrink();
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Table(
        defaultColumnWidth: const IntrinsicColumnWidth(),
        border: TableBorder.all(color: theme.rule(context)),
        children: [
          for (final row in rows)
            TableRow(
              decoration: row.children.any((cell) => cell.localName == 'th')
                  ? BoxDecoration(color: theme.codeBackground(context))
                  : null,
              children: [
                for (var index = 0; index < count; index++)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    child: index < row.children.length
                        ? _formattedText(
                            context,
                            row.children[index],
                            theme,
                            theme.body(context),
                          )
                        : const SizedBox.shrink(),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  final _imageLoads = <String, Future<Uint8List>>{};
  Widget _image(Uri uri) {
    final loader = widget.loadImage;
    if (loader != null &&
        uri.origin == widget.api.home.origin &&
        RegExp(r'^/media/[a-f0-9]{64}\.(jpg|png|webp)$').hasMatch(uri.path)) {
      final name = uri.pathSegments.last;
      return FutureBuilder(
        future: _imageLoads.putIfAbsent(name, () => loader(name)),
        builder: (context, snapshot) {
          if (snapshot.hasError) return const Text('图片暂时无法加载');
          if (!snapshot.hasData) return const LinearProgressIndicator();
          return Image.memory(snapshot.data!);
        },
      );
    }
    return Image.network(
      uri.toString(),
      errorBuilder: (_, _, _) => const Text('图片暂时无法加载'),
    );
  }

  Widget _block(BuildContext context, dom.Node node, BlogMarkdownTheme theme) {
    if (node is! dom.Element) return const SizedBox.shrink();
    final tag = node.localName;
    final images = [if (tag == 'img') node, ...node.querySelectorAll('img')];
    final content = switch (tag) {
      'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6' => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              border: theme == BlogMarkdownTheme.vue && tag == 'h2'
                  ? Border(
                      left: BorderSide(color: theme.accent(context), width: 3),
                    )
                  : null,
            ),
            child: Padding(
              padding: EdgeInsets.only(
                left: theme == BlogMarkdownTheme.vue && tag == 'h2' ? 10 : 0,
              ),
              child: _formattedText(
                context,
                node,
                theme,
                theme.heading(context, int.parse(tag!.substring(1))),
              ),
            ),
          ),
          if (theme.ruledHeadings && (tag == 'h1' || tag == 'h2'))
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Divider(height: 1, color: theme.rule(context)),
            ),
        ],
      ),
      'table' => _table(context, node, theme),
      'pre' => Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: theme == BlogMarkdownTheme.vue
              ? const Color(0xFF0D1B25)
              : theme.codeBackground(context),
          borderRadius: BorderRadius.circular(8),
        ),
        padding: const EdgeInsets.all(12),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SelectableText(
            node.text.trimRight(),
            style: theme == BlogMarkdownTheme.vue
                ? theme.code(context).copyWith(color: const Color(0xFFD6E6F0))
                : theme.code(context),
          ),
        ),
      ),
      'ul' || 'ol' => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (index, item) in node.children.indexed)
            SelectableText(
              '${tag == 'ul' ? '•' : '${index + 1}.'} ${item.text}',
              style: theme.body(context),
            ),
        ],
      ),
      'hr' => Divider(color: theme.rule(context)),
      'blockquote' => Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(13, 9, 10, 9),
        decoration: BoxDecoration(
          color: theme.codeBackground(context),
          border: Border(
            left: BorderSide(color: theme.quoteRule(context), width: 3),
          ),
        ),
        child: _formattedText(
          context,
          node,
          theme,
          theme
              .body(context)
              .copyWith(
                fontStyle: theme == BlogMarkdownTheme.pixyll
                    ? FontStyle.italic
                    : null,
              ),
        ),
      ),
      _ => _formattedText(context, node, theme, theme.body(context)),
    };
    return Padding(
      padding: EdgeInsets.only(bottom: theme.blockSpacing),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (node.text.trim().isNotEmpty || tag == 'hr') content,
          for (final image in images)
            if (_link(image, 'src') case final uri?) _image(uri),
          for (final anchor in node.querySelectorAll('a'))
            if (_link(anchor, 'href') case final uri?)
              TextButton(
                onPressed: () =>
                    launchUrl(uri, mode: LaunchMode.externalApplication),
                child: Text(anchor.text),
              ),
        ],
      ),
    );
  }
}

_ArticleDocument _parseArticle(String source) => _ArticleDocument(source);

class _ArticleDocument {
  _ArticleDocument(this.source)
    : nodes = html
          .parseFragment(source)
          .nodes
          .whereType<dom.Element>()
          .toList(growable: false) {
    const levels = {'h1': 1, 'h2': 2, 'h3': 3, 'h4': 4, 'h5': 5, 'h6': 6};
    for (final (index, node) in nodes.indexed) {
      if (node is! dom.Element) continue;
      final level = levels[node.localName];
      if (level == null) continue;
      final title = node.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (title.isNotEmpty) headings[index] = _ArticleHeading(title, level);
    }
  }

  final String source;
  final List<dom.Node> nodes;
  final Map<int, _ArticleHeading> headings = {};
}

class _ArticleHeading {
  _ArticleHeading(this.title, this.level);

  final String title;
  final int level;
  final GlobalKey anchor = GlobalKey();
}

class _ArticleOutline extends StatelessWidget {
  const _ArticleOutline({required this.headings});

  final List<_ArticleHeading> headings;

  @override
  Widget build(BuildContext context) {
    final firstLevel = headings
        .map((heading) => heading.level)
        .reduce((a, b) => a < b ? a : b);
    final radius = BorderRadius.circular(18);
    final surface = context.paper.withValues(alpha: .60);
    final border = context.isDark
        ? Colors.white.withValues(alpha: .14)
        : Colors.white.withValues(alpha: .85);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: 320,
        maxHeight: MediaQuery.sizeOf(context).height * .68,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: context.isDark ? .28 : .12),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: surface,
                borderRadius: radius,
                border: Border.all(color: border),
              ),
              child: Material(
                type: MaterialType.transparency,
                child: SizedBox(
                  width: 320,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 6, 6, 4),
                        child: Row(
                          children: [
                            Icon(
                              Icons.format_list_bulleted_rounded,
                              size: 18,
                              color: context.muted,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '文章目录',
                                style: Theme.of(context).textTheme.titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                            ),
                            IconButton(
                              tooltip: '关闭目录',
                              iconSize: 19,
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.close_rounded),
                              onPressed: () => Navigator.of(context).pop(),
                            ),
                          ],
                        ),
                      ),
                      Divider(
                        height: 1,
                        color: context.rule.withValues(alpha: .55),
                      ),
                      Flexible(
                        child: ListView.builder(
                          shrinkWrap: true,
                          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                          itemCount: headings.length,
                          itemBuilder: (context, index) {
                            final heading = headings[index];
                            final depth = heading.level - firstLevel;
                            return InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: () => Navigator.of(context).pop(heading),
                              child: Padding(
                                padding: EdgeInsetsDirectional.fromSTEB(
                                  4 + depth * 14.0,
                                  9,
                                  4,
                                  9,
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.only(top: 3),
                                      child: Container(
                                        width: 2,
                                        height: 12,
                                        decoration: BoxDecoration(
                                          color:
                                              (depth == 0
                                                      ? context.accent
                                                      : context.muted)
                                                  .withValues(
                                                    alpha: depth == 0 ? .7 : .3,
                                                  ),
                                          borderRadius: BorderRadius.circular(
                                            2,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        heading.title,
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodyMedium
                                            ?.copyWith(
                                              height: 1.35,
                                              color: depth == 0
                                                  ? context.ink
                                                  : context.muted,
                                              fontWeight: depth == 0
                                                  ? FontWeight.w600
                                                  : FontWeight.w400,
                                            ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RequestNotice extends StatelessWidget {
  const _RequestNotice({
    required this.message,
    required this.retrying,
    required this.retry,
  });

  final String message;
  final bool retrying;
  final VoidCallback retry;

  @override
  Widget build(BuildContext context) {
    final warning = context.tone(const Color(0xFF744500));
    final theme = Theme.of(context).textTheme;
    return Semantics(
      liveRegion: true,
      child: Material(
        color: context.isDark ? context.tint(warning) : const Color(0xFFFFF8E8),
        shape: RoundedRectangleBorder(
          side: BorderSide(
            color: context.isDark ? context.rule : const Color(0xFFEBD8AD),
          ),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
          child: Row(
            children: [
              Icon(Icons.cloud_off_outlined, size: 20, color: warning),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '服务器请求失败',
                      style: theme.labelLarge?.copyWith(color: warning),
                    ),
                    Text(
                      message,
                      style: theme.bodySmall?.copyWith(color: context.ink),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: retrying ? null : retry,
                child: Text(retrying ? '正在重试…' : '重试连接'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart';

import '../../core/ui/console_ui.dart';
import 'blog_api.dart';
import 'blog_admin_api.dart';
import 'blog_scroll_page.dart';
import 'blog_quick_menu.dart';

class BlogTimeline extends StatefulWidget {
  const BlogTimeline({
    super.key,
    required this.api,
    required this.refresh,
    required this.moments,
    required this.openArticle,
    this.adminClient,
  });
  final BlogApi api;
  final Listenable refresh;
  final bool moments;
  final BlogAdminClient? Function()? adminClient;
  final Future<void> Function(BlogPost, BlogAdminApi?) openArticle;
  @override
  State<BlogTimeline> createState() => _TimelineState();
}

String _day(DateTime d) => d.toIso8601String().substring(0, 10);

class _TimelineState extends State<BlogTimeline> {
  BlogAdminApi? admin;
  late Future<List<BlogEntry>> entries;
  String filter = '全部';
  int year = 0;
  int requestNumber = 0;
  final collapsed = <String>{};
  static const filters = {
    '全部': 'all',
    '文章': 'article',
    '动态': 'moment',
    '重要事项': 'milestone',
  };

  @override
  void initState() {
    super.initState();
    entries = load();
    widget.refresh.addListener(reload);
  }

  @override
  void dispose() {
    widget.refresh.removeListener(reload);
    super.dispose();
  }

  void reload() {
    final request = load();
    setState(() {
      entries = request;
    });
  }

  Future<List<BlogEntry>> load() async {
    final current = ++requestNumber;
    final client = widget.adminClient?.call();
    admin = null;
    if (client is BlogAdminApi && await client.restoreSession()) {
      try {
        final list = await client.timeline();
        if (mounted && current == requestNumber) admin = client;
        return list;
      } on BlogAdminSessionExpired {
        // An expired admin session must not keep private entries on screen.
      }
    }
    return widget.api.timeline();
  }

  Future<void> edit(String kind, [BlogEntry? entry]) async {
    final api = admin;
    if (api == null) return;
    final editor = _EntryEditor(api: api, kind: kind, entry: entry);
    final changed = kind == 'moment'
        ? await Navigator.of(context).push<bool>(
            MaterialPageRoute(fullscreenDialog: true, builder: (_) => editor),
          )
        : await showDialog<bool>(
            context: context,
            barrierDismissible: false,
            builder: (_) => editor,
          );
    if (mounted && changed == true) {
      filter = '全部';
      year = 0;
      collapsed.clear();
      reload();
    }
  }

  Future<void> open(BlogEntry item) async {
    if (item.kind == 'article') {
      if (item.isPrivate) {
        try {
          final post = await admin!.readArticle(item.id);
          if (mounted) await widget.openArticle(post, admin);
        } catch (_) {
          if (mounted) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(const SnackBar(content: Text('无法读取私密文章，请刷新后重试。')));
          }
        }
      } else {
        await widget.openArticle(
          BlogPost({
            'id': item.id,
            'title': item.title,
            'category': item.category,
            'published_at': item.date.millisecondsSinceEpoch ~/ 1000,
          }),
          null,
        );
      }
    } else if (item.kind == 'moment') {
      await showDialog<void>(
        context: context,
        builder: (_) => Dialog(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: record(item, true),
          ),
        ),
      );
    }
  }

  Widget photo(BlogEntry entry, String name, {bool full = false}) {
    final fit = full ? BoxFit.contain : BoxFit.cover;
    const failed = Center(child: Icon(Icons.broken_image_outlined));
    if (!RegExp(r'^[a-f0-9]{64}\.(jpg|webp|png)$').hasMatch(name)) {
      return failed;
    }
    if (entry.isPrivate && admin != null) {
      return FutureBuilder<Uint8List>(
        future: admin!.image(name),
        builder: (_, s) => s.hasData
            ? Image.memory(s.data!, fit: fit)
            : s.hasError
            ? failed
            : const Center(child: CircularProgressIndicator()),
      );
    }
    return Image.network(
      widget.api.home.resolve('media/$name').toString(),
      fit: fit,
      cacheWidth: full ? null : 480,
      errorBuilder: (_, _, _) => failed,
    );
  }

  Widget record(BlogEntry item, bool full) {
    final milestone = item.kind == 'milestone';
    final moment = item.kind == 'moment';
    final color = milestone
        ? context.tone(const Color(0xffad7627))
        : context.accent;
    final date = item.date;
    final meta = full
        ? '${_day(date)}  ${date.toString().substring(11, 16)}'
        : '${date.day} 日   ·   ${milestone
              ? "重要事项"
              : moment
              ? "动态"
              : "文章"}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            if (!full) ...[
              Icon(
                milestone
                    ? Icons.diamond_rounded
                    : moment
                    ? Icons.circle_outlined
                    : Icons.circle,
                size: 10,
                color: color,
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Text(
                [
                  meta,
                  if (item.category.isNotEmpty)
                    '${moment ? "#" : ""}${item.category}',
                  if (full && item.pinned) '置顶',
                  if (item.isPrivate) '仅自己可见',
                ].join('   '),
                style: TextStyle(
                  fontSize: 13,
                  color: milestone ? color : context.muted,
                ),
              ),
            ),
            if (admin != null && (moment || milestone))
              IconButton(
                tooltip: '编辑',
                onPressed: () {
                  if (full && !widget.moments) Navigator.of(context).pop();
                  edit(item.kind, item);
                },
                icon: const Icon(Icons.edit_outlined, size: 17),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          item.title,
          maxLines: moment && !full ? 2 : null,
          overflow: moment && !full ? TextOverflow.ellipsis : null,
          style: TextStyle(
            height: 1.55,
            fontSize: 16,
            fontWeight: moment ? FontWeight.normal : FontWeight.w600,
          ),
        ),
        if (milestone && item.note.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              item.note,
              style: TextStyle(color: context.muted, height: 1.6),
            ),
          ),
        if (item.photos.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: LayoutBuilder(
              builder: (_, box) {
                final count = full
                    ? item.photos.length
                    : item.photos.length.clamp(1, 3);
                final cols = full && [1, 2, 4].contains(count)
                    ? (count == 1 ? 1 : 2)
                    : 3;
                final width = (box.maxWidth - (cols - 1) * 5) / cols;
                return Wrap(
                  spacing: 5,
                  runSpacing: 5,
                  children: [
                    for (int i = 0; i < count; i++)
                      GestureDetector(
                        onTap: () => showDialog<void>(
                          context: context,
                          builder: (ctx) => Stack(
                            children: [
                              PageView.builder(
                                controller: PageController(initialPage: i),
                                itemCount: item.photos.length,
                                itemBuilder: (_, j) => InteractiveViewer(
                                  child: photo(
                                    item,
                                    item.photos[j],
                                    full: true,
                                  ),
                                ),
                              ),
                              SafeArea(
                                child: CloseButton(
                                  onPressed: () => Navigator.pop(ctx),
                                ),
                              ),
                            ],
                          ),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: SizedBox(
                            width: full ? width : 72,
                            height: full ? width.clamp(0, 260) : 72,
                            child: photo(item, item.photos[i]),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<BlogEntry>>(
    future: entries,
    builder: (_, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      if (snapshot.hasError) {
        final error = snapshot.error;
        final old =
            error is BlogHttpException && error.isRemoved ||
            error is BlogAdminError && error.message.contains('404');
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  old ? '当前博客服务尚未支持动态和时间线，请在博客菜单中更新部署。' : '加载失败，请检查博客连接。',
                  textAlign: TextAlign.center,
                ),
                TextButton(onPressed: reload, child: const Text('重试')),
              ],
            ),
          ),
        );
      }
      final years = snapshot.data!.map((e) => e.date.year).toSet();
      final list = snapshot.data!
          .where(
            (e) => widget.moments
                ? e.kind == 'moment'
                : (year == 0 || !years.contains(year) || e.date.year == year) &&
                      (filter == '全部' || e.kind == filters[filter]),
          )
          .toList();
      if (widget.moments) {
        list.sort(
          (a, b) => a.pinned == b.pinned
              ? (b.date.compareTo(a.date) != 0
                    ? b.date.compareTo(a.date)
                    : b.id.compareTo(a.id))
              : a.pinned
              ? -1
              : 1,
        );
      }
      final rows = <Object>[];
      String previous = '';
      for (final e in list) {
        final month = '${e.date.year} 年 ${e.date.month} 月';
        if (!widget.moments && previous != month) rows.add(month);
        previous = month;
        if (widget.moments || !collapsed.contains(month)) rows.add(e);
      }
      return BlogQuickMenu(
        key: ValueKey(widget.moments),
        actions: [
          if (admin != null)
            BlogShortcut(
              widget.moments ? '发布动态' : '添加重要事项',
              widget.moments ? Icons.edit_outlined : Icons.add_rounded,
              () => edit(widget.moments ? 'moment' : 'milestone'),
            ),
          if (!widget.moments && years.length > 1)
            BlogShortcut('选择年份', Icons.calendar_today_outlined, () async {
              final chosen = await showDialog<int>(
                context: context,
                builder: (ctx) => SimpleDialog(
                  title: const Text('选择年份'),
                  children: [
                    for (final y in [0, ...years])
                      SimpleDialogOption(
                        onPressed: () => Navigator.pop(ctx, y),
                        child: Row(
                          children: [
                            Expanded(child: Text(y == 0 ? '全部年份' : '$y 年')),
                            if (year == y) const Icon(Icons.check_rounded),
                          ],
                        ),
                      ),
                  ],
                ),
              );
              if (mounted && chosen != null) {
                setState(() {
                  year = chosen;
                  collapsed.clear();
                });
              }
            }),
          if (widget.moments)
            BlogShortcut('刷新动态', Icons.refresh_rounded, reload),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!widget.moments)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  children: [
                    for (final label in filters.keys)
                      TextButton(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(0, 40),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          foregroundColor: filter == label
                              ? context.accent
                              : context.muted,
                          backgroundColor: filter == label
                              ? context.tint(context.accent)
                              : null,
                        ),
                        onPressed: () => setState(() {
                          filter = label;
                          collapsed.clear();
                        }),
                        child: Text(label),
                      ),
                  ],
                ),
              ),
            Expanded(
              child: rows.isEmpty
                  ? Center(child: Text(widget.moments ? '暂无动态' : '暂无记录'))
                  : BlogScrollPage.scrollable(
                      child: ListView.builder(
                        key: ValueKey((widget.moments, filter, year)),
                        padding: const EdgeInsets.fromLTRB(20, 6, 20, 92),
                        itemCount: rows.length,
                        itemBuilder: (_, i) {
                          final row = rows[i];
                          if (row is String) {
                            return InkWell(
                              onTap: () => setState(() {
                                if (!collapsed.remove(row)) collapsed.add(row);
                              }),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 12,
                                ),
                                child: Row(
                                  children: [
                                    Text(
                                      row,
                                      style: const TextStyle(
                                        fontSize: 17,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    Icon(
                                      collapsed.contains(row)
                                          ? Icons.expand_more
                                          : Icons.expand_less,
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }
                          final item = row as BlogEntry;
                          return InkWell(
                            onTap: widget.moments || item.kind == 'milestone'
                                ? null
                                : () => open(item),
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              decoration: BoxDecoration(
                                border: Border(
                                  bottom: BorderSide(
                                    color: context.rule,
                                    width: .5,
                                  ),
                                ),
                              ),
                              child: record(item, widget.moments),
                            ),
                          );
                        },
                      ),
                    ),
            ),
          ],
        ),
      );
    },
  );
}

class _EntryEditor extends StatefulWidget {
  const _EntryEditor({required this.api, required this.kind, this.entry});
  final BlogAdminApi api;
  final String kind;
  final BlogEntry? entry;
  @override
  State<_EntryEditor> createState() => _EditorState();
}

class _EditorState extends State<_EntryEditor> {
  late final moment = widget.kind == 'moment';
  late final title = TextEditingController(
    text: moment ? widget.entry?.category : widget.entry?.title,
  );
  late final note = TextEditingController(text: widget.entry?.note);
  late final photos = [...?widget.entry?.photos];
  late bool pinned = widget.entry?.pinned ?? false;
  late bool private = widget.entry?.isPrivate ?? false;
  late DateTime day = widget.entry?.date ?? DateTime.now();
  bool busy = false;
  String? error;
  @override
  void dispose() {
    tagFocus.dispose();
    title.dispose();
    note.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() work) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await work();
    } catch (e) {
      if (mounted) error = e is BlogAdminError ? e.message : '操作失败，请检查连接后重试。';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> save({bool delete = false}) async {
    if (delete) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('确认删除这条记录？'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('删除'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    } else if (moment
        ? note.text.trim().isEmpty && photos.isEmpty
        : title.text.trim().isEmpty) {
      setState(() => error = moment ? '请输入正文或添加图片' : '请填写标题');
      return;
    }
    await run(() async {
      await widget.api.saveEntry({
        'kind': widget.kind,
        'action': delete ? 'delete' : 'save',
        if (widget.entry != null) 'id': widget.entry!.id.toString(),
        if (private) 'private': '1',
        if (moment) ...{
          'tag': title.text,
          'body': note.text,
          'photo': List.of(photos),
          if (pinned) 'pinned': '1',
        } else ...{
          'day': _day(day),
          'title': title.text,
          'note': note.text,
        },
      });
      if (mounted) Navigator.pop(context, true);
    });
  }

  final tagFocus = FocusNode();
  final previews = <String, Future<Uint8List>>{};
  bool get changed =>
      note.text != (widget.entry?.note ?? '') ||
      title.text != (widget.entry?.category ?? '') ||
      private != (widget.entry?.isPrivate ?? false) ||
      pinned != (widget.entry?.pinned ?? false) ||
      !listEquals(photos, widget.entry?.photos ?? const <String>[]);

  Future<void> addImage() async {
    FocusScope.of(context).unfocus();
    await run(() async {
      final bytes = await const MethodChannel('server_console/blog_files')
          .invokeMethod<Uint8List>('pickImage');
      if (bytes == null || !mounted) return;
      final name = (await widget.api.uploadImage(bytes)).split('/').last;
      previews[name] = Future.value(bytes);
      photos.add(name);
    });
  }

  Widget photoTile(int index) {
    final name = photos[index];
    return Stack(
      fit: StackFit.expand,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: FutureBuilder<Uint8List>(
            key: ValueKey(name),
            future: previews.putIfAbsent(name, () => widget.api.image(name)),
            builder: (_, s) => s.hasData
                ? Image.memory(s.data!, fit: BoxFit.cover, cacheWidth: 400)
                : ColoredBox(
                    color: context.tint(context.muted),
                    child: Icon(
                      s.hasError
                          ? Icons.broken_image_outlined
                          : Icons.image_outlined,
                    ),
                  ),
          ),
        ),
        Positioned(
          top: 0,
          right: 0,
          child: IconButton(
            tooltip: '移除第${index + 1}张图片',
            onPressed: busy
                ? null
                : () => setState(() {
                    photos.removeAt(index);
                    if (!photos.contains(name)) previews.remove(name);
                  }),
            icon: const CircleAvatar(
              radius: 12,
              backgroundColor: Colors.black54,
              child: Icon(Icons.close, size: 16, color: Colors.white),
            ),
          ),
        ),
      ],
    );
  }

  Widget momentPage(BuildContext context) {
    final editing = widget.entry != null;
    return Scaffold(
      backgroundColor: context.paper,
      appBar: AppBar(
        backgroundColor: context.paper,
        centerTitle: false,
        title: Text(
          editing ? '编辑动态' : '发布动态',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        actions: [
          if (editing)
            PopupMenuButton<String>(
              enabled: !busy,
              tooltip: '动态操作',
              onSelected: (_) => save(delete: true),
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'delete', child: Text('删除动态')),
              ],
            ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton(
              onPressed: busy ? null : () => save(),
              child: Text(editing ? '保存' : '发布'),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (busy) const LinearProgressIndicator(),
            if (error != null)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 6,
                ),
                child: Text(
                  error!,
                  style: TextStyle(color: context.colors.error),
                ),
              ),
            Expanded(
              child: BlogQuickMenu(
                enabled: !busy,
                allowTheme: false,
                actions: [
                  if (photos.length < 9)
                    BlogShortcut(
                      '添加图片',
                      Icons.add_photo_alternate_outlined,
                      addImage,
                    ),
                  BlogShortcut(
                    '填写标签',
                    Icons.tag,
                    () => tagFocus.requestFocus(),
                  ),
                ],
                child: SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 96),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 620),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TextField(
                            controller: note,
                            readOnly: busy,
                            minLines: 6,
                            maxLines: null,
                            maxLength: 3000,
                            onChanged: (_) => setState(() => error = null),
                            style: TextStyle(
                              fontSize: 17,
                              height: 1.6,
                              color: context.ink,
                            ),
                            decoration: const InputDecoration(
                              hintText: '记录这一刻…',
                              border: InputBorder.none,
                              filled: false,
                              contentPadding: EdgeInsets.zero,
                            ),
                          ),
                          const SizedBox(height: 12),
                          GridView.count(
                            crossAxisCount: 3,
                            mainAxisSpacing: 8,
                            crossAxisSpacing: 8,
                            shrinkWrap: true,
                            primary: false,
                            physics: const NeverScrollableScrollPhysics(),
                            children: [
                              for (int i = 0; i < photos.length; i++)
                                photoTile(i),
                              if (photos.length < 9)
                                Material(
                                  color: context.tint(context.muted),
                                  borderRadius: BorderRadius.circular(12),
                                  child: InkWell(
                                    onTap: busy ? null : addImage,
                                    borderRadius: BorderRadius.circular(12),
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Icon(
                                          Icons.add_photo_alternate_outlined,
                                          color: context.muted,
                                          size: 27,
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          photos.isEmpty
                                              ? '添加图片'
                                              : '${photos.length}/9',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: context.muted,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 22),
                          Divider(height: 1, color: context.rule),
                          TextField(
                            focusNode: tagFocus,
                            controller: title,
                            readOnly: busy,
                            maxLength: 24,
                            onChanged: (_) => setState(() => error = null),
                            textInputAction: TextInputAction.done,
                            decoration: const InputDecoration(
                              icon: Icon(Icons.tag, size: 22),
                              hintText: '添加标签',
                              counterText: '',
                              border: InputBorder.none,
                              filled: false,
                            ),
                          ),
                          Divider(height: 1, color: context.rule),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            secondary: Icon(
                              private ? Icons.lock_outline : Icons.public,
                              size: 22,
                            ),
                            title: const Text('仅自己可见'),
                            value: private,
                            onChanged: busy
                                ? null
                                : (v) => setState(() => private = v),
                          ),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            secondary: const Icon(
                              Icons.push_pin_outlined,
                              size: 22,
                            ),
                            title: const Text('置顶'),
                            value: pinned,
                            onChanged: busy
                                ? null
                                : (v) => setState(() => pinned = v),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope<bool>(
    canPop: !busy && (!moment || !changed),
    onPopInvokedWithResult: (didPop, _) async {
      if (didPop || busy || !moment || !changed) return;
      final discard = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('放弃未保存的动态？'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('继续编辑'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('放弃'),
            ),
          ],
        ),
      );
      if (discard == true && context.mounted) Navigator.pop(context);
    },
    child: moment
        ? momentPage(context)
        : AlertDialog(
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 20,
            ),
            title: Text(widget.entry == null ? '添加重要事项' : '编辑重要事项'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextButton.icon(
                    icon: const Icon(Icons.calendar_today_outlined),
                    label: Text(_day(day)),
                    onPressed: busy
                        ? null
                        : () async {
                            final value = await showDatePicker(
                              context: context,
                              initialDate: day,
                              firstDate: DateTime(1),
                              lastDate: DateTime(9999, 12, 31),
                            );
                            if (mounted && value != null) {
                              setState(() => day = value);
                            }
                          },
                  ),
                  TextField(
                    controller: title,
                    maxLength: 100,
                    decoration: const InputDecoration(labelText: '标题'),
                  ),
                  TextField(
                    controller: note,
                    minLines: 3,
                    maxLines: 6,
                    maxLength: 2000,
                    decoration: const InputDecoration(hintText: '说明（选填）'),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('仅自己可见'),
                    value: private,
                    onChanged: (v) => setState(() => private = v),
                  ),
                  if (busy) const LinearProgressIndicator(),
                  if (error != null)
                    Text(error!, style: TextStyle(color: context.colors.error)),
                ],
              ),
            ),
            actions: [
              if (widget.entry != null)
                TextButton(
                  onPressed: busy ? null : () => save(delete: true),
                  child: const Text('删除'),
                ),
              TextButton(
                onPressed: busy ? null : () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: busy ? null : () => save(),
                child: const Text('保存'),
              ),
            ],
          ),
  );
}

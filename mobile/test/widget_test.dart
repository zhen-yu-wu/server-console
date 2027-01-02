import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart' show SSHRunResult;
import 'package:flutter/services.dart' show SystemChannels;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:server_console/app/app_module.dart';
import 'package:server_console/app/appearance_controller.dart';
import 'package:server_console/app/app_shell.dart';
import 'package:server_console/app/menu_controller.dart';
import 'package:server_console/core/storage/record_store.dart';
import 'package:server_console/core/ui/console_ui.dart';
import 'package:server_console/features/blog/blog_admin_settings.dart';
import 'package:server_console/features/blog/blog_admin_api.dart';
import 'package:server_console/features/blog/blog_api.dart';
import 'package:server_console/features/blog/blog_deployment.dart';
import 'package:server_console/features/blog/blog_deployment_page.dart';
import 'package:server_console/features/blog/blog_module.dart';
import 'package:server_console/features/blog/blog_markdown_theme.dart';
import 'package:server_console/features/blog/blog_posts_page.dart';
import 'package:server_console/features/blog/blog_reading_cache.dart';
import 'package:server_console/features/blog/blog_settings.dart';
import 'package:server_console/features/blog/blog_ssh_access.dart';
import 'package:server_console/features/commands/ssh_command_runner.dart';
import 'package:server_console/features/connections/connection_settings.dart';
import 'package:server_console/features/connections/remembered_passwords.dart';
import 'package:server_console/features/connections/server_monitor_settings.dart';
import 'package:server_console/features/connections/server_profile.dart';
import 'package:server_console/features/connections/ssh_client_service.dart';
import 'package:server_console/features/connections/ssh_credentials.dart';
import 'package:server_console/features/status/gpu_source.dart';
import 'package:server_console/features/planner/plan_editor.dart';
import 'package:server_console/features/planner/calendar_filters.dart';
import 'package:server_console/features/planner/plan_entry.dart';
import 'package:server_console/features/planner/planner_module.dart';
import 'package:server_console/features/planner/planner_settings.dart';
import 'package:server_console/features/status/server_connection_controller.dart';
import 'package:server_console/features/status/ssh_status_reader.dart';
import 'package:server_console/features/status/status_module.dart';
import 'package:server_console/features/status/status_source.dart';
import 'package:server_console/features/status/workload_sources.dart';

const _linuxOutput = '''
cpu 100 10 30 400 10 1 2 3 0 0
cpu 120 10 40 470 10 1 2 3 0 0
MemTotal:        8388608 kB
MemAvailable:    4194304 kB
Filesystem 1024-blocks Used Available Capacity Mounted on
/dev/root 104857600 41943040 62914560 40% /
@HOST\tcompute-01
@KERNEL\t6.8.0-49-generic
@ARCH\tx86_64
@OS_PRETTY_NAME="Ubuntu 24.04 LTS"
@UPTIME\t176460.50
@LOAD\t0.24 / 0.36 / 0.40
''';

class _TestStatusReader implements ServerStatusReader {
  ServerProfile? requested;
  String expectedPassword = 'test-password';
  bool trusted = false;

  @override
  Future<ServerSnapshot> read(
    ServerProfile profile,
    SshCredentials credentials,
    VerifySshHost verifyHost,
  ) async {
    requested = profile;
    if (!trusted && !await verifyHost('ssh-ed25519', 'SHA256:fixture')) {
      throw const StatusReadException('连接失败');
    }
    if (credentials.password != expectedPassword) {
      throw const StatusReadException('连接失败', authenticationRejected: true);
    }
    trusted = true;
    return parseLinuxSnapshot(profile.name, _linuxOutput);
  }
}

const _wideSqueueOutput =
    'JOBID PARTITION JOB_NAME                   USER       STATE       TIME          NODES NODELIST(REASON)\n'
    '2048  compute   parameter_sweep_long_name operations PENDING     00:00         4     (Resources)';

class _TestCommandRunner implements ServerCommandRunner {
  String? command;
  String? startingDirectory;
  ServerProfile? target;

  @override
  Future<CommandResult> run(
    ServerProfile profile,
    SshCredentials credentials,
    String command, {
    String? directory,
  }) async {
    if (command == 'pwd -P') {
      return const CommandResult(
        stdout: '/home/ops\n',
        stderr: '',
        exitCode: 0,
        exitSignal: null,
        truncated: false,
        directory: '/home/ops',
      );
    }
    target = profile;
    this.command = command;
    startingDirectory = directory;
    return CommandResult(
      stdout: switch (command) {
        'cd /var/log' => '',
        'squeue' => _wideSqueueOutput,
        _ => 'fixture output',
      },
      stderr: command == 'printf hello' ? 'fixture stderr' : '',
      exitCode: 0,
      exitSignal: null,
      truncated: false,
      directory: command == 'cd /var/log' ? '/var/log' : directory,
    );
  }
}

class _MomentAdmin implements BlogAdminApi {
  Map<String, dynamic>? saved;
  @override
  Future<bool> restoreSession() async => true;
  @override
  Future<List<BlogEntry>> timeline() async => [
    BlogEntry({
      'kind': 'moment',
      'id': 5,
      'date': '2026-12-01T10:00:00+08:00',
      'title': '原有内容',
      'body': '原有内容',
      'category': '随笔',
      'private': 1,
    }),
  ];
  @override
  Future<void> saveEntry(Map<String, dynamic> data) async {
    saved = data;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestBlogApi extends BlogApi {
  const _TestBlogApi(super.site);

  @override
  Future<List<BlogEntry>> timeline() async => [
    for (final (kind, title) in const [
      ('moment', '动态正文'),
      ('milestone', '博客上线'),
      ('article', '一篇测试文章'),
    ])
      BlogEntry({
        'kind': kind,
        'title': title,
        'id': 1,
        'date': '2026-12-01T00:00:00+08:00',
      }),
  ];

  @override
  Future<({List<BlogPost> posts, int pages})> feed({
    int page = 1,
    String query = '',
  }) async => (posts: [await article(1)], pages: 1);

  @override
  Future<BlogPost> article(int id) async => BlogPost({
    'id': id,
    'title': '一篇测试文章',
    'reading_minutes': 3,
    'category': '科研',
    'html': '<p>原生正文</p>',
  });
}

class _OfflineBlogApi extends BlogApi {
  _OfflineBlogApi(super.site);

  bool feedFails = false;
  Duration feedDelay = Duration.zero;
  int? articleStatus;
  int articleCalls = 0;
  Duration articleDelay = Duration.zero;
  BlogPost? response;

  static BlogPost sample(int id) => BlogPost({
    'id': id,
    'title': '离线文章 $id',
    'category': '科研',
    'html': '<p>离线正文 $id</p>',
  });

  @override
  Future<({List<BlogPost> posts, int pages})> feed({
    int page = 1,
    String query = '',
  }) async {
    if (feedDelay != Duration.zero) await Future<void>.delayed(feedDelay);
    if (feedFails) throw BlogHttpException(503);
    return (posts: [sample(1)], pages: 1);
  }

  @override
  Future<BlogPost> article(int id) async {
    articleCalls++;
    if (articleDelay != Duration.zero) await Future<void>.delayed(articleDelay);
    if (response != null) return response!;
    if (articleStatus case final status?) throw BlogHttpException(status);
    return sample(id);
  }
}

class _TestBlogAdmin implements BlogAdminClient {
  AdminBlogPost? saved;
  bool active = false;
  int loginCount = 0;

  @override
  Future<bool> restoreSession() async => active;

  @override
  Future<void> login(String username, String password) async {
    active = true;
    loginCount++;
  }

  @override
  Future<void> logout() async {
    active = false;
  }

  @override
  Future<List<AdminBlogPost>> posts() async => [?saved];

  @override
  Future<AdminBlogPost> post(int id) async => saved!;

  @override
  Future<BlogPost> readArticle(int id) async => BlogPost({
    'id': id,
    'title': saved!.title,
    'html': '<p>管理员可见正文</p>',
    'visibility': saved!.isPrivate ? 'private' : 'public',
    'markdown_theme': saved!.markdownTheme?.name,
  });

  @override
  Future<void> delete(int id) async {
    if (!active) throw const BlogAdminSessionExpired();
    if (saved?.id == id) saved = null;
  }

  @override
  Future<void> save(
    AdminBlogPost post, {
    required bool publish,
    String? requestId,
  }) async {
    if (!active) throw const BlogAdminSessionExpired();
    saved = AdminBlogPost(
      id: post.id ?? 2,
      title: post.title,
      category: post.category,
      summary: post.summary,
      body: post.body,
      published: publish,
      isPrivate: post.isPrivate,
      markdownTheme:
          post.markdownTheme ??
          (saved?.id == post.id ? saved?.markdownTheme : null) ??
          BlogMarkdownTheme.github,
    );
  }
}

class _MemoryStore implements RecordStore {
  final _collections = <String, Map<String, RecordJson>>{};

  @override
  Future<List<RecordJson>> readAll(String collection) async =>
      _collections[collection]?.values.toList() ?? [];

  @override
  Future<void> put(String collection, String id, RecordJson data) async {
    (_collections[collection] ??= {})[id] = data;
  }

  @override
  Future<void> remove(String collection, String id) async {
    _collections[collection]?.remove(id);
  }
}

void main() {
  testWidgets('markdown themes persist and render different article styles', (
    tester,
  ) async {
    final store = _MemoryStore();
    final settings = BlogSettingsController(store);
    await settings.load();
    expect(settings.value.markdownTheme, BlogMarkdownTheme.github);
    await store.put('blog_settings', 'main', {
      'name': '',
      'address': null,
      'markdownTheme': 'paper',
    });
    final restored = BlogSettingsController(store);
    await restored.load();
    expect(restored.value.markdownTheme, BlogMarkdownTheme.pixyll);
    expect(BlogMarkdownTheme.fromName('document'), BlogMarkdownTheme.vue);
    await restored.setMarkdownTheme(BlogMarkdownTheme.vue);
    final persisted = BlogSettingsController(store);
    await persisted.load();
    expect(persisted.value.markdownTheme, BlogMarkdownTheme.vue);
    persisted.dispose();
    final cache = BlogReadingCache(store);
    final site = Uri.parse('https://blog.example.test/');
    final heights = <double?>[];
    for (final theme in BlogMarkdownTheme.values) {
      final webTheme = theme == BlogMarkdownTheme.github
          ? BlogMarkdownTheme.pixyll
          : BlogMarkdownTheme.github;
      final article = BlogPost({
        'id': 42,
        'title': '阅读主题',
        'html':
            '<h2>主题标题</h2><p>主题正文</p>'
            '<p><strong>加粗</strong>与<code>代码</code></p>'
            '<table><tr><th>表头</th></tr><tr><td>单元格</td></tr></table>',
        'markdown_theme': webTheme.name,
      });
      await cache.remember(site, article);
      final post = (await cache.find(site, 42))!;
      expect(post.markdownTheme, webTheme);
      await tester.pumpWidget(
        MaterialApp(
          home: BlogArticlePage.authenticated(
            key: ValueKey(theme),
            api: _TestBlogApi(Uri.parse('https://blog.example.test/')),
            post: post,
            markdownTheme: theme,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final text = tester.widget<SelectableText>(
        find.widgetWithText(SelectableText, '主题正文'),
      );
      final title = tester.widget<SelectableText>(
        find.widgetWithText(SelectableText, '阅读主题'),
      );
      expect(title.textAlign, TextAlign.start);
      heights.add(text.style?.height);
      expect(find.byType(Table), findsOneWidget);
      expect(find.text('单元格'), findsOneWidget);
    }
    expect(heights.toSet().length, 3);
    settings.dispose();
    restored.dispose();
  });

  testWidgets('blog tabs and milestone filter work at narrow widths', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final refresh = ChangeNotifier();
    addTearDown(refresh.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BlogPostsPage(
            api: _TestBlogApi(Uri.parse('https://blog.example.test/')),
            refresh: refresh,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('动态'));
    await tester.pumpAndSettle();
    expect(find.text('动态正文'), findsOneWidget);
    await tester.tap(find.text('时间线'));
    await tester.pumpAndSettle();
    expect(find.text('博客上线'), findsOneWidget);
    await tester.tap(find.text('重要事项'));
    await tester.pumpAndSettle();
    expect(find.text('动态正文'), findsNothing);
    expect(find.text('博客上线'), findsOneWidget);
    await tester.tap(find.text('2026 年 12 月'));
    await tester.pumpAndSettle();
    expect(find.text('博客上线'), findsNothing);
  });

  testWidgets('moments use a full page and preserve unsaved changes', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final refresh = ChangeNotifier();
    addTearDown(refresh.dispose);
    final admin = _MomentAdmin();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BlogPostsPage(
            api: _TestBlogApi(Uri.parse('https://blog.example.test/')),
            refresh: refresh,
            adminClient: () => admin,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('动态'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('展开快捷菜单'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('发布动态'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.widgetWithText(AppBar, '发布动态'), findsOneWidget);
    tester.view.viewInsets = const FakeViewPadding(bottom: 750);
    addTearDown(tester.view.resetViewInsets);
    await tester.enterText(find.byType(TextField).first, '今天的记录');
    await tester.pumpAndSettle();
    expect(find.text('发布').hitTestable(), findsOneWidget);
    expect(find.byTooltip('展开快捷菜单'), findsNothing);
    tester.view.resetViewInsets();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('发布'));
    await tester.pumpAndSettle();
    expect(admin.saved?['body'], '今天的记录');
    await tester.tap(find.byTooltip('编辑'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '编辑动态'), findsOneWidget);
    expect(find.text('随笔'), findsOneWidget);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(admin.saved?['private'], '1');
    expect(admin.saved?['id'], '5');
  });

  test(
    'multiple categories and colors survive a cached article round trip',
    () {
      final post = BlogPost({
        'id': 42,
        'title': '多分类',
        'category': '学习，博客、学习, Flutter',
        'category_tones': ['blue', 'teal', 'rose'],
      });
      final restored = BlogPost(post.toJson());
      expect(restored.categories, ['学习', '博客', 'Flutter']);
      expect(restored.categoryTones, ['blue', 'teal', 'rose']);
    },
  );

  testWidgets('blog search opens, submits a date and closes', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final refresh = ChangeNotifier();
    addTearDown(refresh.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BlogPostsPage(
            api: _TestBlogApi(Uri.parse('https://blog.example.test/')),
            refresh: refresh,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('文章')).dx, 20);
    expect(find.text('约 3 分钟'), findsOneWidget);
    await tester.tap(find.byTooltip('搜索文章'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '2026-12 科研');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('取消搜索'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(tester.getTopLeft(find.text('文章')).dx, 20);
  });

  testWidgets(
    'long articles parse off the UI isolate and build visible blocks only',
    (tester) async {
      final post = BlogPost({
        'id': 88,
        'title': '长文',
        'html':
            '<h2>开头</h2>${List.filled(1000, '<p>测试段落</p>').join()}<h2>末节</h2>',
      });
      await tester.runAsync(() async {
        await tester.pumpWidget(
          MaterialApp(
            home: BlogArticlePage.authenticated(
              api: _TestBlogApi(Uri.parse('https://blog.example.test/')),
              post: post,
            ),
          ),
        );
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        for (var i = 0; i < 100 && find.text('开头').evaluate().isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 30));
          await tester.pump();
        }
      });
      expect(find.text('开头'), findsOneWidget);
      expect(find.text('测试段落').evaluate().length, lessThan(100));
      expect(find.text('末节'), findsNothing);
      await tester.tap(find.byTooltip('展开快捷菜单'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('文章目录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('末节'));
      await tester.pumpAndSettle();
      expect(find.text('末节'), findsOneWidget);
      await tester.tap(find.byTooltip('展开快捷菜单'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('回到顶部'));
      await tester.pumpAndSettle();
      expect(find.text('开头'), findsOneWidget);
    },
  );

  testWidgets('article outline navigates to a nested heading', (tester) async {
    final paragraphs = List.filled(30, '<p>正文段落</p>').join();
    final post = BlogPost({
      'id': 1,
      'title': '目录测试',
      'html': '<h2>第一节</h2>$paragraphs<h3>目标小节</h3>$paragraphs',
    });
    await tester.pumpWidget(
      MaterialApp(
        home: BlogArticlePage.authenticated(
          api: _TestBlogApi(Uri.parse('https://blog.example.test/')),
          post: post,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final heading = find.text('目标小节');
    expect(heading, findsNothing);
    await tester.tap(find.byTooltip('展开快捷菜单'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('文章目录'));
    await tester.pumpAndSettle();
    final outline = find.byType(BackdropFilter);
    expect(outline, findsOneWidget);
    expect(tester.getSize(outline).width, lessThan(400));
    expect(tester.getTopLeft(outline).dy, lessThan(120));
    expect(tester.getSize(outline).height, lessThan(300));
    final first = find.descendant(of: outline, matching: find.text('第一节'));
    final nested = find.descendant(of: outline, matching: heading);
    expect(
      tester.getTopLeft(nested).dx,
      greaterThan(tester.getTopLeft(first).dx),
    );
    await tester.tap(nested);
    await tester.pumpAndSettle();

    expect(outline, findsNothing);
    expect(tester.getTopLeft(heading).dy, inInclusiveRange(50.0, 250.0));
  });

  testWidgets('appearance is saved and applies to the app and nested pages', (
    tester,
  ) async {
    final store = _MemoryStore();
    final menu = AppMenuController(store);
    final appearance = AppearanceController(store);
    final blog = BlogSettingsController(store);
    final planner = createPlanner(store);
    await menu.load();
    await appearance.load();
    await blog.load();
    await planner.load();
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await tester.pumpWidget(
      ConsoleApp(
        modules: [
          plannerModule(planner),
          blogModule(blog, menu, api: _TestBlogApi.new),
        ],
        menu: menu,
        appearance: appearance,
        connections: const SizedBox.shrink(),
      ),
    );
    await tester.pumpAndSettle();
    Brightness brightness() =>
        Theme.of(tester.element(find.byType(Scaffold).first)).brightness;
    expect(brightness(), Brightness.light);
    await tester.tap(find.widgetWithText(NavigationDestination, '设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('深色'));
    await tester.pumpAndSettle();
    expect(brightness(), Brightness.dark);
    final panel = find.byType(Panel).first;
    final card = tester.widget<Material>(
      find.descendant(of: panel, matching: find.byType(Material)).first,
    );
    expect(card.color!.computeLuminance(), lessThan(.12));
    final reloaded = AppearanceController(store);
    await reloaded.load();
    expect(reloaded.value, ThemeMode.dark);

    await tester.tap(find.widgetWithText(NavigationDestination, '计划'));
    await tester.pumpAndSettle();
    expect(brightness(), Brightness.dark);
    await tester.tap(find.byTooltip('切换计划视图'));
    await tester.pumpAndSettle();
    expect(find.text('汇总'), findsOneWidget);
    await tester.tap(find.text('汇总'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(NavigationDestination, '设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('浅色'));
    await tester.pumpAndSettle();
    expect(brightness(), Brightness.light);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expect(brightness(), Brightness.light);
    await tester.tap(find.text('跟随系统'));
    await tester.pumpAndSettle();
    expect(brightness(), Brightness.dark);
  });

  test(
    'recent blog cache keeps fifteen distinct reads across app restarts',
    () async {
      final store = _MemoryStore();
      final cache = BlogReadingCache(store);
      final site = Uri.parse('https://blog.example.test/');
      final otherSite = Uri.parse('https://blog.example.test/other/');
      await Future.wait([
        for (var id = 1; id <= 16; id++)
          cache.remember(site, _OfflineBlogApi.sample(id)),
      ]);
      await cache.remember(site, _OfflineBlogApi.sample(3));
      await cache.remember(otherSite, _OfflineBlogApi.sample(3));

      final reopened = BlogReadingCache(store);
      expect((await reopened.recent(site)).map((item) => item.id), [
        3,
        16,
        15,
        14,
        13,
        12,
        11,
        10,
        9,
        8,
        7,
        6,
        5,
        4,
      ]);
      expect(await reopened.find(site, 2), isNull);
      expect((await reopened.find(otherSite, 3))?.html, '<p>离线正文 3</p>');
      await reopened.forget(otherSite, 3);
      expect(await reopened.recent(otherSite), isEmpty);
      expect((await reopened.find(site, 3))?.title, '离线文章 3');
    },
  );

  testWidgets(
    'cached text appears while revalidating and changes only after the response',
    (tester) async {
      final api = _OfflineBlogApi(Uri.parse('https://blog.example.test/'));
      final cache = BlogReadingCache(_MemoryStore());
      final old = _OfflineBlogApi.sample(1);
      await cache.remember(api.home, old);
      api.articleDelay = const Duration(seconds: 3);
      api.response = BlogPost({...old.toJson(), 'html': '<p>更新正文</p>'});
      await tester.pumpWidget(
        MaterialApp(
          home: BlogArticlePage(
            api: api,
            post: old,
            readingCache: cache,
            initiallyOffline: false,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 40));
      expect(find.text('离线正文 1'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('正在阅读离线缓存。'), findsNothing);
      await tester.pump(api.articleDelay);
      await tester.pumpAndSettle();
      expect(find.text('更新正文'), findsOneWidget);
      expect((await cache.find(api.home, 1))?.html, api.response!.html);
    },
  );

  testWidgets('blog opens recent articles when either request fails', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = _OfflineBlogApi(Uri.parse('https://blog.example.test/'));
    final store = _MemoryStore();
    final refresh = ValueNotifier(0);
    addTearDown(refresh.dispose);

    Future<void> start(Key key) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BlogPostsPage(
              key: key,
              api: api,
              refresh: refresh,
              readingCache: BlogReadingCache(store),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await start(const ValueKey(1));
    await tester.tap(find.text('离线文章 1'));
    await tester.pumpAndSettle();
    expect(find.text('离线正文 1'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    api.articleStatus = 503;
    await tester.tap(find.text('离线文章 1'));
    await tester.pumpAndSettle();
    expect(find.text('服务器请求失败'), findsOneWidget);
    expect(find.text('正在阅读离线缓存。'), findsOneWidget);
    expect(find.text('离线正文 1'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    api.feedFails = true;
    await start(const ValueKey(2));
    expect(find.text('服务器请求失败'), findsOneWidget);
    expect(find.text('以下是已缓存的最近阅读文章。'), findsOneWidget);
    api.feedDelay = const Duration(seconds: 2);
    await tester.tap(find.text('重试连接'));
    await tester.pump();
    expect(find.text('正在重试…'), findsOneWidget);
    expect(find.text('离线文章 1'), findsOneWidget);
    await tester.pump(api.feedDelay);
    await tester.pumpAndSettle();
    api.feedDelay = Duration.zero;
    final attempted = api.articleCalls;
    await tester.tap(find.text('离线文章 1'));
    await tester.pumpAndSettle();
    expect(api.articleCalls, attempted);
    expect(find.text('离线正文 1'), findsOneWidget);

    api.articleStatus = 404;
    await tester.tap(find.text('重试连接'));
    await tester.pumpAndSettle();
    expect(find.text('这篇文章已下架或不存在。'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('离线文章 1'), findsNothing);
    expect(find.text('当前博客还没有可离线阅读的文章。'), findsOneWidget);
    api.feedFails = false;
    await tester.tap(find.text('重试连接'));
    await tester.pumpAndSettle();
    expect(find.text('服务器请求失败'), findsNothing);
    expect(find.text('离线文章 1'), findsOneWidget);
  });

  test('legacy planner records retain their date, type and completion', () {
    final legacy = PlanEntry.fromJson({
      'id': 'old',
      'title': '旧注意事项',
      'isNote': true,
      'done': false,
      'scheduledAt': '2026-11-24T02:20:00Z',
    });
    expect(legacy.kind, PlanKind.note);
    expect(legacy.scheduledAt!.toUtc(), DateTime.utc(2026, 11, 24, 2, 20));
    expect(legacy.details, isEmpty);
    expect(legacy.urgency, PlanUrgency.normal);
    expect(legacy.appearsToday(legacy.scheduledAt!), isTrue);
  });

  testWidgets(
    'planner adds tasks and ideas with optional details and urgency',
    (tester) async {
      final store = _MemoryStore();
      final menu = AppMenuController(store);
      final planner = createPlanner(store);
      await store.put('plan_entries', 'weekly', {
        'id': 'weekly',
        'title': '原来的周计划',
        'kind': 'task',
        'period': 'week',
        'date': '2026-11-01',
        'tags': ['实验'],
        'category': '科研',
      });
      await store.put('plan_entries', 'monthly', {
        'id': 'monthly',
        'title': '原来的月计划',
        'kind': 'task',
        'period': 'month',
        'date': '2026-12-01',
        'done': true,
      });
      await menu.load();
      await planner.load();
      await tester.pumpWidget(
        ConsoleApp(
          modules: [plannerModule(planner)],
          menu: menu,
          connections: const SizedBox.shrink(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NavigationDestination, '计划'));
      await tester.pumpAndSettle();
      final viewMenu = find.byTooltip('切换计划视图');
      final planTitle = find.descendant(
        of: find.byType(AppBar),
        matching: find.text('计划'),
      );
      expect(
        tester.getCenter(viewMenu).dx,
        greaterThan(tester.getCenter(planTitle).dx),
      );
      Future<void> selectPlanView(String label) async {
        await tester.tap(viewMenu);
        await tester.pumpAndSettle();
        await tester.tap(
          find.ancestor(
            of: find.text(label),
            matching: find.byWidgetPredicate(
              (widget) => widget is PopupMenuItem,
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await selectPlanView('任务');
      expect(find.text('周计划'), findsNothing);
      expect(find.text('原来的周计划'), findsOneWidget);
      expect(find.text('原来的月计划'), findsNothing);
      Future<void> add() async {
        await tester.tap(find.byType(FloatingActionButton));
        await tester.pumpAndSettle();
      }

      await add();
      expect(find.text('准备做什么'), findsOneWidget);
      expect(find.text('描述'), findsOneWidget);
      expect(find.text('正文'), findsNothing);
      expect(find.byTooltip('类型：任务'), findsNothing);
      expect(find.byTooltip('长期任务'), findsOneWidget);
      expect(find.byIcon(Icons.schedule), findsNothing);
      expect(find.widgetWithText(NavigationDestination, '计划'), findsOneWidget);
      expect(find.text('原来的周计划'), findsOneWidget);
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText).first)
            .focusNode
            .hasFocus,
        isTrue,
      );
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      expect(
        tester.getBottomRight(find.byTooltip('保存')).dy,
        lessThanOrEqualTo(544),
      );
      tester.view.resetViewInsets();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('长期任务'));
      await tester.pumpAndSettle();
      final scheduleColors = [
        for (final label in ['长期任务', '周任务', '日任务'])
          (tester
                      .widget<ChoiceChip>(
                        find.descendant(
                          of: find.byType(PlanEditor),
                          matching: find.widgetWithText(ChoiceChip, label),
                        ),
                      )
                      .label
                  as Text)
              .style!
              .color,
      ];
      expect(scheduleColors.toSet(), hasLength(3));
      final weeklySchedule = find.descendant(
        of: find.byType(PlanEditor),
        matching: find.widgetWithText(ChoiceChip, '周任务'),
      );
      await tester.tap(weeklySchedule);
      await tester.pumpAndSettle();
      expect(find.byType(CalendarDatePicker), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, '本周'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, '下周'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, '本周整理实验数据');
      await tester.tap(find.byTooltip('优先级'));
      await tester.pumpAndSettle();
      final rows = [
        for (final level in ['低', '普通', '紧急'])
          find.byWidgetPredicate(
            (widget) =>
                widget is ListTile && (widget.title as Text?)?.data == level,
          ),
      ];
      final flags = rows
          .map((row) => tester.widget<ListTile>(row).leading! as Icon)
          .toList();
      expect(flags.map((flag) => flag.color).toSet(), hasLength(3));
      expect(flags.map((flag) => flag.icon), everyElement(Icons.flag_rounded));
      expect(
        tester.getTopLeft(rows.last).dy,
        lessThan(tester.getTopLeft(find.byTooltip('优先级')).dy),
      );
      expect(
        tester.getTopLeft(rows.first).dy,
        lessThan(tester.getTopLeft(rows.last).dy),
      );
      expect(tester.getSize(rows.first).width, lessThan(200));
      expect(find.byType(SimpleDialog), findsNothing);
      await tester.tap(rows.last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('保存'));
      await tester.pumpAndSettle();
      expect(find.text('本周整理实验数据'), findsOneWidget);
      expect(find.byType(TextFormField), findsNothing);
      final added = planner.items.singleWhere(
        (entry) => entry.title == '本周整理实验数据',
      );
      expect(added.plannedDate, DateUtils.dateOnly(DateTime.now()));
      expect(added.schedule, PlanSchedule.ongoing);
      expect(
        added.appearsToday(DateTime.now().add(const Duration(days: 10))),
        isTrue,
      );
      expect(added.details, isEmpty);
      expect(added.category, isEmpty);
      expect(added.urgency, PlanUrgency.urgent);
      expect(
        tester.getTopLeft(find.text(added.title)).dy,
        lessThan(tester.getTopLeft(find.text('原来的周计划')).dy),
      );
      expect(added.withDone(true).urgency, PlanUrgency.urgent);
      expect(
        planner.items.singleWhere((entry) => entry.id == 'monthly').done,
        isTrue,
      );
      Finder checkboxFor(String title) => find.descendant(
        of: find.widgetWithText(ListTile, title),
        matching: find.byType(Checkbox),
      );
      await tester.tap(checkboxFor(added.title));
      await tester.pumpAndSettle();
      expect(find.text('完成任务？'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await tester.pumpAndSettle();
      expect(planner.items.contains(added), isTrue);
      expect(find.text('任务已完成'), findsNothing);
      await tester.tap(find.text(added.title));
      await tester.pumpAndSettle();
      expect(find.text('编辑任务'), findsOneWidget);
      expect(find.byTooltip('取消'), findsNothing);
      expect(find.byTooltip('保存'), findsNothing);
      expect(find.widgetWithText(NavigationDestination, '计划'), findsNothing);
      expect(find.widgetWithText(ActionChip, '紧急'), findsOneWidget);
      final editorTop = tester.getTopLeft(find.byType(PlanEditor)).dy;
      expect(editorTop, tester.getBottomRight(find.byType(AppBar)).dy);
      expect(
        tester.getTopLeft(find.byType(TextFormField).first).dy,
        lessThan(editorTop + 24),
      );
      final body = find.byWidgetPredicate(
        (widget) => widget is TextField && widget.decoration?.hintText == '正文',
      );
      await tester.enterText(body, '第一行\n第二行');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(
        planner.items.singleWhere((entry) => entry.id == added.id).content,
        '第一行\n第二行',
      );
      await tester.tap(find.byTooltip('长期任务'));
      await tester.pumpAndSettle();
      await tester.tap(weeklySchedule);
      await tester.pumpAndSettle();
      expect(find.text('选择周'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, '确定'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(ActionChip),
          matching: find.textContaining('周任务 ·'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('分类'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ActionChip, '新建分类'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('青色'));
      await tester.enterText(
        find.byWidgetPredicate(
          (widget) =>
              widget is TextField && widget.decoration?.hintText == '输入分类名称',
        ),
        '项目',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ActionChip, '项目'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).at(1), '返回前修改的描述');
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      final weekly = planner.items.singleWhere((entry) => entry.id == added.id);
      expect(weekly.content, '第一行\n第二行');
      expect(weekly.details, '返回前修改的描述');
      expect(weekly.schedule, PlanSchedule.week);
      expect(weekly.category, '项目');
      expect(weekly.categoryColor, PlanLabelColor.teal);
      expect(weekly.date!.weekday, DateTime.monday);
      expect(weekly.appearsToday(DateTime.now()), isTrue);
      expect(
        weekly.appearsToday(weekly.date!.add(const Duration(days: 7))),
        isFalse,
      );
      Color? badgeColor(String label) => tester
          .widget<Text>(
            find.descendant(
              of: find.widgetWithText(ListTile, weekly.title),
              matching: find.text(label),
            ),
          )
          .style!
          .color;
      final weekColor = badgeColor('周任务');
      final urgentColor = badgeColor('紧急');
      final categoryColor = badgeColor('项目');
      expect(weekColor, scheduleColors[1]);
      expect(urgentColor, isNot(weekColor));
      await selectPlanView('周任务');
      expect(find.text(weekly.title), findsOneWidget);
      expect(find.text('原来的周计划'), findsNothing);
      await selectPlanView('日任务');
      expect(find.widgetWithText(ChoiceChip, '日任务'), findsNothing);
      expect(find.text(weekly.title), findsNothing);
      await tester.tap(find.byTooltip('添加日任务'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, weekly.title));
      await tester.pumpAndSettle();
      final pinned = planner.items.singleWhere(
        (entry) => entry.id == weekly.id,
      );
      expect(pinned.schedule, PlanSchedule.week);
      expect(pinned.inDailyList(DateTime.now()), isTrue);
      expect(
        pinned.inDailyList(DateTime.now().add(const Duration(days: 1))),
        isFalse,
      );
      expect(pinned.withDone(true).inDailyList(DateTime.now()), isFalse);
      expect(find.text('今日安排'), findsOneWidget);
      await tester.tap(find.widgetWithText(NavigationDestination, '首页'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(weekly.title));
      expect(badgeColor('周任务'), weekColor);
      expect(badgeColor('紧急'), urgentColor);
      expect(badgeColor('项目'), categoryColor);
      expect(find.text('今日安排'), findsOneWidget);
      await tester.tap(find.widgetWithText(NavigationDestination, '计划'));
      await tester.pumpAndSettle();
      await selectPlanView('日任务');
      await tester.tap(find.byTooltip('移出所选日程'));
      await tester.pumpAndSettle();
      expect(find.text(weekly.title), findsNothing);
      expect(
        planner.items.singleWhere((entry) => entry.id == weekly.id).schedule,
        PlanSchedule.week,
      );

      await selectPlanView('想法');
      expect(find.text('本周整理实验数据'), findsNothing);
      await add();
      await tester.enterText(find.byType(TextFormField).first, '对比两个实验版本');
      await tester.enterText(find.byType(TextFormField).last, '保持参数一致');
      await tester.tap(find.byTooltip('标签'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilterChip, '实验'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ActionChip, '新建标签'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('玫红色'));
      await tester.enterText(find.byType(TextField).last, '复查');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('分类'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(FilterChip, '科研'), findsOneWidget);
      expect(find.widgetWithText(FilterChip, '任务'), findsOneWidget);
      expect(
        tester
            .widget<FilterChip>(find.widgetWithText(FilterChip, '项目'))
            .labelStyle!
            .color,
        categoryColor,
      );
      await tester.tap(find.widgetWithText(FilterChip, '想法'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('保存'));
      await tester.pumpAndSettle();
      expect(find.text('保持参数一致'), findsOneWidget);
      final reloaded = createPlanner(store);
      await reloaded.load();
      expect(
        reloaded.items.singleWhere((entry) => entry.id == weekly.id).content,
        '第一行\n第二行',
      );
      final idea = reloaded.items.singleWhere(
        (entry) => entry.kind == PlanKind.idea,
      );
      expect(idea.details, '保持参数一致');
      expect(idea.urgency, PlanUrgency.none);
      expect(idea.tags, ['实验', '复查']);
      expect(idea.tagColors['复查'], PlanLabelColor.rose);
      expect(
        reloaded.items
            .singleWhere((entry) => entry.id == weekly.id)
            .categoryColor,
        PlanLabelColor.teal,
      );
      expect(idea.category, '想法');
      expect(idea.appearsToday(DateTime.now()), isFalse);
      await tester.tap(find.text(idea.title));
      await tester.pumpAndSettle();
      expect(find.byTooltip('标签：实验、复查'), findsOneWidget);
      expect(find.byTooltip('分类：想法'), findsOneWidget);
      expect(find.widgetWithText(ActionChip, '#实验'), findsOneWidget);
      expect(find.widgetWithText(ActionChip, '#复查'), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(checkboxFor(idea.title));
      await tester.pumpAndSettle();
      expect(find.text('完成想法？'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField), '验证后值得继续');
      await tester.tap(find.text('确认完成'));
      await tester.pumpAndSettle();
      expect(find.text(idea.title), findsNothing);
      final completion = find.widgetWithText(SnackBar, '想法已完成');
      expect(completion, findsOneWidget);
      expect(
        find.descendant(
          of: completion,
          matching: find.byIcon(Icons.check_rounded),
        ),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(completion, findsNothing);
      await selectPlanView('已完成');
      expect(find.text('原来的月计划'), findsOneWidget);
      expect(find.text(idea.title), findsOneWidget);
      expect(find.text('完成感想 · 验证后值得继续'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.widgetWithText(ListTile, idea.title),
          matching: find.byTooltip('删除记录'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('移到最近删除？'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, '移到最近删除'));
      await tester.pumpAndSettle();
      expect(find.text(idea.title), findsNothing);
      await reloaded.load();
      final deleted = reloaded.items.singleWhere(
        (entry) => entry.id == idea.id,
      );
      expect(deleted.deletedAt, isNotNull);
      expect(deleted.done, isTrue);
      await selectPlanView('最近删除');
      expect(find.text(idea.title), findsOneWidget);
      await tester.tap(find.text('恢复'));
      await tester.pumpAndSettle();
      expect(find.text(idea.title), findsNothing);
      await selectPlanView('已完成');
      expect(find.text(idea.title), findsOneWidget);
      await reloaded.load();
      expect(
        reloaded.items.singleWhere((entry) => entry.id == idea.id).deletedAt,
        isNull,
      );
      expect(
        reloaded.items
            .singleWhere((entry) => entry.id == idea.id)
            .completionNote,
        '验证后值得继续',
      );
    },
  );

  testWidgets('calendar shows previews and switches the task list by date', (
    tester,
  ) async {
    final store = _MemoryStore();
    final planner = createPlanner(store);
    final menu = AppMenuController(store);
    final today = DateUtils.dateOnly(DateTime.now());
    final tomorrow = DateUtils.addDaysToDate(today, 1);
    await menu.load();
    await planner.load();
    await planner.save(PlanEntry(id: 'today', title: '今天的测试任务', date: today));
    await planner.save(
      PlanEntry(id: 'tomorrow', title: '明天的测试任务', date: tomorrow),
    );
    await planner.save(
      PlanEntry(
        id: 'complete',
        title: '已归档的任务',
        date: today,
        done: true,
        completedAt: tomorrow,
      ),
    );
    await planner.save(
      const PlanEntry(id: 'idea', title: '无日期的想法', kind: PlanKind.idea),
    );
    await planner.save(
      PlanEntry(
        id: 'late',
        title: '已逾期的任务',
        date: DateUtils.addDaysToDate(today, -1),
      ),
    );
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ConsoleApp(
        modules: [plannerModule(planner, calendarStore: store)],
        menu: menu,
        connections: const SizedBox.shrink(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(NavigationDestination, '计划'));
    await tester.pumpAndSettle();
    final todayTask = find.widgetWithText(ListTile, '今天的测试任务');
    final tomorrowTask = find.widgetWithText(ListTile, '明天的测试任务');
    expect(todayTask, findsOneWidget);
    expect(tomorrowTask, findsNothing);
    if (tomorrow.month != today.month) {
      await tester.tap(find.byTooltip('下个月'));
      await tester.pumpAndSettle();
    }
    final cell = find.bySemanticsLabel(
      '${tomorrow.month}月${tomorrow.day}日，1 项任务',
    );
    expect(
      find.descendant(of: cell, matching: find.text('明天的测试任务')),
      findsOneWidget,
    );
    await tester.tap(cell);
    await tester.pumpAndSettle();
    expect(todayTask, findsNothing);
    expect(tomorrowTask, findsOneWidget);
    await tester.tap(find.byTooltip('切换计划视图'));
    await tester.pumpAndSettle();
    Finder menuLabel(String label) => find.descendant(
      of: find.byWidgetPredicate((widget) => widget is PopupMenuItem),
      matching: find.text(label),
    );
    expect(find.text('全部'), findsNothing);
    expect(
      tester.getTopLeft(menuLabel('汇总')).dy,
      greaterThan(tester.getTopLeft(menuLabel('日历')).dy),
    );
    expect(
      tester.getTopLeft(menuLabel('汇总')).dy,
      lessThan(tester.getTopLeft(menuLabel('任务')).dy),
    );
    expect(
      tester.getTopLeft(menuLabel('想法')).dy,
      greaterThan(tester.getTopLeft(menuLabel('任务')).dy),
    );
    expect(
      tester.getTopLeft(menuLabel('已完成')).dy,
      greaterThan(tester.getTopLeft(menuLabel('长期任务')).dy),
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    Future<void> selectView(String label) async {
      await tester.tap(find.byTooltip('切换计划视图'));
      await tester.pumpAndSettle();
      await tester.tap(menuLabel(label));
      await tester.pumpAndSettle();
    }

    Future<void> toggleDayType() async {
      await tester.tap(find.widgetWithText(ActionChip, '记录类型'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(CheckboxListTile, '注意事项'), findsNothing);
      expect(find.widgetWithText(CheckboxListTile, '目标'), findsNothing);
      await tester.tap(find.widgetWithText(CheckboxListTile, '日任务'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '确定'));
      await tester.pumpAndSettle();
    }

    await toggleDayType();
    expect(tomorrowTask, findsNothing);
    expect(find.text('全部记录汇总'), findsNothing);
    await selectView('汇总');
    expect(find.byTooltip('上个月'), findsNothing);
    expect(find.text('全部记录汇总'), findsOneWidget);
    expect(find.text('日任务 4'), findsOneWidget);
    expect(find.text('想法 1'), findsOneWidget);
    expect(find.text('注意事项 0'), findsNothing);
    expect(find.text('目标 0'), findsNothing);
    expect(find.text('建议优先完成'), findsOneWidget);
    expect(find.text('已逾期 1 天'), findsOneWidget);
    expect(find.text('今天截止'), findsOneWidget);
    expect(find.text('还有 1 天截止'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('已逾期 1 天')).dy,
      lessThan(tester.getTopLeft(find.text('还有 1 天截止')).dy),
    );
    expect(find.text('按类型查看全部'), findsOneWidget);
    expect(find.widgetWithText(ListTile, '已归档的任务'), findsOneWidget);
    expect(find.widgetWithText(ListTile, '无日期的想法'), findsOneWidget);
    expect(
      (await CalendarFilters.load(store)).types,
      isNot(contains(CalendarEntryType.day)),
    );
    await selectView('日历');
    await toggleDayType();
    expect(find.widgetWithText(ActionChip, '状态 · 待办'), findsNothing);
    expect(tomorrowTask, findsOneWidget);
    expect(find.widgetWithText(ListTile, '已归档的任务'), findsNothing);
    await planner.save(
      PlanEntry(
        id: 'legacy-note',
        title: '旧版注意事项',
        kind: PlanKind.note,
        date: tomorrow,
      ),
    );
    await planner.save(
      PlanEntry(
        id: 'legacy-goal',
        title: '旧版目标',
        kind: PlanKind.goal,
        date: tomorrow,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ActionChip, '记录类型'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(CheckboxListTile, '注意事项'), findsOneWidget);
    expect(find.widgetWithText(CheckboxListTile, '目标'), findsOneWidget);
  });

  testWidgets(
    'schedule adds existing and new tasks to selected days and weeks',
    (tester) async {
      final store = _MemoryStore();
      final planner = createPlanner(store);
      final menu = AppMenuController(store);
      await menu.load();
      await planner.load();
      const task = PlanEntry(
        id: 'existing',
        title: '已有的长期任务',
        schedule: PlanSchedule.ongoing,
      );
      await planner.save(task);
      await tester.pumpWidget(
        ConsoleApp(
          modules: [plannerModule(planner)],
          menu: menu,
          connections: const SizedBox.shrink(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NavigationDestination, '计划'));
      await tester.pumpAndSettle();
      Future<void> selectView(String label) async {
        await tester.tap(find.byTooltip('切换计划视图'));
        await tester.pumpAndSettle();
        expect(find.text('编排日程'), findsNothing);
        await tester.tap(
          find.ancestor(
            of: find.text(label),
            matching: find.byWidgetPredicate(
              (widget) => widget is PopupMenuItem,
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await selectView('日任务');
      var addButton = '添加日任务';

      Future<void> addExisting() async {
        await tester.tap(find.byTooltip(addButton));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ListTile, task.title));
        await tester.pumpAndSettle();
        expect(find.text(task.title), findsOneWidget);
      }

      Future<void> create(String button, String title) async {
        await tester.tap(find.byTooltip(addButton));
        await tester.pumpAndSettle();
        await tester.tap(find.text(button));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextFormField).first, title);
        await tester.tap(find.byTooltip('保存'));
        await tester.pumpAndSettle();
        expect(find.text(title), findsOneWidget);
      }

      final today = DateUtils.dateOnly(DateTime.now());
      final tomorrow = DateUtils.addDaysToDate(today, 1);
      await tester.tap(find.byIcon(Icons.today_outlined));
      await tester.pumpAndSettle();
      expect(find.text('选择日期'), findsOneWidget);
      expect(find.byType(ChoiceChip), findsNothing);
      final calendar = find.byType(CalendarDatePicker);
      if (today.month != tomorrow.month) {
        final localizations = MaterialLocalizations.of(
          tester.element(calendar),
        );
        await tester.tap(find.byTooltip(localizations.nextMonthTooltip));
        await tester.pumpAndSettle();
      }
      await tester.tap(
        find
            .descendant(of: calendar, matching: find.text('${tomorrow.day}'))
            .hitTestable(),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '确定'));
      await tester.pumpAndSettle();
      await addExisting();
      await create('新建日任务', '新建的日任务');
      await tester.tap(find.byTooltip('后一天'));
      await tester.pumpAndSettle();
      expect(find.text(task.title), findsNothing);
      await addExisting();
      final afterTomorrow = DateUtils.addDaysToDate(today, 2);

      await selectView('周任务');
      addButton = '添加周任务';
      await tester.tap(find.byTooltip('下一周'));
      await tester.pumpAndSettle();
      await addExisting();
      await create('新建周任务', '新建的周任务');
      final selectedWeek = planWeekStart(DateUtils.addDaysToDate(today, 7));
      final reloaded = createPlanner(store);
      await reloaded.load();
      final assigned = reloaded.items.singleWhere(
        (entry) => entry.id == task.id,
      );
      expect(assigned.schedule, PlanSchedule.ongoing);
      expect(assigned.assignedDays, [tomorrow, afterTomorrow]);
      expect(assigned.assignedWeeks, [selectedWeek]);
      expect(
        reloaded.items.singleWhere((entry) => entry.title == '新建的日任务').date,
        tomorrow,
      );
      final week = reloaded.items.singleWhere(
        (entry) => entry.title == '新建的周任务',
      );
      expect(week.date, selectedWeek);
      expect(week.schedule, PlanSchedule.week);
      await tester.tap(find.byTooltip('移出所选日程'));
      await tester.pumpAndSettle();
      expect(find.text(task.title), findsNothing);
      final updated = planner.items.singleWhere((entry) => entry.id == task.id);
      expect(updated.assignedDays, [tomorrow, afterTomorrow]);
      expect(updated.assignedWeeks, isEmpty);
    },
  );

  testWidgets('planner settings change the home card and persist', (
    tester,
  ) async {
    final store = _MemoryStore();
    final planner = createPlanner(store);
    final settings = createPlannerSettings(store);
    final menu = AppMenuController(store);
    final today = DateUtils.dateOnly(DateTime.now());
    await menu.load();
    await planner.load();
    await settings.load();
    for (var index = 1; index <= 4; index++) {
      await planner.save(
        PlanEntry(id: '$index', title: '日任务 $index', date: today),
      );
    }
    await planner.save(
      PlanEntry(
        id: 'ongoing',
        title: '长期待办',
        date: today,
        schedule: PlanSchedule.ongoing,
      ),
    );
    await tester.pumpWidget(
      ConsoleApp(
        modules: [plannerModule(planner, settings: settings)],
        menu: menu,
        connections: const SizedBox.shrink(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('还有 2 项待办'), findsOneWidget);

    Future<void> openSettings() async {
      await tester.tap(find.widgetWithText(NavigationDestination, '设置'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('计划设置'));
      await tester.pumpAndSettle();
    }

    Future<void> returnHome() async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NavigationDestination, '首页'));
      await tester.pumpAndSettle();
    }

    await openSettings();
    expect(find.text('示例预览'), findsOneWidget);
    expect(find.text('展示注意事项'), findsNothing);
    expect(find.text('整理实验数据'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, '5 条'));
    await tester.pumpAndSettle();
    final ongoing = find.widgetWithText(SwitchListTile, '纳入长期任务');
    await tester.ensureVisible(ongoing);
    await tester.tap(ongoing);
    await tester.pumpAndSettle();
    await returnHome();
    expect(find.text('日任务 1'), findsOneWidget);
    expect(find.text('长期待办'), findsNothing);
    expect(find.text('还有 2 项待办'), findsNothing);

    await openSettings();
    await tester.tap(find.text('进度概览'));
    await tester.pumpAndSettle();
    expect(find.text('计划进度'), findsOneWidget);
    expect(find.text('整理实验数据'), findsNothing);
    await returnHome();
    expect(find.text('计划进度'), findsOneWidget);
    expect(find.text('今日完成'), findsOneWidget);
    expect(find.text('已逾期'), findsOneWidget);

    await openSettings();
    await tester.tap(find.text('精简提示'));
    await tester.pumpAndSettle();
    expect(find.text('3 项待办 · 1 项紧急'), findsOneWidget);
    await returnHome();
    expect(find.text('4 项待办'), findsOneWidget);
    final reloaded = createPlannerSettings(store);
    await reloaded.load();
    expect(reloaded.items.single.layout, PlannerHomeLayout.compact);
    expect(reloaded.items.single.listLimit, 5);
    expect(reloaded.items.single.includeOngoing, isFalse);
  });

  test('GPU aggregation supports partial NVIDIA and AMD readings', () async {
    Future<SSHRunResult> run(String command) async {
      final source = switch (command) {
        final cmd when cmd.contains('query-compute-apps') => '0,GPU-one\n1,GPU-two\n\n@processes\nGPU-one,111\nGPU-one,222\nGPU-two,333\n',
        final cmd when cmd.contains('amd-smi process') =>
          '@gpu card2\ngpu,name,pid,vram_mem\n0,python,444,4 MB\n',
        final cmd when cmd.contains('scontrol listpids') =>
          '@user 111 alice\n@cg 111 0::/system.slice/slurmstepd.scope/job_42/step_batch\n'
              '@user 222 bob\n@cg 222 0::/user.slice/session-7.scope\n'
              '@job 444 99\n@user 444 dana\n',
        final cmd when cmd.contains('nvidia-smi') => '0, NVIDIA A100, 40, 10240, 40960, 51\n1, NVIDIA A100, 80, 20480, 40960, 58\n',
        _ => 'card2|AMD Radeon||2147483648|8589934592|52000\n',
      };
      final bytes = Uint8List.fromList(source.codeUnits);
      return SSHRunResult(
        output: bytes,
        stdout: bytes,
        stderr: Uint8List(0),
        exitCode: 0,
        exitSignal: null,
      );
    }

    final gpu = (await readGpus(run))!;
    expect(gpu.devices, hasLength(3));
    expect(gpu.load, (average: 60, count: 2));
    const gib = 1024 * 1024 * 1024;
    expect(gpu.memory, (used: 32 * gib, total: 88 * gib, count: 3));
    expect(gpu.devices.last.temperature, 52);
    expect(gpu.issues, isEmpty);
    final first = gpu.processesByDevice['GPU 0']!;
    expect(first.map((process) => process.user), ['alice', 'bob']);
    expect(first.first.slurmJob, '42');
    expect(first.last.slurmJob, isNull);
    expect(first.last.sourceChecked, isTrue);
    expect(gpu.processesByDevice['GPU 1']!.single.sourceChecked, isFalse);
    expect(gpu.processesByDevice['card2']!.single.slurmJob, '99');
  });

  test('no GPU available yields no snapshot', () async {
    final gpu = await readGpus((command) async {
      final nvidia = command.contains('nvidia-smi');
      return SSHRunResult(
        output: Uint8List(0),
        stdout: Uint8List(0),
        stderr: Uint8List(0),
        exitCode: nvidia ? 127 : 0,
        exitSignal: null,
      );
    });
    expect(gpu, isNull);
  });

  test(
    'only enabled workload collectors run and each reports its own outcome',
    () async {
      final commands = <String>[];
      Future<SSHRunResult> run(String command) async {
        commands.add(command);
        final slurm = command.contains('squeue');
        final bytes = Uint8List.fromList(
          slurm
              ? [
                  '187|RUNNING|2:14|alice|train|v2',
                  for (var index = 0; index < 44; index++)
                    '${188 + index}|PENDING|0:00|bob|experiment',
                  '',
                  '@SLURM_GPU_DETAILS',
                  'JobId=187 JobName=train|v2',
                  '   AllocTRES=cpu=6,gres/gpu=3,gres/gpu:a40=3',
                  '     Nodes=compute1 CPU_IDs=0-5 Mem=2048 GRES=gpu:a40:3(IDX:0,2-3)',
                  '     Nodes=compute2 CPU_IDs=0-5 Mem=2048 GRES_IDX=gpu:volta(IDX:1)',
                  'JobId=188 JobName=experiment',
                  '   JobState=PENDING Reason=Resources',
                  '   ReqTRES=cpu=6,gres/gpu=2',
                  '   TresPerNode=gres/gpu:a100:2',
                  '',
                  '@SLURM_CAPACITY',
                  'NodeName=compute1 State=MIXED CPUAlloc=10 CPUEfctv=30 CPUTot=32 RealMemory=131072 MemSpecLimit=1024 AllocMem=32768 CfgTRES=cpu=32,gres/gpu=4,gres/gpu:a40=4 AllocTRES=cpu=10,gres/gpu=2,gres/gpu:a40=2',
                  'NodeName=compute2 State=IDLE CPUAlloc=0 CPUTot=16 RealMemory=65536 AllocMem=0 Gres=(null) AllocTRES=',
                  'NodeName=compute3 State=IDLE+DRAIN CPUAlloc=0 CPUTot=16 RealMemory=65536 AllocMem=0 Gres=(null)',
                ].join('\n').codeUnits
              : [],
        );
        return SSHRunResult(
          output: bytes,
          stdout: bytes,
          stderr: Uint8List(0),
          exitCode: slurm ? 0 : 127,
          exitSignal: null,
        );
      }

      expect(await readWorkloads(const ServerMonitorSettings(), run), isEmpty);
      expect(commands, isEmpty);
      final settings = const ServerMonitorSettings()
          .set(MonitorOption.slurm, true)
          .set(MonitorOption.docker, true);
      final sections = await readWorkloads(settings, run);
      expect(commands, hasLength(2));
      expect(commands.first, isNot(contains('--user')));
      expect(sections.first.jobs, hasLength(45));
      expect(sections.first.limited, isFalse);
      expect(sections.first.jobs.first.name, 'train|v2');
      expect(sections.first.jobs.first.state, '运行中');
      expect(sections.first.jobs.first.slurm, (
        user: 'alice',
        jobId: '187',
        elapsed: '2:14',
      ));
      expect(sections.first.jobs.last.slurm?.user, 'bob');
      expect(sections.first.jobs.first.gpuLabels, [
        'GPU 0,2-3 · a40 · compute1',
        'GPU 1 · volta · compute2',
      ]);
      expect(sections.first.jobs[1].gpuLabels, ['每节点申请 a100 ×2']);
      expect(sections.first.jobs[1].pendingReason, '等待资源');
      expect(sections.first.slurmCapacity, {
        'compute1': (cpus: 20, memoryMiB: 97280, gpus: 2),
        'compute2': (cpus: 16, memoryMiB: 65536, gpus: 0),
      });
      expect(sections.first.jobs.last.gpuLabels, isEmpty);
      expect(sections.last.issue, contains('找不到'));
    },
  );

  testWidgets(
    'monitor options are saved independently for old server profiles',
    (tester) async {
      final store = _MemoryStore();
      await store.put('server_profiles', 'one', {
        'id': 'one',
        'name': '集群',
        'host': '192.0.2.10',
        'port': 22,
        'username': 'ops',
      });
      final profiles = createProfiles(store);
      await profiles.load();
      await profiles.save(
        const ServerProfile(
          id: 'two',
          name: '其他服务器',
          host: '192.0.2.11',
          port: 22,
          username: 'ops',
        ),
      );
      final menu = AppMenuController(store);
      await menu.load();
      await tester.pumpWidget(
        ConsoleApp(
          modules: [],
          menu: menu,
          connections: ConnectionSettings(profiles: profiles),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NavigationDestination, '设置'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('集群'));
      await tester.pumpAndSettle();
      final slurm = find.widgetWithText(SwitchListTile, 'Slurm 任务');
      expect(tester.widget<SwitchListTile>(slurm).value, isFalse);
      await tester.ensureVisible(slurm);
      await tester.tap(slurm);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('保存设置'));
      await tester.tap(find.text('保存设置'));
      await tester.pumpAndSettle();

      final reloaded = createProfiles(store);
      await reloaded.load();
      final first = reloaded.items.singleWhere(
        (profile) => profile.id == 'one',
      );
      final second = reloaded.items.singleWhere(
        (profile) => profile.id == 'two',
      );
      expect(first.monitor.shows(MonitorOption.slurm), isTrue);
      expect(first.monitor.shows(MonitorOption.cpu), isTrue);
      expect(second.monitor.shows(MonitorOption.slurm), isFalse);
    },
  );

  test(
    'Linux status reports CPU delta, available memory and local disk capacity',
    () {
      final snapshot = parseLinuxSnapshot('测试服务器', _linuxOutput);
      expect(snapshot.metrics.map((metric) => metric.percent), [30, 50, 40]);
      expect(snapshot.metrics.last.detail, '已用 42.9 GB\n总计 107.4 GB');
      expect(snapshot.system.os, 'Ubuntu 24.04 LTS');
      expect(snapshot.system.hostname, 'compute-01');
      expect(snapshot.system.kernel, '6.8.0-49-generic');
      expect(snapshot.system.architecture, 'x86_64');
      expect(
        snapshot.system.uptime,
        const Duration(days: 2, hours: 1, minutes: 1),
      );
      expect(snapshot.system.load, '0.24 / 0.36 / 0.40');
    },
  );

  test('disk capacity sums local filesystems and ignores repeated mounts', () {
    final snapshot = parseLinuxSnapshot('server', '''
Filesystem 1024-blocks Used Available Capacity Mounted on
/dev/root 100000000 20000000 80000000 20% /
/dev/sdb1 300000000 100000000 200000000 34% /data
/dev/sdb1 300000000 100000000 200000000 34% /mnt/duplicate
/dev/loop0 100000000 100000000 0 100% /snap
''');
    final disk = snapshot.metrics.single;
    expect(disk.percent, 30);
    expect(disk.detail, '已用 122.9 GB\n总计 409.6 GB');
  });

  testWidgets('saved profile can connect and publish its snapshot to home', (
    tester,
  ) async {
    final store = _MemoryStore();
    final menu = AppMenuController(store);
    final profiles = createProfiles(store);
    final reader = _TestStatusReader();
    final connection = ServerConnectionController(reader);
    final commands = _TestCommandRunner();
    FlutterSecureStorage.setMockInitialValues({});
    const passwords = SecureRememberedPasswords();
    await menu.load();
    await profiles.load();
    await profiles.save(
      const ServerProfile(
        id: 'saved',
        name: '测试服务器',
        host: '192.0.2.10',
        port: 22,
        username: 'ops',
      ),
    );
    await tester.pumpWidget(
      ConsoleApp(
        modules: [
          statusModule(
            connection,
            profiles,
            commandRunner: commands,
            passwords: passwords,
          ),
        ],
        menu: menu,
        connections: ConnectionSettings(
          profiles: profiles,
          passwords: passwords,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('未连接服务器'), findsOneWidget);
    await tester.tap(find.widgetWithText(NavigationDestination, '服务器'));
    await tester.pumpAndSettle();
    expect(find.text('已保存的服务器'), findsNothing);
    final picker = find.byWidgetPredicate(
      (widget) => widget is IconButton && widget.tooltip == '选择服务器',
    );
    await tester.tap(picker);
    await tester.pumpAndSettle();
    await tester.tap(find.text('测试服务器'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).obscureText,
      isTrue,
    );
    await tester.enterText(find.byType(TextFormField), 'test-password');
    await tester.tap(find.text('记住密码'));
    await tester.tap(find.widgetWithText(FilledButton, '连接'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('已核对，连接'));
    await tester.pumpAndSettle();
    expect(reader.requested?.id, 'saved');
    final profile = profiles.items.single;
    expect(await passwords.read(profile), 'test-password');
    expect(
      await passwords.read(
        const ServerProfile(
          id: 'saved',
          name: '测试服务器',
          host: '192.0.2.10',
          port: 2222,
          username: 'ops',
        ),
      ),
      isNull,
    );
    expect(find.text('30%'), findsOneWidget);
    tester.view.physicalSize = const Size(402, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpAndSettle();
    final resourceCardSizes = [
      for (final detail in [
        '采样 1 秒',
        '4.0 / 8.0 GiB',
        '已用 42.9 GB\n总计 107.4 GB',
      ])
        tester.getSize(
          find.ancestor(of: find.text(detail), matching: find.byType(Tooltip)),
        ),
    ];
    expect(resourceCardSizes.map((size) => size.height).toSet(), hasLength(1));
    await tester.tap(find.text('SSH 命令'));
    await tester.pumpAndSettle();
    expect(find.text('当前目录'), findsOneWidget);
    expect(find.text('/home/ops'), findsOneWidget);
    final input = find.byType(TextField);
    final keyboard = tester.widget<TextField>(input);
    expect(keyboard.obscureText, isFalse);
    expect(keyboard.enableSuggestions, isTrue);
    expect(keyboard.autocorrect, isFalse);
    expect(keyboard.enableIMEPersonalizedLearning, isFalse);
    await tester.enterText(input, 'cd /var/log');
    await tester.pump();
    expect(commands.command, isNull);
    await tester.tap(find.text('执行'));
    await tester.pumpAndSettle();
    expect(commands.startingDirectory, '/home/ops');
    expect(find.text('/var/log'), findsOneWidget);
    expect(tester.widget<TextField>(input).focusNode!.hasFocus, isTrue);
    await tester.enterText(input, 'printf hello');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pumpAndSettle();
    expect(commands.command, 'printf hello');
    expect(commands.startingDirectory, '/var/log');
    expect(tester.widget<TextField>(input).focusNode!.hasFocus, isTrue);
    expect(commands.target?.id, 'saved');
    expect(find.text('fixture output'), findsOneWidget);
    expect(find.text('退出码 0'), findsOneWidget);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.tap(find.byTooltip('复制输出'));
    await tester.pumpAndSettle();
    expect(copied, 'fixture output\nfixture stderr');
    expect(find.text('已复制输出'), findsOneWidget);
    expect(tester.widget<TextField>(input).focusNode!.hasFocus, isTrue);
    expect(
      tester.getTopLeft(find.text('fixture output')).dy,
      lessThan(tester.getTopLeft(input).dy),
    );
    await tester.enterText(input, 'squeue');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pumpAndSettle();
    final wideOutput = find.text(_wideSqueueOutput);
    expect(tester.widget<Text>(wideOutput).softWrap, isFalse);
    expect(
      find.ancestor(of: wideOutput, matching: find.byType(SelectionArea)),
      findsOneWidget,
    );
    final horizontalOutput = find.byWidgetPredicate(
      (widget) =>
          widget is SingleChildScrollView &&
          widget.scrollDirection == Axis.horizontal,
    );
    final scroll = tester
        .widget<SingleChildScrollView>(horizontalOutput)
        .controller!;
    expect(scroll.position.maxScrollExtent, greaterThan(0));
    await tester.drag(horizontalOutput, const Offset(-180, 0));
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(0));
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(NavigationDestination, '首页'));
    await tester.pumpAndSettle();
    expect(find.text('50%'), findsOneWidget);
    expect(find.text('在线'), findsOneWidget);
    expect(find.text('Ubuntu 24.04 LTS'), findsOneWidget);
    expect(find.text('主机名 compute-01 · x86_64'), findsOneWidget);
    expect(find.text('2 天 1 小时'), findsOneWidget);
    final overview = find.byKey(const ValueKey('server-overview-card'));
    for (final label in [
      '在线',
      'Ubuntu 24.04 LTS',
      '6.8.0-49-generic',
      '2 天 1 小时',
      '30%',
      '50%',
      '40%',
    ]) {
      expect(
        find.descendant(of: overview, matching: find.text(label)),
        findsOneWidget,
      );
    }
    expect(find.text('平均负载'), findsNothing);
    expect(find.text('未连接服务器'), findsNothing);
    expect(picker, findsNothing);
    await tester.tap(find.widgetWithText(NavigationDestination, '服务器'));
    await tester.pumpAndSettle();
    await tester.tap(picker);
    await tester.pumpAndSettle();
    await tester.tap(find.text('断开'));
    await tester.pumpAndSettle();
    expect(find.text('未连接服务器'), findsOneWidget);

    Future<void> selectServer() async {
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(find.text('测试服务器'));
      await tester.pumpAndSettle();
    }

    await selectServer();
    expect(find.byType(TextFormField), findsNothing);
    expect(connection.snapshot, isNotNull);
    connection.clear();

    reader.expectedPassword = 'updated-password';
    await selectServer();
    expect(find.text('已保存的密码未通过验证，请重新输入。'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), 'updated-password');
    await tester.tap(find.widgetWithText(FilledButton, '连接'));
    await tester.pumpAndSettle();
    expect(connection.snapshot, isNotNull);
    expect(await passwords.read(profile), 'updated-password');

    await tester.tap(find.widgetWithText(NavigationDestination, '设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('管理 测试服务器'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清除已保存的密码'));
    await tester.pumpAndSettle();
    expect(await passwords.read(profile), isNull);
    connection.clear();
    await tester.tap(find.widgetWithText(NavigationDestination, '服务器'));
    await tester.pumpAndSettle();
    await selectServer();
    expect(find.byType(TextFormField), findsOneWidget);
  });

  testWidgets('home and bottom menu orders are independent after upgrading', (
    tester,
  ) async {
    final store = _MemoryStore();
    await store.put('menu_preferences', 'main', {
      'order': ['beta', 'alpha', 'gamma'],
      'hidden': <String>[],
    });
    final menu = AppMenuController(store);
    await menu.load();
    final modules = [
      for (final (id, label) in [
        ('alpha', '甲'),
        ('beta', '乙'),
        ('gamma', '丙'),
        ('delta', '丁'),
      ])
        AppModule(
          id: id,
          label: label,
          icon: Icons.science_outlined,
          page: (_) => Text('$label 页面'),
          homeCard: (_, _) => Text('$label 卡片'),
        ),
    ];
    await tester.pumpWidget(
      ConsoleApp(
        modules: modules,
        menu: menu,
        connections: const SizedBox.shrink(),
      ),
    );
    await tester.pumpAndSettle();
    List<String> navigationLabels() => tester
        .widgetList<NavigationDestination>(find.byType(NavigationDestination))
        .map((item) => item.label)
        .toList();
    expect(navigationLabels(), ['首页', '乙', '甲', '更多', '设置']);
    await tester.tap(find.widgetWithText(NavigationDestination, '设置'));
    await tester.pumpAndSettle();
    final moveHome = find.byTooltip('上移首页丙');
    await tester.ensureVisible(moveHome);
    await tester.tap(moveHome);
    await tester.pumpAndSettle();
    expect(navigationLabels(), ['首页', '乙', '甲', '更多', '设置']);
    final moveNavigation = find.byTooltip('上移底部菜单甲');
    await tester.ensureVisible(moveNavigation);
    await tester.tap(moveNavigation);
    await tester.pumpAndSettle();
    expect(navigationLabels(), ['首页', '甲', '乙', '更多', '设置']);
    await tester.tap(find.widgetWithText(NavigationDestination, '首页'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('乙 卡片')).dy,
      lessThan(tester.getTopLeft(find.text('丙 卡片')).dy),
    );
    expect(
      tester.getTopLeft(find.text('丙 卡片')).dy,
      lessThan(tester.getTopLeft(find.text('甲 卡片')).dy),
    );
    final reloaded = AppMenuController(store);
    await reloaded.load();
    expect(reloaded.value.order, ['beta', 'gamma', 'alpha', 'delta']);
    expect(reloaded.value.navigationOrder, ['alpha', 'beta', 'gamma', 'delta']);
  });

  testWidgets('blog opens from the bottom bar and stores its address', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    final store = _MemoryStore();
    final menu = AppMenuController(store);
    final blog = BlogSettingsController(store);
    final publisher = _TestBlogAdmin();
    final readingCache = BlogReadingCache(store);
    await menu.load();
    await blog.load();
    await tester.pumpWidget(
      ConsoleApp(
        modules: [
          for (final label in ['服务器', '计划'])
            AppModule(
              id: label,
              label: label,
              icon: Icons.notes,
              page: (_) => Text(label),
            ),
          blogModule(
            blog,
            menu,
            api: _TestBlogApi.new,
            adminApi: (_, _) => publisher,
            readingCache: readingCache,
          ),
        ],
        menu: menu,
        connections: const SizedBox.shrink(),
      ),
    );
    await tester.tap(find.widgetWithText(NavigationDestination, '博客'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('配置博客'));
    await tester.pumpAndSettle();
    final title = find.widgetWithText(TextFormField, '博客名称');
    final address = find.widgetWithText(TextFormField, '博客网址');
    await tester.enterText(title, '读书笔记');
    await tester.enterText(address, 'file:///local');
    await tester.tap(find.text('保存设置'));
    await tester.pumpAndSettle();
    expect(find.text('请输入完整的 HTTP 或 HTTPS 网址'), findsOneWidget);

    await tester.enterText(address, 'http://192.0.2.10:8080/blog/');
    await tester.tap(find.text('保存设置'));
    await tester.pumpAndSettle();
    final reloaded = BlogSettingsController(store);
    await reloaded.load();
    expect(reloaded.value.name, '读书笔记');
    expect(reloaded.value.address, Uri.parse('http://192.0.2.10:8080/blog/'));
    await tester.tap(find.text('一篇测试文章'));
    await tester.pumpAndSettle();
    expect(find.text('原生正文'), findsOneWidget);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(390, 844));
    await tester.pumpAndSettle();
    publisher.saved = const AdminBlogPost(
      id: 1,
      title: '一篇测试文章',
      body: '原生正文',
      published: true,
      markdownTheme: BlogMarkdownTheme.pixyll,
    );
    await tester.tap(find.byTooltip('展开快捷菜单'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('编辑文章'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, '管理员账号'),
      'editor',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, '管理员密码'),
      'test-password',
    );
    await tester.tap(find.text('登录'));
    await tester.pumpAndSettle();
    expect(find.text('文章管理'), findsNothing);
    final articleTitle = find.widgetWithText(TextFormField, '标题');
    expect(
      tester.widget<TextFormField>(articleTitle).controller?.text,
      '一篇测试文章',
    );
    await tester.enterText(articleTitle, '从详情更新的文章');
    await tester.tap(find.text('更新文章'));
    await tester.pumpAndSettle();
    expect(publisher.saved?.id, 1);
    expect(publisher.saved?.title, '从详情更新的文章');
    expect(publisher.saved?.markdownTheme, BlogMarkdownTheme.pixyll);
    expect(find.text('原生正文'), findsOneWidget);
    await tester.binding.setSurfaceSize(null);
    await tester.pumpAndSettle();
    publisher.saved = null;
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('博客菜单'));
    await tester.pumpAndSettle();
    expect(find.text('复制博客地址'), findsOneWidget);
    expect(find.byIcon(Icons.open_in_new_rounded), findsOneWidget);
    await tester.tap(find.text('管理后台'));
    await tester.pumpAndSettle();
    expect(find.text('管理员登录'), findsNothing);
    expect(find.text('博客网址'), findsNothing);
    expect(publisher.loginCount, 1);
    expect(find.text('文章管理'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, '草稿 0'));
    await tester.pumpAndSettle();
    expect(find.text('还没有草稿。'), findsOneWidget);
    await tester.tap(find.text('写文章'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, '标题'), '新的博客文章');
    final themePicker = find.byType(DropdownButton<BlogMarkdownTheme>);
    await tester.ensureVisible(themePicker);
    await tester.tap(themePicker);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Blue Ice').last);
    await tester.pumpAndSettle();
    final body = find.widgetWithText(TextFormField, '正文');
    await tester.ensureVisible(body);
    await tester.enterText(body, '# 新的正文');
    await tester.tap(find.text('保存草稿'));
    await tester.pumpAndSettle();
    expect(publisher.saved?.published, isFalse);
    expect(publisher.saved?.markdownTheme, BlogMarkdownTheme.vue);
    expect(find.widgetWithText(ChoiceChip, '草稿 1'), findsOneWidget);
    await tester.tap(find.byTooltip('编辑 新的博客文章'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextFormField>(body).controller?.text, '# 新的正文');
    await tester.ensureVisible(body);
    await tester.enterText(body, '# 发布前编辑过的正文');
    final publish = find.text('发布文章');
    await tester.ensureVisible(publish);
    publisher.active = false;
    await tester.tap(publish);
    await tester.pumpAndSettle();
    await tester.tap(find.text('重新登录'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, '管理员账号'),
      'editor',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, '管理员密码'),
      'test-password',
    );
    await tester.tap(find.text('登录'));
    await tester.pumpAndSettle();
    expect(publisher.loginCount, 2);
    expect(tester.widget<TextFormField>(body).controller?.text, '# 发布前编辑过的正文');
    await tester.tap(publish);
    await tester.pumpAndSettle();
    expect(publisher.saved?.body, '# 发布前编辑过的正文');
    expect(publisher.saved?.markdownTheme, BlogMarkdownTheme.vue);
    expect(publisher.saved?.published, isTrue);
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '已发布 1'))
          .selected,
      isTrue,
    );
    expect(find.text('新的博客文章'), findsOneWidget);
    await tester.tap(find.byTooltip('编辑 新的博客文章'));
    await tester.pumpAndSettle();
    final privateOption = find.widgetWithText(ChoiceChip, '私密');
    await tester.ensureVisible(privateOption);
    await tester.tap(privateOption);
    await tester.pumpAndSettle();
    await tester.tap(find.text('更新文章'));
    await tester.pumpAndSettle();
    expect(publisher.saved?.isPrivate, isTrue);
    expect(publisher.saved?.published, isTrue);
    await tester.tap(find.byTooltip('阅读 新的博客文章'));
    await tester.pumpAndSettle();
    expect(find.text('管理员可见正文'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('编辑 新的博客文章'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '私密')).selected,
      isTrue,
    );
    expect(
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '公开')).selected,
      isFalse,
    );
    await tester.tap(find.text('转为草稿'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '撤回'));
    await tester.pumpAndSettle();
    expect(publisher.saved?.published, isFalse);
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '草稿 1'))
          .selected,
      isTrue,
    );
    final home = BlogApi(blog.value.address!).home;
    final id = publisher.saved!.id!;
    await readingCache.remember(
      home,
      BlogPost({'id': id, 'title': '新的博客文章', 'html': '<p>已缓存的正文</p>'}),
    );
    expect(await readingCache.find(home, id), isNotNull);
    await tester.tap(find.byTooltip('删除 新的博客文章'));
    await tester.pumpAndSettle();
    expect(find.text('删除文章？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(publisher.saved, isNotNull);
    await tester.tap(find.byTooltip('编辑 新的博客文章'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('删除文章'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '确认删除'));
    await tester.pumpAndSettle();
    expect(publisher.saved, isNull);
    expect(await readingCache.find(home, id), isNull);
    expect(find.widgetWithText(ChoiceChip, '草稿 0'), findsOneWidget);
    expect(find.text('新的博客文章'), findsNothing);
    await tester.tap(find.text('写文章'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, '标题'), '列表删除测试');
    await tester.tap(find.text('保存草稿'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('删除 列表删除测试'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '确认删除'));
    await tester.pumpAndSettle();
    expect(publisher.saved, isNull);
    expect(find.text('列表删除测试'), findsNothing);
    await tester.tap(find.byTooltip('退出登录'));
    await tester.pumpAndSettle();
    expect(find.text('管理员登录'), findsOneWidget);
    expect(publisher.active, isFalse);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('博客菜单'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('博客设置'));
    await tester.pumpAndSettle();
    final toggle = find.widgetWithText(SwitchListTile, '显示博客菜单');
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(menu.value.hidden, contains(blogModuleId));
    final vue = find.text('Blue Ice');
    await tester.ensureVisible(vue);
    await tester.pumpAndSettle();
    await tester.tap(vue);
    await tester.pumpAndSettle();
    expect(blog.value.markdownTheme, BlogMarkdownTheme.vue);
    for (final (label, value) in [
      ('管理后台网址', 'https://blog.example.test/admin'),
      ('管理员账号', 'editor'),
      ('管理员密码', 'test-password'),
    ]) {
      final field = find.widgetWithText(TextFormField, label);
      await tester.ensureVisible(field);
      await tester.enterText(field, value);
    }
    final saveAdmin = find.text('保存后台设置');
    await tester.ensureVisible(saveAdmin);
    await tester.tap(saveAdmin);
    await tester.pumpAndSettle();
    final admin = await const BlogAdminStore().read();
    expect(admin.address, Uri.parse('https://blog.example.test/admin'));
    expect(admin.username, 'editor');
    expect(admin.password, 'test-password');
    expect(await store.readAll('blog_settings'), [
      {
        'name': '读书笔记',
        'address': 'http://192.0.2.10:8080/blog/',
        'markdownTheme': 'vue',
      },
    ]);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(NavigationDestination, '博客'), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.windows}));

  test('blog admin uses the configured protocol and password reset uses its bound server', () async {
    final store = _MemoryStore();
    final profiles = createProfiles(store);
    final access = BlogSshAccess(
      profiles,
      SshClientService(store),
      const SecureRememberedPasswords(),
    );
    const target = ServerProfile(
      id: 'own',
      name: '博客服务器',
      host: '192.0.2.10',
      port: 22,
      username: 'owner',
    );
    final api = BlogAdminApi(
      settings: BlogSettings(
        name: '博客',
        address: Uri.parse('http://192.0.2.10:8080'),
        sshServerId: target.id,
        sshServerAddress: target.address,
        sshUsername: target.username,
      ),
      access: access,
    );
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    await expectLater(
      api.login('admin', 'password'),
      throwsA(isA<BlogAdminError>()),
    );
    await const BlogAdminStore().save(
      BlogAdminSettings(
        address: Uri.parse('https://192.0.2.10/blog/admin/login'),
      ),
    );
    expect(
      await api.browserEditor(),
      Uri.parse('https://192.0.2.10/blog/admin'),
    );
    await const BlogAdminStore().save(
      BlogAdminSettings(
        address: Uri.parse('http://192.0.2.10:8080/admin/login'),
      ),
    );
    expect(
      await api.browserEditor(),
      Uri.parse('http://192.0.2.10:8080/admin'),
    );
    const adminStore = BlogAdminStore();
    final root = Uri.parse('http://192.0.2.10:8080/');
    Future<void> cacheSession(DateTime expiresAt) => adminStore.saveSession(
      SavedBlogAdminSession(
        root: root,
        blog: root,
        configuredUsername: '',
        token: List.filled(43, 'A').join(),
        expiresAt: expiresAt,
      ),
    );
    await cacheSession(DateTime.now().add(const Duration(hours: 1)));
    final reopened = BlogAdminApi(settings: api.settings, access: access);
    expect(await reopened.restoreSession(), isTrue);
    await adminStore.save(
      BlogAdminSettings(address: root.resolve('another-blog/admin')),
    );
    expect(await reopened.restoreSession(), isFalse);
    expect(await adminStore.readSession(), isNull);
    await adminStore.save(BlogAdminSettings(address: root.resolve('admin')));
    await cacheSession(DateTime.now().subtract(const Duration(minutes: 1)));
    expect(await reopened.restoreSession(), isFalse);
    expect(await adminStore.readSession(), isNull);
    expect(api.resetTarget, isNull);
    await profiles.save(target);
    expect(api.resetTarget, same(target));
    await profiles.save(
      const ServerProfile(
        id: 'own',
        name: '另一台服务器',
        host: '192.0.2.23',
        port: 22,
        username: 'owner',
      ),
    );
    expect(api.resetTarget, isNull);
  });

  testWidgets('blog deployment uses its own chosen server', (tester) async {
    final store = _MemoryStore();
    final menu = AppMenuController(store);
    final blog = BlogSettingsController(store);
    final connection = ServerConnectionController(_TestStatusReader());
    final profiles = createProfiles(store);
    final access = BlogSshAccess(
      profiles,
      SshClientService(store),
      const SecureRememberedPasswords(),
    );
    final deployment = BlogDeployment(access, blog);
    await menu.load();
    await blog.load();
    await tester.pumpWidget(
      ConsoleApp(
        modules: [blogModule(blog, menu, deployment: deployment)],
        menu: menu,
        connections: const SizedBox.shrink(),
      ),
    );
    await tester.tap(find.widgetWithText(NavigationDestination, '博客'));
    await tester.pumpAndSettle();

    Future<void> openDeploy() async {
      await tester.tap(find.byTooltip('博客菜单'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('部署博客'));
      await tester.pumpAndSettle();
    }

    await openDeploy();
    expect(find.text('请先在设置中添加博客服务器。'), findsOneWidget);
    expect(find.byType(BlogDeploymentPage), findsNothing);
    const target = ServerProfile(
      id: 'target',
      name: '博客服务器',
      host: '192.0.2.15',
      port: 22,
      username: 'owner',
    );
    const other = ServerProfile(
      id: 'other',
      name: '其他服务器',
      host: '192.0.2.22',
      port: 22,
      username: 'guest',
    );
    await profiles.save(target);
    await profiles.save(other);
    await connection.connect(
      other,
      const SshCredentials.password('test-password'),
      (_, _) async => true,
    );
    await openDeploy();
    await tester.tap(find.text('选择博客服务器'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('博客服务器 ·'));
    await tester.pumpAndSettle();
    expect(find.text('博客服务器'), findsOneWidget);
    expect(find.textContaining('192.0.2.15'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(find.byType(BlogDeploymentPage), findsNothing);

    await blog.save(
      BlogSettings(
        name: '',
        address: Uri.parse('http://192.0.2.15:8080'),
        sshServerId: target.id,
        sshServerAddress: target.address,
        sshUsername: target.username,
      ),
    );
    await tester.pumpAndSettle();
    await openDeploy();
    await tester.tap(find.widgetWithText(FilledButton, '确认'));
    await tester.pumpAndSettle();
    final page = tester.widget<BlogDeploymentPage>(
      find.byType(BlogDeploymentPage),
    );
    expect(page.target, same(target));
    expect(connection.connectedTarget, same(other));
  });

  testWidgets('hidden module leaves navigation and home together', (
    tester,
  ) async {
    final store = _MemoryStore();
    final menu = AppMenuController(store);
    await menu.load();

    final module = AppModule(
      id: 'example',
      label: '示例模块',
      icon: Icons.science_outlined,
      page: (_) => const Text('模块正文'),
      homeCard: (_, _) => const Text('模块卡片'),
    );
    await tester.pumpWidget(
      ConsoleApp(
        modules: [module],
        menu: menu,
        connections: const SizedBox.shrink(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('模块卡片'), findsOneWidget);

    await tester.tap(find.text('示例模块'));
    await tester.pumpAndSettle();
    expect(find.text('模块正文'), findsOneWidget);

    await menu.setVisible(module.id, false);
    await tester.pumpAndSettle();
    expect(find.text('运维总览'), findsOneWidget);
    expect(find.text('模块卡片'), findsNothing);
    expect(find.text('示例模块'), findsNothing);
    expect(find.byType(NavigationDestination), findsNWidgets(2));

    final restored = AppMenuController(store);
    await restored.load();
    expect(restored.value.hidden, contains(module.id));
    await tester.pumpWidget(const SizedBox.shrink());
    menu.dispose();
    restored.dispose();
  });
}

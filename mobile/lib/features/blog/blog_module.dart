import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/app_module.dart';
import '../../app/menu_controller.dart';
import '../../core/ui/console_ui.dart';
import 'blog_admin_api.dart';
import 'blog_admin_page.dart';
import 'blog_admin_settings.dart';
import 'blog_api.dart';
import 'blog_deployment.dart';
import 'blog_deployment_page.dart';
import 'blog_posts_page.dart';
import 'blog_reading_cache.dart';
import 'blog_settings.dart';
import 'blog_settings_page.dart';

AppModule blogModule(
  BlogSettingsController settings,
  AppMenuController menu, {
  BlogApi Function(Uri address) api = BlogApi.new,
  BlogAdminClient Function(BuildContext context, BlogSettings settings)?
  adminApi,
  BlogDeployment? deployment,
  BlogReadingCache? readingCache,
}) {
  final refresh = ValueNotifier(0);
  const admin = BlogAdminStore();
  Widget settingsPage(BuildContext context) =>
      BlogSettingsPage(settings: settings, menu: menu, admin: admin);
  Future<void> configure(BuildContext context) =>
      Navigator.of(context)
          .push<void>(MaterialPageRoute(builder: settingsPage));
  Future<bool?> openAdmin(
    BuildContext context, {
    bool write = false,
    int? postId,
    BlogSettings? site,
  }) {
    final selected = site ?? settings.value;
    BlogAdminClient? client;
    return Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (pageContext) => BlogAdminPage(
          api: selected.address == null
              ? null
              : client ??= adminApi?.call(pageContext, selected),
          address: selected.address,
          markdownTheme: () => settings.value.markdownTheme,
          credentials: admin,
          openSettings: () => configure(context),
          onPublishedChange: (id, published) async {
            final address = selected.address;
            if (!published && id != null && address != null) {
              await readingCache?.forget(BlogApi(address).home, id);
            }
            refresh.value++;
          },
          writeOnLogin: write,
          initialPostId: postId,
        ),
      ),
    );
  }

  return AppModule(
    id: blogModuleId,
    label: '博客',
    icon: Icons.article_outlined,
    selectedIcon: Icons.article_rounded,
    settingsPage: settingsPage,
    headerTitle: (_) => ListenableBuilder(
      listenable: settings,
      builder: (context, _) => Text(
        settings.value.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    headerAction: (_) => ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final address = settings.value.address;
        return Padding(
          padding: const EdgeInsets.only(right: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (address != null)
                IconButton(
                  tooltip: '刷新博客',
                  icon: const Icon(Icons.refresh_rounded, size: 20),
                  color: context.muted,
                  onPressed: () => refresh.value++,
                ),
              PopupMenuButton<_BlogAction>(
                tooltip: '博客菜单',
                icon: const Icon(Icons.more_horiz_rounded, size: 22),
                style: IconButton.styleFrom(
                  backgroundColor: context.accent.withValues(alpha: .08),
                  foregroundColor: context.accent,
                ),
                position: PopupMenuPosition.under,
                offset: const Offset(-2, 4),
                constraints: const BoxConstraints(minWidth: 178, maxWidth: 240),
                menuPadding: const EdgeInsets.symmetric(vertical: 6),
                color: context.paper,
                surfaceTintColor: Colors.transparent,
                elevation: 4,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(color: context.rule),
                ),
                onSelected: (action) async {
                  switch (action) {
                    case _BlogAction.copy:
                      if (address == null) return;
                      await Clipboard.setData(
                        ClipboardData(text: address.toString()),
                      );
                      if (context.mounted) _message(context, '已复制博客地址');
                    case _BlogAction.browser:
                      if (address != null) await _openBrowser(context, address);
                    case _BlogAction.admin:
                      await openAdmin(context);
                      refresh.value++;
                    case _BlogAction.write:
                      await openAdmin(context, write: true);
                      refresh.value++;
                    case _BlogAction.deploy:
                      if (deployment != null) {
                        await showBlogDeployment(
                          context,
                          deployment,
                          readingCache: readingCache,
                        );
                      }
                    case _BlogAction.settings:
                      await configure(context);
                  }
                },
                itemBuilder: (_) => [
                  if (address != null) ...[
                    _BlogAction.write.menuItem(context),
                    const PopupMenuDivider(height: 8),
                  ],
                  if (address != null) ...[
                    _BlogAction.copy.menuItem(context),
                    _BlogAction.browser.menuItem(context),
                    const PopupMenuDivider(height: 8),
                  ],
                  _BlogAction.admin.menuItem(context),
                  if (deployment != null) _BlogAction.deploy.menuItem(context),
                  _BlogAction.settings.menuItem(context),
                ],
              ),
            ],
          ),
        );
      },
    ),
    page: (_) => ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final selected = settings.value;
        if (selected.address case final address?) {
          return BlogPostsPage(
            key: ValueKey(address),
            api: api(address),
            adminClient: () => adminApi?.call(context, selected),
            onWrite: adminApi == null
                ? null
                : () async {
                    await openAdmin(context, write: true, site: selected);
                    refresh.value++;
                  },
            refresh: refresh,
            readingCache: readingCache,
            markdownTheme: selected.markdownTheme,
            onEdit: adminApi == null
                ? null
                : (context, id) =>
                      openAdmin(context, postId: id, site: selected),
          );
        }
        return Center(
          child: settings.loaded && !settings.failed
              ? FilledButton.tonalIcon(
                  onPressed: () => configure(context),
                  icon: const Icon(Icons.link_rounded),
                  label: const Text('配置博客'),
                )
              : StorageStatus(
                  busy: settings.busy,
                  failed: settings.failed,
                  retry: settings.load,
                ),
        );
      },
    ),
  );
}

enum _BlogAction {
  write('写文章', Icons.edit_outlined),
  copy('复制博客地址', Icons.link_rounded),
  browser('在浏览器打开', Icons.open_in_new_rounded),
  admin('管理后台', Icons.admin_panel_settings_outlined),
  deploy('部署博客', Icons.cloud_upload_outlined),
  settings('博客设置', Icons.settings_outlined);

  const _BlogAction(this.label, this.icon);

  final String label;
  final IconData icon;

  PopupMenuItem<_BlogAction> menuItem(BuildContext context) => PopupMenuItem(
    value: this,
    padding: const EdgeInsets.symmetric(horizontal: 14),
    child: Row(
      children: [
        Icon(icon, size: 19, color: context.accent),
        const SizedBox(width: 11),
        Expanded(child: Text(label)),
      ],
    ),
  );
}

void _message(BuildContext context, String text) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
}

Future<void> _openBrowser(BuildContext context, Uri uri) async {
  try {
    if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
  } on PlatformException {
    // The device could not hand the URL to a browser.
  }
  if (context.mounted) _message(context, '无法打开浏览器');
}

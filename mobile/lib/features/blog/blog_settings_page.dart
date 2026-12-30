import 'package:material_ui/material_ui.dart';

import '../../app/menu_controller.dart';
import '../../core/ui/console_ui.dart';
import 'blog_admin_settings.dart';
import 'blog_admin_settings_card.dart';
import 'blog_settings.dart';
import 'blog_markdown_theme.dart';

class BlogSettingsPage extends StatefulWidget {
  const BlogSettingsPage({
    super.key,
    required this.settings,
    required this.menu,
    required this.admin,
  });

  final BlogSettingsController settings;
  final AppMenuController menu;
  final BlogAdminStore admin;

  @override
  State<BlogSettingsPage> createState() => _BlogSettingsPageState();
}

class _BlogSettingsPageState extends State<BlogSettingsPage> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.settings.value.name);
  late final _address = TextEditingController(
    text: widget.settings.value.address?.toString() ?? '',
  );
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _address.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || widget.settings.busy || !_form.currentState!.validate()) {
      return;
    }
    setState(() => _saving = true);
    final address = parseBlogAddress(_address.text);
    final previous = widget.settings.value;
    final keepServer =
        address != null && address.host == previous.address?.host;
    final settings = BlogSettings(
      name: _name.text.trim(),
      address: address,
      sshServerId: keepServer ? previous.sshServerId : null,
      sshServerAddress: keepServer ? previous.sshServerAddress : null,
      sshUsername: keepServer ? previous.sshUsername : null,
      allowHttpAdmin: address == previous.address && previous.allowHttpAdmin,
      markdownTheme: previous.markdownTheme,
    );
    await widget.settings.save(settings);
    if (!mounted) return;
    if (identical(widget.settings.value, settings)) {
      Navigator.pop(context);
    } else {
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('保存失败，请重试')));
    }
  }

  Future<void> _selectMarkdownTheme(BlogMarkdownTheme theme) async {
    if (_saving ||
        widget.settings.busy ||
        theme == widget.settings.value.markdownTheme) {
      return;
    }
    await widget.settings.setMarkdownTheme(theme);
    if (mounted && widget.settings.failed) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('主题保存失败，请重试')));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('博客设置')),
    body: SafeArea(
      child: ListenableBuilder(
        listenable: widget.settings,
        builder: (context, _) {
          if (!widget.settings.loaded) {
            return Center(
              child: StorageStatus(
                busy: widget.settings.busy,
                failed: widget.settings.failed,
                retry: widget.settings.load,
              ),
            );
          }
          return ConsolePage(
            children: [
              Panel(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: ListenableBuilder(
                  listenable: widget.menu,
                  builder: (context, _) => SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('显示博客菜单'),
                    value: !widget.menu.value.hidden.contains(blogModuleId),
                    onChanged: widget.menu.loaded && !widget.menu.busy
                        ? (visible) async {
                            await widget.menu.setVisible(blogModuleId, visible);
                            if (widget.menu.failed && context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('菜单设置保存失败')),
                              );
                            }
                          }
                        : null,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Panel(
                child: Form(
                  key: _form,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SectionTitle('博客访问'),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _name,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(
                          labelText: '博客名称',
                          hintText: '博客',
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _address,
                        keyboardType: TextInputType.url,
                        autocorrect: false,
                        decoration: const InputDecoration(
                          labelText: '博客网址',
                          hintText: 'http://公网 IP:端口/路径',
                        ),
                        validator: (value) =>
                            parseBlogAddress(value ?? '') == null
                            ? '请输入完整的 HTTP 或 HTTPS 网址'
                            : null,
                        onFieldSubmitted: (_) => _save(),
                      ),
                      const SizedBox(height: 16),
                      Align(
                        alignment: Alignment.centerRight,
                        child: FilledButton(
                          onPressed: _saving || widget.settings.busy
                              ? null
                              : _save,
                          child: Text(_saving ? '保存中…' : '保存设置'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Panel(
                padding: const EdgeInsets.all(14),
                child: _ReadingThemeCard(
                  selected: widget.settings.value.markdownTheme,
                  onSelected: _saving || widget.settings.busy
                      ? null
                      : _selectMarkdownTheme,
                ),
              ),
              const SizedBox(height: 12),
              BlogAdminSettingsCard(store: widget.admin),
            ],
          );
        },
      ),
    ),
  );
}

class _ReadingThemeCard extends StatelessWidget {
  const _ReadingThemeCard({required this.selected, required this.onSelected});

  final BlogMarkdownTheme selected;
  final ValueChanged<BlogMarkdownTheme>? onSelected;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SectionTitle('Markdown 阅读主题', icon: Icons.palette_outlined),
      const SizedBox(height: 12),
      Row(
        children: [
          for (final (index, theme) in BlogMarkdownTheme.values.indexed) ...[
            if (index > 0) const SizedBox(width: 8),
            Expanded(
              child: _ReadingThemeOption(
                theme: theme,
                selected: theme == selected,
                onTap: onSelected == null ? null : () => onSelected!(theme),
              ),
            ),
          ],
        ],
      ),
      const SizedBox(height: 9),
      Text(
        '统一应用于手机端文章阅读',
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: context.muted),
      ),
    ],
  );
}

class _ReadingThemeOption extends StatelessWidget {
  const _ReadingThemeOption({
    required this.theme,
    required this.selected,
    required this.onTap,
  });

  final BlogMarkdownTheme theme;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    button: true,
    child: Material(
      color: selected ? context.tint(context.accent) : Colors.transparent,
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: onTap,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: selected ? context.accent : context.rule),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Padding(
            padding: const EdgeInsets.all(7),
            child: Column(
              children: [
                Container(
                  height: 57,
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: theme.background(context),
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(color: theme.rule(context)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Aa',
                        style: theme
                            .heading(context, 4)
                            .copyWith(fontSize: 17, height: 1.05),
                      ),
                      const SizedBox(height: 4),
                      Container(
                        width: 30,
                        height: 2,
                        color: theme.rule(context),
                      ),
                      const SizedBox(height: 4),
                      Container(
                        height: 7,
                        decoration: BoxDecoration(
                          color: theme.codeBackground(context),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  theme.label,
                  maxLines: 1,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: selected ? context.accent : context.muted,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

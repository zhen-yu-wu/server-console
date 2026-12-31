import 'package:material_ui/material_ui.dart';

import '../../app/app_shell.dart';
import '../../core/ui/console_ui.dart';

class BlogShortcut {
  const BlogShortcut(this.label, this.icon, this.run);
  final String label;
  final IconData icon;
  final VoidCallback run;
}

/// Keep shortcuts inside the blog viewport, above the app's bottom navigation.
class BlogQuickMenu extends StatefulWidget {
  const BlogQuickMenu({
    super.key,
    required this.child,
    required this.actions,
    this.enabled = true,
    this.resetAnchor,
    this.allowTheme = true,
  });
  final Widget child;
  final List<BlogShortcut> actions;
  final bool enabled, allowTheme;
  final VoidCallback? resetAnchor;
  @override
  State<BlogQuickMenu> createState() => _BlogQuickMenuState();
}

class _BlogQuickMenuState extends State<BlogQuickMenu> {
  final scroll = ScrollController();
  bool expanded = false;

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  void toTop() {
    if (widget.resetAnchor case final reset?) {
      reset();
      return;
    }
    if (scroll.positions.length != 1) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      scroll.jumpTo(0);
    } else {
      scroll.animateTo(
        0,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Widget toggle(BuildContext context, VoidCallback tap, bool open) {
    return Material(
      elevation: 4,
      shadowColor: Colors.black38,
      color: context.ink,
      shape: const CircleBorder(),
      child: IconButton(
        tooltip: open ? '收起快捷菜单' : '展开快捷菜单',
        onPressed: tap,
        icon: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: open ? 3.14159265 : 0),
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 220),
          builder: (_, angle, child) =>
              Transform.rotate(angle: angle, child: child),
          child: Icon(
            Icons.keyboard_arrow_up_rounded,
            color: context.paper,
            size: 27,
          ),
        ),
      ),
    );
  }

  Future<void> showActions(BuildContext anchor) async {
    final box = anchor.findRenderObject()! as RenderBox;
    final bottomRight = box.localToGlobal(box.size.bottomRight(Offset.zero));
    final appearance = context
        .findAncestorWidgetOfExactType<ConsoleApp>()
        ?.appearance;
    final items = [
      ...widget.actions,
      if (widget.allowTheme && appearance != null)
        BlogShortcut(
          context.isDark ? '切换浅色模式' : '切换深色模式',
          context.isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
          () => appearance.save(
            context.isDark ? ThemeMode.light : ThemeMode.dark,
          ),
        ),
      BlogShortcut('回到顶部', Icons.vertical_align_top_rounded, toTop),
    ];
    setState(() => expanded = true);
    final selected = await showGeneralDialog<BlogShortcut>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '收起快捷菜单',
      barrierColor: Colors.black.withValues(alpha: .16),
      transitionDuration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 220),
      pageBuilder: (ctx, _, _) {
        final size = MediaQuery.sizeOf(ctx);
        return Align(
          alignment: Alignment.bottomRight,
          child: Padding(
            padding: EdgeInsets.only(
              right: (size.width - bottomRight.dx).clamp(12.0, 36.0),
              bottom: (size.height - bottomRight.dy).clamp(
                12.0,
                size.height * .4,
              ),
              top: MediaQuery.paddingOf(ctx).top + 8,
            ),
            child: SingleChildScrollView(
              reverse: true,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final item in items.reversed)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Material(
                        elevation: 3,
                        shadowColor: Colors.black26,
                        color: ctx.paper,
                        borderRadius: BorderRadius.circular(26),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(26),
                          onTap: () => Navigator.pop(ctx, item),
                          child: Tooltip(
                            message: item.label,
                            child: Padding(
                              padding: const EdgeInsetsDirectional.fromSTEB(
                                18,
                                0,
                                0,
                                0,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    item.label,
                                    style: TextStyle(
                                      color: ctx.ink,
                                      fontSize: 14,
                                    ),
                                  ),
                                  SizedBox.square(
                                    dimension: 48,
                                    child: Icon(
                                      item.icon,
                                      size: 21,
                                      color: ctx.ink,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  toggle(ctx, () => Navigator.pop(ctx), true),
                ],
              ),
            ),
          ),
        );
      },
      transitionBuilder: (_, animation, _, child) {
        final curve = animation.drive(CurveTween(curve: Curves.easeOutCubic));
        return FadeTransition(
          opacity: curve,
          child: SlideTransition(
            position: curve.drive(
              Tween(begin: const Offset(0, .035), end: Offset.zero),
            ),
            child: child,
          ),
        );
      },
    );
    if (!mounted) return;
    setState(() => expanded = false);
    selected?.run();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      PrimaryScrollController(
        controller: scroll,
        automaticallyInheritForPlatforms: TargetPlatform.values.toSet(),
        child: widget.child,
      ),
      if (widget.enabled)
        Positioned(
          right: 16,
          bottom: 16,
          child: MediaQuery.fromView(
            view: View.of(context),
            child: Builder(
              builder: (anchor) => MediaQuery.viewInsetsOf(anchor).bottom > 0
                  ? const SizedBox.shrink()
                  : Opacity(
                      opacity: expanded ? 0 : 1,
                      child: toggle(context, () => showActions(anchor), false),
                    ),
            ),
          ),
        ),
    ],
  );
}

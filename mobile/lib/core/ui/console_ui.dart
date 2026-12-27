import 'package:material_ui/material_ui.dart';

const consoleSeed = Color(0xFF395475);

extension ConsoleThemeColors on BuildContext {
  ColorScheme get colors => Theme.of(this).colorScheme;
  bool get isDark => colors.brightness == Brightness.dark;
  Color get ink => colors.onSurface;
  Color get muted => colors.onSurfaceVariant;
  Color get accent => colors.primary;
  Color get paper => colors.surface;
  Color get rule => colors.outlineVariant;

  Color tone(Color color) => isDark && color.computeLuminance() < .32
      ? Color.lerp(color, const Color(0xFFFFFFFF), .58)!
      : color;

  Color tint(Color color) => Color.alphaBlend(
    tone(color).withValues(alpha: isDark ? .16 : .10),
    paper,
  );
}

class IconBadge extends StatelessWidget {
  const IconBadge(this.icon, {super.key, this.size = 36});

  final IconData icon;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      border: Border.all(color: context.rule),
      borderRadius: BorderRadius.circular(8),
    ),
    alignment: Alignment.center,
    child: Icon(icon, color: context.accent, size: size * 0.55),
  );
}

class ConsolePage extends StatelessWidget {
  const ConsolePage({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(20, 10, 20, 28),
    children: [
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ),
    ],
  );
}

class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Material(
    color: context.isDark ? context.colors.surfaceContainerLow : context.paper,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      side: BorderSide(color: context.rule),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Padding(padding: padding, child: child),
  );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.title, {super.key, this.icon, this.trailing});

  final String title;
  final IconData? icon;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      if (icon case final glyph?) ...[
        IconBadge(glyph, size: 32),
        const SizedBox(width: 10),
      ],
      Expanded(
        child: Text(title, style: Theme.of(context).textTheme.titleMedium),
      ),
      ?trailing,
    ],
  );
}

class StorageStatus extends StatelessWidget {
  const StorageStatus({
    super.key,
    required this.busy,
    required this.failed,
    required this.retry,
  });

  final bool busy;
  final bool failed;
  final VoidCallback retry;

  @override
  Widget build(BuildContext context) {
    if (busy) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 6),
        child: LinearProgressIndicator(),
      );
    }
    if (!failed) return const SizedBox.shrink();
    return ListTile(
      leading: const Icon(Icons.error_outline),
      title: const Text('本地数据操作失败'),
      trailing: TextButton(onPressed: retry, child: const Text('重新加载')),
    );
  }
}

String localDate(DateTime date) => '${date.month}月${date.day}日';

String localTime(DateTime date) {
  final hours = date.hour.toString().padLeft(2, '0');
  final minutes = date.minute.toString().padLeft(2, '0');
  return '$hours:$minutes';
}

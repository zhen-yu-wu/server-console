import 'package:material_ui/material_ui.dart';

import '../../core/ui/console_ui.dart';

// Original native adaptations of the GitHub Markdown, Blue Ice and Shittori
// open-source styles. The stable enum names are also used by the blog API.
enum BlogMarkdownTheme {
  github('GitHub', '清晰的标题分隔与中性代码块'),
  vue('Blue Ice', '冰蓝点缀、冷色底与清晰的层级'),
  pixyll('Shittori', '宋体正文、暖白纸色与深夜蓝调');

  const BlogMarkdownTheme(this.label, this.description);

  final String label;
  final String description;

  static BlogMarkdownTheme? tryParse(Object? name) => switch (name) {
    'github' || 'simple' => github,
    'vue' || 'document' => vue,
    'pixyll' || 'paper' => pixyll,
    _ => null,
  };

  static BlogMarkdownTheme fromName(Object? name) => tryParse(name) ?? github;

  Color accent(BuildContext context) => switch (this) {
    github =>
      context.isDark ? const Color(0xFFE6EDF3) : const Color(0xFF24292F),
    vue => context.isDark ? const Color(0xFF5BC4E8) : const Color(0xFF1E88B0),
    pixyll =>
      context.isDark ? const Color(0xFFE4E7EB) : const Color(0xFF1C1B19),
  };

  Color link(BuildContext context) => switch (this) {
    github =>
      context.isDark ? const Color(0xFF79B8FF) : const Color(0xFF0969DA),
    vue => context.isDark ? const Color(0xFF5BC4E8) : const Color(0xFF166D90),
    pixyll =>
      context.isDark ? const Color(0xFF8FB3DA) : const Color(0xFF42602D),
  };

  Color background(BuildContext context) => switch (this) {
    github => context.paper,
    vue => context.isDark ? const Color(0xFF16262F) : const Color(0xFFF4F9FC),
    pixyll => context.isDark ? const Color(0xFF1E2228) : const Color(0xFFF9F6EF),
  };

  Color codeBackground(BuildContext context) => switch (this) {
    github =>
      context.isDark
          ? context.colors.surfaceContainerHigh
          : const Color(0xFFF6F8FA),
    vue =>
      context.isDark
          ? context.tint(const Color(0xFF1E88B0))
          : const Color(0xFFE9F1F7),
    pixyll =>
      context.isDark
          ? const Color(0xFF252A32)
          : const Color(0xFFF2EEE4),
  };

  Color rule(BuildContext context) => switch (this) {
    github => context.isDark ? context.rule : const Color(0xFFD0D7DE),
    vue => context.isDark ? context.rule : const Color(0xFFC6DEE9),
    pixyll => context.isDark ? context.rule : const Color(0xFFDDD6C8),
  };

  Color quoteRule(BuildContext context) =>
      this == vue ? accent(context) : rule(context);

  double get blockSpacing => this == pixyll ? 18 : (this == vue ? 15 : 14);
  bool get ruledHeadings => true;

  TextStyle heading(BuildContext context, int level) {
    final baseline = Theme.of(context).textTheme.titleMedium!;
    final size = switch (level) {
      1 => 29.0,
      2 => 23.0,
      3 => 19.0,
      _ => 16.0,
    };
    return baseline.copyWith(
      color: accent(context),
      fontSize: size + (this == pixyll && level < 3 ? 2 : 0),
      fontWeight: this == github ? FontWeight.w700 : FontWeight.w600,
      height: 1.35,
    );
  }

  TextStyle body(BuildContext context) {
    final baseline = Theme.of(context).textTheme.bodyLarge!;
    return baseline.copyWith(
      color: context.isDark
          ? context.ink
          : switch (this) {
              github => const Color(0xFF24292F),
              vue => const Color(0xFF0C1C26),
              pixyll => const Color(0xFF2B2926),
            },
      fontSize: this == pixyll ? 18 : 16,
      height: switch (this) {
        github => 1.65,
        vue => 1.82,
        pixyll => 1.78,
      },
      fontFamily: this == pixyll ? 'serif' : baseline.fontFamily,
    );
  }

  TextStyle code(BuildContext context) =>
      body(context)
          .copyWith(fontFamily: 'monospace', fontSize: 13, height: 1.6);
}

import 'package:material_ui/material_ui.dart';

import '../../core/ui/console_ui.dart';

// Original native adaptations of the GitHub Markdown, Vue Typora and Pixyll
// open-source styles. The stable enum names are also used by the blog API.
enum BlogMarkdownTheme {
  github('GitHub', '清晰的标题分隔与中性代码块'),
  vue('Vue', '绿色标题、提示引用与技术文档排版'),
  pixyll('Pixyll', '衬线正文、暖色背景与舒展间距');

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
    vue => context.isDark ? const Color(0xFF7DD5A6) : const Color(0xFF185E45),
    pixyll =>
      context.isDark ? const Color(0xFFE8D9C6) : const Color(0xFF302A25),
  };

  Color link(BuildContext context) => switch (this) {
    github =>
      context.isDark ? const Color(0xFF79B8FF) : const Color(0xFF0969DA),
    vue => context.isDark ? const Color(0xFF7DD5A6) : const Color(0xFF16784F),
    pixyll =>
      context.isDark ? const Color(0xFFE3B786) : const Color(0xFF83562D),
  };

  Color background(BuildContext context) => switch (this) {
    github || vue => context.paper,
    pixyll =>
      context.isDark
          ? Color.alphaBlend(
              const Color(0xFFC9A66C).withValues(alpha: .065),
              context.paper,
            )
          : const Color(0xFFFCF9F2),
  };

  Color codeBackground(BuildContext context) => switch (this) {
    github =>
      context.isDark
          ? context.colors.surfaceContainerHigh
          : const Color(0xFFF6F8FA),
    vue =>
      context.isDark
          ? context.tint(const Color(0xFF42B983))
          : const Color(0xFFF1F6F3),
    pixyll =>
      context.isDark
          ? context.tint(const Color(0xFF83562D))
          : const Color(0xFFF3ECE0),
  };

  Color rule(BuildContext context) => switch (this) {
    github => context.isDark ? context.rule : const Color(0xFFD0D7DE),
    vue => context.isDark ? context.rule : const Color(0xFFCBDED3),
    pixyll => context.isDark ? context.rule : const Color(0xFFD9CBB9),
  };

  Color quoteRule(BuildContext context) =>
      this == vue ? const Color(0xFF42B983) : rule(context);

  double get blockSpacing => this == pixyll ? 18 : (this == vue ? 15 : 14);
  bool get ruledHeadings => this != pixyll;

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
      fontWeight: this == pixyll ? FontWeight.w800 : FontWeight.w700,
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
              vue => const Color(0xFF283B34),
              pixyll => const Color(0xFF352F29),
            },
      fontSize: this == pixyll ? 17 : 16,
      height: switch (this) {
        github => 1.65,
        vue => 1.78,
        pixyll => 1.95,
      },
      fontFamily: this == pixyll ? 'serif' : baseline.fontFamily,
    );
  }

  TextStyle code(BuildContext context) =>
      body(context)
          .copyWith(fontFamily: 'monospace', fontSize: 13, height: 1.6);
}

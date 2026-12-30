import 'package:material_ui/material_ui.dart';

import '../../core/ui/console_ui.dart';
import 'blog_markdown_theme.dart';

/// Styles Markdown outside the current line without changing the editable text.
class BlogMarkdownController extends TextEditingController {
  BlogMarkdownController({
    super.text,
    this._markdownTheme = BlogMarkdownTheme.github,
  });

  BlogMarkdownTheme _markdownTheme;

  set markdownTheme(BlogMarkdownTheme theme) {
    _markdownTheme = theme;
    notifyListeners();
  }

  static final _heading = RegExp(r'^ {0,3}(#{1,6})[ \t]+(?=\S)');
  static final _headingEnd = RegExp(r'[ \t]+#+[ \t]*$');
  static final _fence = RegExp(r'^ {0,3}(`{3,}|~{3,})(.*)$');
  static final _quote = RegExp(r'^ {0,3}>[ \t]?');
  static final _list = RegExp(r'^ {0,3}(?:[-+*]|\d{1,9}[.)])[ \t]+(?=\S)');
  static final _inline = RegExp(
    r'(?<![\\`])(`+)([^`]+)\1(?!`)'
    r'|(?<![\\*])(\*{1,3})(?!\*)([^*]+)\3(?!\*)'
    r'|(?<![\w\\_])(_{1,3})(?!_)([^_]+)\5(?![\w_])',
  );
  static const _marker = TextStyle(
    color: Colors.transparent,
    fontSize: 1,
    letterSpacing: 0,
  );
  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final codeStyle = _markdownTheme
        .code(context)
        .copyWith(backgroundColor: _markdownTheme.codeBackground(context));
    final mutedStyle = TextStyle(color: context.muted);
    final children = <TextSpan>[];
    final lines = text.split('\n');
    final composing =
        withComposing &&
            value.isComposingRangeValid &&
            !value.composing.isCollapsed
        ? value.composing
        : TextRange.empty;
    String? openFence;
    var offset = 0;
    for (final (index, line) in lines.indexed) {
      final end = offset + line.length;
      final editing =
          selection.isValid &&
          selection.start <= end &&
          selection.end >= offset;
      final composingHere = composing.start < end && composing.end > offset;
      final fence = _fence.firstMatch(line);
      final previousFence = openFence;
      if (fence != null) {
        final marker = fence[1]!;
        final remainder = fence[2]!;
        if (previousFence == null &&
            (marker.startsWith('~') || !remainder.contains('`'))) {
          openFence = marker;
        } else if (previousFence != null &&
            marker.startsWith(previousFence) &&
            remainder.trim().isEmpty) {
          openFence = null;
        }
      }

      if (composingHere) {
        final start = (composing.start - offset).clamp(0, line.length);
        final stop = (composing.end - offset).clamp(start, line.length);
        children.addAll([
          TextSpan(text: line.substring(0, start)),
          TextSpan(
            text: line.substring(start, stop),
            style: const TextStyle(decoration: TextDecoration.underline),
          ),
          TextSpan(text: line.substring(stop)),
        ]);
      } else if (editing) {
        children.add(TextSpan(text: line));
      } else if (previousFence != null || openFence != null) {
        children.add(TextSpan(text: line, style: codeStyle));
      } else {
        children.add(_formattedLine(context, line, codeStyle, mutedStyle));
      }

      if (index < lines.length - 1) children.add(const TextSpan(text: '\n'));
      offset = end + 1;
    }
    return TextSpan(style: style, children: children);
  }

  TextSpan _formattedLine(
    BuildContext context,
    String line,
    TextStyle codeStyle,
    TextStyle mutedStyle,
  ) {
    final heading = _heading.firstMatch(line);
    if (heading != null) {
      final content = line.substring(heading.end);
      final ending = _headingEnd.firstMatch(content);
      return TextSpan(
        style: _markdownTheme.heading(context, heading[1]!.length),
        children: [
          TextSpan(text: heading[0], style: _marker),
          ..._formattedInline(content.substring(0, ending?.start), codeStyle),
          if (ending != null) TextSpan(text: ending[0], style: _marker),
        ],
      );
    }
    final quote = _quote.firstMatch(line);
    final prefix = quote ?? _list.firstMatch(line);
    return TextSpan(
      style: quote == null ? null : mutedStyle,
      children: [
        if (prefix != null) TextSpan(text: prefix[0], style: mutedStyle),
        ..._formattedInline(line.substring(prefix?.end ?? 0), codeStyle),
      ],
    );
  }

  Iterable<TextSpan> _formattedInline(String text, TextStyle codeStyle) sync* {
    var offset = 0;
    for (final match in _inline.allMatches(text)) {
      final content = match[2] ?? match[4] ?? match[6]!;
      final code = match[1] != null;
      if (!code && content.trim() != content) continue;
      final marker = match[1] ?? match[3] ?? match[5]!;
      if (match.start > offset) {
        yield TextSpan(text: text.substring(offset, match.start));
      }
      yield TextSpan(text: marker, style: _marker);
      yield TextSpan(
        text: content,
        style: code
            ? codeStyle
            : TextStyle(
                fontWeight: marker.length >= 2 ? FontWeight.w700 : null,
                fontStyle: marker.length.isOdd ? FontStyle.italic : null,
              ),
      );
      yield TextSpan(text: marker, style: _marker);
      offset = match.end;
    }
    if (offset < text.length) yield TextSpan(text: text.substring(offset));
  }
}

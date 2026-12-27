import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:server_console/features/blog/blog_markdown_controller.dart';

void main() {
  testWidgets('Markdown renders as the cursor leaves a line', (tester) async {
    final controller = BlogMarkdownController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TextField(
            controller: controller,
            maxLines: null,
            strutStyle: const StrutStyle(forceStrutHeight: false),
          ),
        ),
      ),
    );
    final field = find.byType(TextField);
    TextSpan rendered() =>
        tester
                .state<EditableTextState>(find.byType(EditableText))
                .renderEditable
                .text!
            as TextSpan;

    await tester.enterText(field, '# 一级标题');
    expect(rendered().children!.first.style?.fontSize, isNull);

    const markdown = '# 一级标题\n**加粗**、*斜体*、`code`\n中文';
    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: markdown,
        selection: TextSelection.collapsed(offset: markdown.length),
        composing: TextRange(start: markdown.length - 2, end: markdown.length),
      ),
    );
    await tester.pump();
    final styled = rendered();
    final heading = styled.children!.first as TextSpan;
    expect(heading.style?.fontSize, greaterThan(20));
    expect(
      (heading.children!.first as TextSpan).style?.color,
      Colors.transparent,
    );
    final inline = styled.children![2] as TextSpan;
    final spans = inline.children!.cast<TextSpan>();
    expect(
      spans.singleWhere((span) => span.text == '加粗').style?.fontWeight,
      FontWeight.w700,
    );
    expect(
      spans.singleWhere((span) => span.text == '斜体').style?.fontStyle,
      FontStyle.italic,
    );
    expect(
      spans.singleWhere((span) => span.text == 'code').style?.fontFamily,
      'monospace',
    );
    expect(
      styled.children!
          .cast<TextSpan>()
          .singleWhere((span) => span.text == '中文')
          .style
          ?.decoration,
      TextDecoration.underline,
    );
    expect(styled.toPlainText(), markdown);
    expect(controller.text, markdown);
    final editable = tester
        .state<EditableTextState>(find.byType(EditableText))
        .renderEditable;
    double caretTop(int offset) =>
        editable.getLocalRectForCaret(TextPosition(offset: offset)).top;
    final firstLine = caretTop(2);
    final secondLine = caretTop(markdown.indexOf('\n') + 1);
    final thirdLine = caretTop(markdown.lastIndexOf('\n') + 1);
    expect(secondLine - firstLine, greaterThan(thirdLine - secondLine));

    controller.selection = const TextSelection.collapsed(offset: 2);
    await tester.pump();
    expect((rendered().children!.first as TextSpan).text, '# 一级标题');
  });

  testWidgets('headings inside fenced code remain literal', (tester) async {
    const markdown = '```text\n# literal\n```\n# Heading\n';
    final controller = BlogMarkdownController(text: markdown);
    addTearDown(controller.dispose);
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final styled = controller.buildTextSpan(
      context: tester.element(find.byType(Scaffold)),
      withComposing: false,
    );
    final lines = styled.children!.cast<TextSpan>();
    expect(lines[2].text, '# literal');
    expect(lines[2].style?.fontFamily, 'monospace');
    expect(lines[6].style?.fontSize, greaterThan(20));
    expect(styled.toPlainText(), markdown);
  });
}

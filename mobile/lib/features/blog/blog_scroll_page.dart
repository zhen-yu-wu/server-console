import 'package:material_ui/material_ui.dart';

import '../../core/ui/console_ui.dart';

/// Overlay the blog's slim red and gold indicator without intercepting touches.
class BlogScrollPage extends StatefulWidget {
  const BlogScrollPage({super.key, required this.children}) : child = null;
  const BlogScrollPage.scrollable({super.key, required this.child})
    : children = const [];
  final Widget? child;
  final List<Widget> children;
  @override
  State<BlogScrollPage> createState() => _BlogScrollPageState();
}

class _BlogScrollPageState extends State<BlogScrollPage> {
  final _position = ValueNotifier<(double, double)>((0, 0));

  void _update(ScrollMetrics metrics) {
    if (metrics.axis != Axis.vertical) return;
    final range = metrics.maxScrollExtent - metrics.minScrollExtent;
    final height = metrics.viewportDimension;
    if (range <= 0 || height <= 0) {
      _position.value = (0, 0);
      return;
    }
    final length = (height * height / (height + range))
        .clamp(36.0, double.infinity)
        .toDouble();
    _position.value = (
      (height - length) *
          ((metrics.pixels - metrics.minScrollExtent) / range).clamp(0.0, 1.0),
      length,
    );
  }

  @override
  void dispose() {
    _position.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      NotificationListener<ScrollMetricsNotification>(
        onNotification: (n) {
          if (n.depth == 0) _update(n.metrics);
          return false;
        },
        child: NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n.depth == 0) _update(n.metrics);
            return false;
          },
          child: widget.child ?? ConsolePage(children: widget.children),
        ),
      ),
      ValueListenableBuilder<(double, double)>(
        valueListenable: _position,
        builder: (context, value, _) {
          final (top, height) = value;
          if (height == 0) return const SizedBox.shrink();
          final red = context.isDark
              ? const Color(0xFFC34A39)
              : const Color(0xFFA73228);
          const gold = Color(0xFFE1B34D);
          final band = 8 / height;
          return Positioned(
            top: top,
            right: 2,
            height: height,
            width: 3,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(2),
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [gold, gold, red, red, gold, gold],
                    stops: [0, band, band, 1 - band, 1 - band, 1],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    ],
  );
}

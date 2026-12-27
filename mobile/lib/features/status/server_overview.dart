import 'package:material_ui/material_ui.dart';

import '../../core/ui/console_ui.dart';
import '../connections/server_monitor_settings.dart';
import 'status_source.dart';

String _formatUptime(Duration value) {
  final days = value.inDays;
  final hours = value.inHours.remainder(24);
  final minutes = value.inMinutes.remainder(60);
  if (days > 0) return '$days 天 $hours 小时';
  if (hours > 0) return '$hours 小时 $minutes 分钟';
  if (minutes > 0) return '$minutes 分钟';
  return '${value.inSeconds} 秒';
}

class ServerOverview extends StatelessWidget {
  const ServerOverview({
    super.key,
    required this.snapshot,
    required this.metrics,
    required this.compact,
    required this.busy,
    required this.failed,
    required this.action,
    this.commandAction,
    this.emptyHint,
  });

  final ServerSnapshot? snapshot;
  final List<ServerMetric> metrics;
  final bool compact;
  final bool busy;
  final bool failed;
  final VoidCallback? action;
  final VoidCallback? commandAction;
  final String? emptyHint;

  @override
  Widget build(BuildContext context) {
    final data = snapshot;
    final status = switch ((busy, failed, data != null)) {
      (true, _, _) => _ServerState.loading,
      (_, true, true) => _ServerState.stale,
      (_, true, false) => _ServerState.failed,
      (_, _, true) => _ServerState.ready,
      _ => _ServerState.disconnected,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Panel(
          key: const ValueKey('server-overview-card'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SectionTitle(
                '服务器概况',
                trailing: compact || data != null
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (commandAction != null)
                            TextButton(
                              onPressed: busy ? null : commandAction,
                              child: const Text('SSH 命令'),
                            ),
                          IconButton(
                            onPressed: action,
                            tooltip: compact ? '查看服务器详情' : '刷新状态',
                            color: context.accent,
                            icon: Icon(
                              compact
                                  ? Icons.chevron_right_rounded
                                  : Icons.refresh_rounded,
                            ),
                          ),
                        ],
                      )
                    : null,
              ),
              const SizedBox(height: 6),
              Divider(height: 1, color: context.rule),
              const SizedBox(height: 14),
              if (data == null) ...[
                Row(
                  children: [
                    Icon(status.icon, size: 18, color: status.color(context)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        busy
                            ? '正在读取服务器'
                            : failed
                            ? '未能读取服务器概况'
                            : '未连接服务器',
                        style: TextStyle(color: status.color(context)),
                      ),
                    ),
                  ],
                ),
                if (emptyHint case final hint?) ...[
                  const SizedBox(height: 6),
                  Text(hint, style: TextStyle(color: context.muted)),
                ],
              ] else ...[
                _ServerIdentity(snapshot: data, status: status, stale: failed),
                if (data.system.kernel != null ||
                    data.system.uptime != null) ...[
                  const SizedBox(height: 14),
                  _FieldGrid(
                    maxColumns: 2,
                    minWidth: 110,
                    children: [
                      if (data.system.kernel case final kernel?)
                        _SystemField(label: '内核版本', value: kernel),
                      if (data.system.uptime case final uptime?)
                        _SystemField(
                          label: '运行时长',
                          value: _formatUptime(uptime),
                        ),
                    ],
                  ),
                ],
                if (metrics.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Divider(height: 1, color: context.rule),
                  const SizedBox(height: 12),
                  _FieldGrid(
                    maxColumns: 3,
                    minWidth: 76,
                    children: [
                      for (final metric in metrics)
                        _MetricCard(
                          metric: metric,
                          showDetail:
                              !compact || metric.option == MonitorOption.disk,
                        ),
                    ],
                  ),
                ],
              ],
            ],
          ),
        ),
      ],
    );
  }
}

enum _ServerState {
  disconnected('未连接', Icons.link_off, null),
  loading('读取中', Icons.sync, null),
  ready('在线', Icons.check_rounded, null),
  stale('数据过期', Icons.history, Color(0xFF765628)),
  failed('读取失败', Icons.error_outline, Color(0xFF8D4047));

  const _ServerState(this.label, this.icon, this._color);

  final String label;
  final IconData icon;
  final Color? _color;

  Color color(BuildContext context) => switch (this) {
    disconnected => context.muted,
    loading || ready => context.accent,
    stale || failed => context.tone(_color!),
  };
}

class _ServerIdentity extends StatelessWidget {
  const _ServerIdentity({
    required this.snapshot,
    required this.status,
    required this.stale,
  });

  final ServerSnapshot snapshot;
  final _ServerState status;
  final bool stale;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final system = snapshot.system;
    final hostname = system.hostname;
    final hostDetails = [
      if (hostname != null && hostname != snapshot.name) '主机名 $hostname',
      ?system.architecture,
    ].join(' · ');
    final when = snapshot.observedAt;
    final time = DateUtils.isSameDay(when, DateTime.now())
        ? localTime(when)
        : '${localDate(when)} ${localTime(when)}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                snapshot.name,
                style: text.titleLarge?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(width: 8),
            _StatusPill(status: status),
          ],
        ),
        if (system.os case final os?) ...[
          const SizedBox(height: 4),
          Text(os, style: text.bodyMedium),
        ],
        if (hostDetails.isNotEmpty)
          Text(
            hostDetails,
            style: text.bodySmall?.copyWith(color: context.muted),
          ),
        const SizedBox(height: 4),
        Text(
          '${stale ? '上次成功' : '采样于'} $time',
          style: text.bodySmall?.copyWith(color: context.muted),
        ),
      ],
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.status});

  final _ServerState status;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: status.color(context).withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(status.icon, size: 14, color: status.color(context)),
          const SizedBox(width: 4),
          Text(
            status.label,
            style: TextStyle(
              color: status.color(context),
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    ),
  );
}

class _FieldGrid extends StatelessWidget {
  const _FieldGrid({
    required this.maxColumns,
    required this.minWidth,
    required this.children,
  });

  final int maxColumns;
  final double minWidth;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const gap = 10.0;
      final scaledWidth = MediaQuery.textScalerOf(context).scale(minWidth);
      final limit = children.length.clamp(1, maxColumns);
      final columns = ((constraints.maxWidth + gap) / (scaledWidth + gap))
          .floor()
          .clamp(1, limit)
          .toInt();
      final width = (constraints.maxWidth - (columns - 1) * gap) / columns;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var start = 0; start < children.length; start += columns) ...[
            if (start > 0) const SizedBox(height: gap),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (
                    var index = start;
                    index < start + columns && index < children.length;
                    index++
                  ) ...[
                    if (index > start) const SizedBox(width: gap),
                    SizedBox(width: width, child: children[index]),
                  ],
                ],
              ),
            ),
          ],
        ],
      );
    },
  );
}

class _SystemField extends StatelessWidget {
  const _SystemField({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: context.muted),
      ),
      const SizedBox(height: 2),
      Text(value, style: const TextStyle(fontWeight: FontWeight.w600)),
    ],
  );
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({required this.metric, required this.showDetail});

  final ServerMetric metric;
  final bool showDetail;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Tooltip(
      message: metric.detail,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: context.colors.surfaceContainerLow,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Padding(
          padding: const EdgeInsets.all(9),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                metric.name,
                style: text.bodySmall?.copyWith(color: context.muted),
              ),
              Text(
                '${metric.percent}%',
                style: text.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              if (showDetail)
                Text(
                  metric.detail,
                  style: text.bodySmall?.copyWith(color: context.muted),
                ),
              const SizedBox(height: 6),
              const Spacer(),
              ExcludeSemantics(
                child: LinearProgressIndicator(
                  value: (metric.percent / 100).clamp(0, 1),
                  backgroundColor: context.rule,
                  color: context.accent,
                  minHeight: 3,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

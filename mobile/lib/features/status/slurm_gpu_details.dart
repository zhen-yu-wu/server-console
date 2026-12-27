final _jobBoundary = RegExp(r'^JobId=', multiLine: true);
final _jobField = RegExp(
  r'(?:^|\s)(JobId|ArrayJobId|ArrayTaskId|HetJobId|HetJobOffset|Reason|ReqTRES|AllocTRES|TRES|JOB_GRES|TresPerJob|TresPerNode|TresPerSocket|TresPerTask)=(\S+)',
  caseSensitive: false,
);
final _nodeGres = RegExp(
  r'^[ \t]*Nodes=(\S+)[^\r\n]*?[ \t]GRES(?:_IDX)?=(\S+)',
  multiLine: true,
);
final _gpuIndexes = RegExp(
  r'(?:^|,)gpu(?::([^,:()]+):\d+|:\d+|:([^,:()]+))?\(IDX:([\d,-]+)\)',
);
final _gpuCount = RegExp(
  r'(?:^|,)(?:gres/)?gpu(?::([^,:=]+))?[:=](\d+)(?=,|$)',
);
const _active = {
  'RUNNING',
  'CONFIGURING',
  'COMPLETING',
  'SUSPENDED',
  'RESIZING',
  'STOPPED',
  'SIGNALING',
  'STAGE_OUT',
};

Map<String, SlurmGpuDetails> parseSlurmGpuDetails(String output) {
  final jobs = <String, SlurmGpuDetails>{};
  final starts = _jobBoundary
      .allMatches(output)
      .map((match) => match.start)
      .toList();
  for (final (index, start) in starts.indexed) {
    final block = output.substring(
      start,
      index + 1 < starts.length ? starts[index + 1] : output.length,
    );
    final fields = {
      for (final field in _jobField.allMatches(block))
        field[1]!.toLowerCase(): field[2]!,
    };
    final id = fields['jobid'];
    if (id == null) continue;
    final details = SlurmGpuDetails(fields, block);
    jobs[id] = details;
    final array = fields['arrayjobid'];
    final task = fields['arraytaskid'];
    if (array != null && task != null) {
      jobs['${array}_$task'] = details;
      if (!task.startsWith('[')) jobs['${array}_[$task]'] = details;
    }
    final group = fields['hetjobid'];
    final offset = fields['hetjoboffset'];
    if (group != null && offset != null) jobs['$group+$offset'] = details;
  }
  return jobs;
}

class SlurmGpuDetails {
  const SlurmGpuDetails(this._fields, this._block);

  final Map<String, String> _fields;
  final String _block;

  String? get pendingReason => switch (_fields['reason']) {
    null || 'None' || '(null)' => null,
    'Resources' => '等待资源',
    'Priority' => '等待调度优先级',
    'Dependency' => '等待依赖作业',
    'ReqNodeNotAvail' => '所需节点不可用',
    final reason => reason,
  };

  List<String> labels(String state) {
    if (_active.contains(state)) {
      final nodes = _nodeGres.allMatches(_block).toList();
      final gpuLabels = [
        for (final node in nodes)
          for (final gpu in _gpuIndexes.allMatches(node[2]!))
            [
              'GPU ${gpu[3]}',
              ?(gpu[1] ?? gpu[2]),
              if (nodes.length > 1 ||
                  node[1]!.contains('[') ||
                  node[1]!.contains(','))
                node[1]!,
            ].join(' · '),
      ];
      if (gpuLabels.isNotEmpty) return gpuLabels;
      final allocated = _countLabels(
        _fields['alloctres'] ?? _fields['tres'],
        '已分配',
      );
      if (allocated.isNotEmpty) return allocated;
    }
    var unspecified = const <String>[];
    for (final (key, prefix) in const [
      ('reqtres', '申请'),
      ('tresperjob', '申请'),
      ('trespernode', '每节点申请'),
      ('trespersocket', '每插槽申请'),
      ('trespertask', '每进程申请'),
      ('job_gres', '每节点申请'),
      ('tres', '申请'),
    ]) {
      final field = _fields[key];
      final requested = _countLabels(field, prefix);
      if (requested.isEmpty) continue;
      if (_gpuCount.allMatches(field!).any((match) => match[1] != null)) {
        return requested;
      }
      if (unspecified.isEmpty) unspecified = requested;
    }
    return unspecified;
  }
}

List<String> _countLabels(String? field, String prefix) {
  final values = <(String?, int)>[
    for (final match in _gpuCount.allMatches(field ?? ''))
      (match[1], int.parse(match[2]!)),
  ];
  final typedCount = values.fold(
    0,
    (sum, gpu) => sum + (gpu.$1 == null ? 0 : gpu.$2),
  );
  return [
    for (final (model, count) in values)
      if (model != null && count > 0)
        '$prefix $model ×$count'
      else if (model == null && count > typedCount)
        '$prefix GPU ×${count - typedCount}',
  ];
}

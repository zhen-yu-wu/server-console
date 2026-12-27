import 'dart:convert';
import 'dart:math' as math;

typedef SlurmCapacity = ({int? cpus, int? memoryMiB, int? gpus});

final _field = RegExp(
  r'(?:^|\s)(NodeName|State|CPUEfctv|CPUTot|CPUAlloc|RealMemory|MemSpecLimit|AllocMem|CfgTRES|AllocTRES|Gres|GresUsed)=(\S*)',
);

Map<String, SlurmCapacity>? parseSlurmCapacity(String output) {
  final nodes = <String, SlurmCapacity>{};
  var readState = false;
  for (final line in const LineSplitter().convert(output)) {
    final fields = {
      for (final match in _field.allMatches(line)) match[1]!: match[2]!,
    };
    final name = fields['NodeName'];
    final state = fields['State']?.split('+');
    if (name == null || state == null) continue;
    readState = true;
    if (!const {'IDLE', 'MIXED', 'ALLOCATED'}.contains(state.first) ||
        state
            .skip(1)
            .any(
              (flag) =>
                  !const {'CLOUD', 'DYNAMIC_NORM', 'PERFCTRS'}.contains(flag),
            )) {
      continue;
    }

    final configured = _tres(fields['CfgTRES']);
    final allocated = _tres(fields['AllocTRES']);
    final gres = fields['Gres'];
    final gresUsed = fields['GresUsed'];
    final configuredGpus = _gpuTres(configured) ?? _gpuGres(gres);
    final allocatedGpus =
        _gpuTres(allocated) ??
        _gpuGres(gresUsed) ??
        (fields.containsKey('AllocTRES') && _gpuTres(configured) != null
            ? 0
            : null);
    final sharedGpu =
        _usesSharedGpu(allocated) ||
        (gresUsed != null &&
            RegExp(r'(?:^|,)(?:mps|shard)(?::[^,:()]+)?:[1-9]\d*\b')
                .hasMatch(gresUsed));
    final effectiveCpus = int.tryParse(
      fields['CPUEfctv'] ?? fields['CPUTot'] ?? '',
    );
    final realMemory = int.tryParse(fields['RealMemory'] ?? '');
    final reservedMemory = int.tryParse(fields['MemSpecLimit'] ?? '') ?? 0;
    nodes[name] = (
      cpus: _remaining(effectiveCpus, int.tryParse(fields['CPUAlloc'] ?? '')),
      memoryMiB: _remaining(
        realMemory == null ? null : realMemory - reservedMemory,
        int.tryParse(fields['AllocMem'] ?? ''),
      ),
      gpus: sharedGpu
          ? null
          : (configuredGpus == 0
                ? 0
                : _remaining(configuredGpus, allocatedGpus)),
    );
  }
  return readState ? nodes : null;
}

int? _remaining(int? configured, int? allocated) =>
    configured == null || allocated == null
    ? null
    : math.max(0, configured - allocated);

Map<String, String> _tres(String? field) => {
  for (final match in RegExp(
    r'(?:^|,)([^,=]+)=([^,]+)',
  ).allMatches(field ?? ''))
    match[1]!: match[2]!,
};

int? _gpuTres(Map<String, String> tres) {
  final total = int.tryParse(tres['gres/gpu'] ?? '');
  if (total != null) return total;
  final typed = [
    for (final entry in tres.entries)
      if (entry.key.startsWith('gres/gpu:')) int.tryParse(entry.value) ?? 0,
  ];
  return typed.isEmpty ? null : typed.reduce((a, b) => a + b);
}

int? _gpuGres(String? gres) {
  if (gres == null) return null;
  return RegExp(r'(?:^|,)gpu(?::[^,:()]+)?:(\d+)(?=\(|,|$)')
      .allMatches(gres)
      .fold<int>(0, (total, match) => total + int.parse(match[1]!));
}

bool _usesSharedGpu(Map<String, String> allocated) => allocated.entries.any(
  (entry) =>
      RegExp(r'^gres/(mps|shard)(:|$)').hasMatch(entry.key) &&
      (int.tryParse(entry.value) ?? 0) > 0,
);

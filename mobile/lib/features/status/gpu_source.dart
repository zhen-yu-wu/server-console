import 'dart:async';
import 'dart:convert';

import 'package:dartssh2/dartssh2.dart';

import 'gpu_process_source.dart';
import 'gpu_status.dart';

typedef GpuCommand = Future<SSHRunResult> Function(String command);

Future<GpuSnapshot?> readGpus(GpuCommand run) async {
  final results = await Future.wait([
    _probe(run, 'NVIDIA', _nvidiaCommand, _parseNvidia),
    _probe(run, 'AMD', _amdCommand, _parseAmd),
  ]);
  final devices = [for (final result in results) ...result.devices];
  final issues = [for (final result in results) ...result.issues];
  if (devices.isEmpty && issues.isEmpty) return null;
  return GpuSnapshot(
    devices: devices,
    issues: issues,
    processesByDevice: await readGpuProcesses(run, devices),
  );
}

Future<GpuSnapshot> _probe(
  GpuCommand run,
  String vendor,
  String command,
  List<GpuDevice> Function(String) parse,
) async {
  const empty = GpuSnapshot(devices: []);
  try {
    final result = await run(command).timeout(const Duration(seconds: 7));
    final output = utf8.decode(result.stdout, allowMalformed: true);
    if (result.exitCode == 127) return empty;
    if (result.exitCode != 0 || result.exitSignal != null) {
      final errors = utf8.decode(result.stderr, allowMalformed: true);
      if ('$output\n$errors'.toLowerCase().contains('no devices were found')) {
        return empty;
      }
      return GpuSnapshot(devices: const [], issues: ['$vendor GPU 状态读取失败']);
    }
    return GpuSnapshot(devices: parse(output));
  } on TimeoutException {
    return GpuSnapshot(devices: const [], issues: ['$vendor GPU 状态读取超时']);
  } on SSHError {
    return GpuSnapshot(devices: const [], issues: ['$vendor GPU 读取时 SSH 会话中断']);
  } on Exception {
    return GpuSnapshot(devices: const [], issues: ['$vendor GPU 状态暂时无法读取']);
  }
}

const _nvidiaCommand =
    'LC_ALL=C nvidia-smi '
    '--query-gpu=index,name,utilization.gpu,memory.used,memory.total,temperature.gpu '
    '--format=csv,noheader,nounits';

const _amdCommand = r'''
read_gpu_value() {
  if [ -r "$1" ]; then cat "$1" 2>/dev/null || :; fi
}
for card in /sys/class/drm/card[0-9]*; do
  case "${card##*/}" in *-*) continue ;; esac
  device="$card/device"
  case "$(readlink "$device/driver" 2>/dev/null)" in
    */amdgpu) ;;
    *) continue ;;
  esac
  temp=
  for sensor in "$device"/hwmon/hwmon*/temp1_input; do
    if [ -r "$sensor" ]; then temp=$(read_gpu_value "$sensor"); break; fi
  done
  printf '%s|%s|%s|%s|%s|%s\n' "${card##*/}" \
    "$(read_gpu_value "$device/product_name")" \
    "$(read_gpu_value "$device/gpu_busy_percent")" \
    "$(read_gpu_value "$device/mem_info_vram_used")" \
    "$(read_gpu_value "$device/mem_info_vram_total")" "$temp"
done
''';

List<GpuDevice> _parseNvidia(String output) {
  const mib = 1024 * 1024;
  final devices = <GpuDevice>[];
  for (final line in const LineSplitter().convert(output)) {
    final fields = line.split(',').map((field) => field.trim()).toList();
    if (fields.length < 6 || int.tryParse(fields.first) == null) continue;
    final metrics = fields.length - 4;
    final name = fields.sublist(1, metrics).join(', ').replaceAll('"', '');
    final used = int.tryParse(fields[metrics + 1]);
    final total = int.tryParse(fields[metrics + 2]);
    devices.add(
      GpuDevice(
        id: 'GPU ${fields.first}',
        name: name.isEmpty ? 'NVIDIA GPU' : name,
        load: _percent(fields[metrics]),
        memoryUsed: used == null ? null : used * mib,
        memoryTotal: total == null ? null : total * mib,
        temperature: _temperature(fields.last),
      ),
    );
  }
  return devices;
}

List<GpuDevice> _parseAmd(String output) {
  final devices = <GpuDevice>[];
  for (final line in const LineSplitter().convert(output)) {
    final fields = line.split('|').map((field) => field.trim()).toList();
    if (fields.length != 6 || !RegExp(r'^card\d+$').hasMatch(fields.first)) {
      continue;
    }
    final milliCelsius = _temperature(fields[5]);
    devices.add(
      GpuDevice(
        id: fields[0],
        name: fields[1].isEmpty ? 'AMD GPU' : fields[1],
        load: _percent(fields[2]),
        memoryUsed: int.tryParse(fields[3]),
        memoryTotal: int.tryParse(fields[4]),
        temperature: milliCelsius == null ? null : milliCelsius / 1000,
      ),
    );
  }
  return devices;
}

int? _percent(String text) {
  final value = int.tryParse(text);
  return value != null && value >= 0 && value <= 100 ? value : null;
}

double? _temperature(String text) {
  final value = double.tryParse(text);
  return value != null && value.isFinite ? value : null;
}

class GpuDevice {
  const GpuDevice({
    required this.id,
    required this.name,
    this.load,
    this.memoryUsed,
    this.memoryTotal,
    this.temperature,
  });

  final String id;
  final String name;
  final int? load;
  final int? memoryUsed;
  final int? memoryTotal;
  final double? temperature;

  bool get hasMemory =>
      memoryTotal != null &&
      memoryTotal! > 0 &&
      memoryUsed != null &&
      memoryUsed! >= 0 &&
      memoryUsed! <= memoryTotal!;
}

class GpuSnapshot {
  const GpuSnapshot({
    required this.devices,
    this.issues = const [],
    this.processesByDevice = const {},
  });

  final List<GpuDevice> devices;
  final List<String> issues;
  final Map<String, List<GpuProcess>> processesByDevice;

  ({int average, int count})? get load {
    final values = devices
        .map((device) => device.load)
        .whereType<int>()
        .toList();
    if (values.isEmpty) return null;
    return (
      average: (values.reduce((a, b) => a + b) / values.length).round(),
      count: values.length,
    );
  }

  ({int used, int total, int count})? get memory {
    final values = devices.where((device) => device.hasMemory).toList();
    if (values.isEmpty) return null;
    return (
      used: values.fold(0, (sum, device) => sum + device.memoryUsed!),
      total: values.fold(0, (sum, device) => sum + device.memoryTotal!),
      count: values.length,
    );
  }
}

class GpuProcess {
  const GpuProcess({
    required this.pid,
    this.user,
    this.slurmJob,
    this.sourceChecked = false,
  });

  final int pid;
  final String? user;
  final String? slurmJob;
  final bool sourceChecked;
}

import 'dart:io';

/// Compose 서비스 하나의 사용량. [cpu] 는 Docker 가 알려 준 비율(코어 하나가 100%), [memory] 는 바이트.
typedef ContainerUsage = ({double cpu, int memory});

/// `popoling-<projectId>` Compose 프로젝트 컨테이너의 서비스별 사용량(FR-21). 포폴링이 띄운 컨테이너만 본다.
/// Docker 가 꺼져 있거나 읽지 못하면 빈 맵.
Future<Map<String, ContainerUsage>> readComposeUsage(String projectId, {Map<String, String> environment = const {}}) async {
  final ps = await Process.run(
    'docker',
    ['ps', '--filter', 'label=com.docker.compose.project=popoling-$projectId', '--format', '{{.ID}}\t{{.Label "com.docker.compose.service"}}'],
    environment: environment,
  );
  if (ps.exitCode != 0) return const {};
  final services = <String, String>{
    for (final line in (ps.stdout as String).split('\n'))
      if (line.trim().split('\t') case [final id, final service]) id: service,
  };
  if (services.isEmpty) return const {};
  final stats = await Process.run(
    'docker',
    ['stats', '--no-stream', '--format', '{{.ID}}\t{{.CPUPerc}}\t{{.MemUsage}}', ...services.keys],
    environment: environment,
  );
  if (stats.exitCode != 0) return const {};
  return parseDockerStats(stats.stdout as String, services);
}

/// `docker stats --format '{{.ID}}\t{{.CPUPerc}}\t{{.MemUsage}}'` 출력을 서비스 이름별로 더한다.
Map<String, ContainerUsage> parseDockerStats(String out, Map<String, String> serviceOf) {
  final result = <String, ContainerUsage>{};
  for (final line in out.split('\n')) {
    if (line.trim().split('\t') case [final id, final cpuText, final memText]) {
      final service = serviceOf[id];
      final cpu = double.tryParse(cpuText.replaceAll('%', '').trim());
      final memory = parseDockerSize(memText.split('/').first);
      if (service == null || cpu == null || memory == null) continue;
      final before = result[service];
      result[service] = (cpu: (before?.cpu ?? 0) + cpu / 100, memory: (before?.memory ?? 0) + memory);
    }
  }
  return result;
}

/// `12.5MiB`·`1.2GB`·`512kB`·`0B` 같은 Docker 크기를 바이트로.
int? parseDockerSize(String text) {
  final m = RegExp(r'^([\d.]+)\s*([KMGT]?i?B)$', caseSensitive: false).firstMatch(text.trim());
  final n = double.tryParse(m?.group(1) ?? '');
  if (m == null || n == null) return null;
  final unit = m.group(2)!.toUpperCase();
  final base = unit.contains('I') ? 1024 : 1000;
  final power = switch (unit[0]) { 'K' => 1, 'M' => 2, 'G' => 3, 'T' => 4, _ => 0 };
  var bytes = n;
  for (var i = 0; i < power; i++) {
    bytes *= base;
  }
  return bytes.round();
}

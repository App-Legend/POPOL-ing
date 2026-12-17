import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:popoling_core/env_refs.dart';
import 'package:popoling_core/models.dart';
import 'package:popoling_core/shell_path.dart';

/// `docker` 명령을 셸 없이 인자 배열로 실행한다. 테스트에서는 [run]·[start] 를 바꿔 끼운다.
class DockerCli {
  DockerCli({this.executable = 'docker', RunProcess? run, StartProcess? start})
      : _run = run ?? _defaultRun,
        _start = start ?? _defaultStart;

  /// docker 실행 파일. macOS GUI 앱은 PATH 에 `/usr/local/bin` 이 없을 수 있어 절대 경로를 넘길 수 있다.
  final String executable;
  final RunProcess _run;
  final StartProcess _start;

  /// 명령을 끝까지 실행하고 결과를 돌려준다. docker 가 없으면 [DockerNotRunningException].
  Future<ProcessResult> run(List<String> args, {String? workingDirectory}) async {
    try {
      return await _run(executable, args, workingDirectory: workingDirectory);
    } on ProcessException {
      throw DockerNotRunningException();
    }
  }

  /// 오래 도는 명령(로그 따라가기)을 시작한다. docker 가 없으면 [DockerNotRunningException].
  Future<Process> start(List<String> args, {String? workingDirectory}) async {
    try {
      return await _start(executable, args, workingDirectory: workingDirectory);
    } on ProcessException {
      throw DockerNotRunningException();
    }
  }

  /// Docker 데몬에 연결되는지. CLI 가 없어도 false.
  Future<bool> daemonRunning() async {
    try {
      final r = await _run(executable, ['version', '--format', '{{.Server.Version}}']);
      return r.exitCode == 0;
    } on ProcessException {
      return false;
    }
  }

  // macOS 에서 아이콘으로 켠 앱은 PATH 가 짧아 `docker` 를 못 찾는다. 터미널과 같은 PATH 로 실행한다(#362).
  static Future<ProcessResult> _defaultRun(String exe, List<String> args, {String? workingDirectory}) async {
    final path = await loginShellPathOnce();
    return Process.run(exe, args,
        workingDirectory: workingDirectory,
        runInShell: false,
        environment: path == null ? null : {'PATH': path},
        stdoutEncoding: utf8,
        stderrEncoding: utf8);
  }

  static Future<Process> _defaultStart(String exe, List<String> args, {String? workingDirectory}) async {
    final path = await loginShellPathOnce();
    return Process.start(exe, args,
        workingDirectory: workingDirectory, runInShell: false, environment: path == null ? null : {'PATH': path});
  }
}

typedef RunProcess = Future<ProcessResult> Function(String executable, List<String> arguments,
    {String? workingDirectory});
typedef StartProcess = Future<Process> Function(String executable, List<String> arguments,
    {String? workingDirectory});

/// `docker compose ps --format json` 출력을 읽는다. 한 줄에 하나(새 버전)와 배열(옛 버전)을 모두 받는다.
List<ContainerStatus> parseComposePs(String output) {
  final text = output.trim();
  if (text.isEmpty) return const [];
  final List<Object?> rows = text.startsWith('[')
      ? jsonDecode(text) as List<Object?>
      : [for (final line in const LineSplitter().convert(text)) if (line.trim().isNotEmpty) jsonDecode(line)];
  return List.unmodifiable([
    for (final row in rows.whereType<Map<String, Object?>>()) _container(row),
  ]);
}

ContainerStatus _container(Map<String, Object?> row) {
  final state = _state(row['State'] as String? ?? '');
  final publishers = (row['Publishers'] as List<Object?>? ?? const []).whereType<Map<String, Object?>>();
  return ContainerStatus(
    service: row['Service'] as String? ?? '',
    name: row['Name'] as String? ?? '',
    state: state,
    health: _health(row['Health'] as String? ?? ''),
    ports: List.unmodifiable({
      for (final p in publishers)
        if ((p['PublishedPort'] as num? ?? 0) > 0) (p['PublishedPort'] as num).toInt(),
    }.toList()),
    exitCode: state == ContainerState.running ? null : (row['ExitCode'] as num?)?.toInt(),
  );
}

ContainerState _state(String s) => switch (s) {
      'created' => ContainerState.created,
      'running' => ContainerState.running,
      'restarting' => ContainerState.restarting,
      'paused' => ContainerState.paused,
      'dead' => ContainerState.dead,
      _ => ContainerState.exited, // exited, removing
    };

ContainerHealth _health(String s) => switch (s) {
      'starting' => ContainerHealth.starting,
      'healthy' => ContainerHealth.healthy,
      'unhealthy' => ContainerHealth.unhealthy,
      _ => ContainerHealth.none,
    };

/// `docker ps --format` 의 `{{.Ports}}` 에서 이 컴퓨터에 연 포트를 꺼낸다.
/// 예: `0.0.0.0:8080->80/tcp, [::]:8080->80/tcp` → {8080}
Set<int> parsePublishedPorts(String ports) =>
    {for (final m in RegExp(r':(\d+)->').allMatches(ports)) int.parse(m[1]!)};

/// 밖에서 켠 컨테이너 목록(`docker ps` 를 탭으로 나눈 7칸)에서 [composeFile] 로 켠 실행 중인 것만 고른다.
/// 라벨의 `config_files` 는 쉼표로 나눈 여러 파일일 수 있다. [ownPrefix] 로 시작하는 프로젝트는 포폴링이 띄운 것이라 뺀다.
List<ContainerStatus> parseOutsidePs(String output, String composeFile, String ownPrefix) {
  bool same(String path) {
    try {
      return FileSystemEntity.identicalSync(path, composeFile);
    } on FileSystemException {
      return false; // WSL 경로 등 여기서 열 수 없는 파일은 같다고 하지 않는다.
    }
  }

  return [
    for (final line in const LineSplitter().convert(output))
      if (line.split('\t') case [final project, final service, final files, final ports, final name, 'running', final status]
          when !project.startsWith(ownPrefix) && files.split(',').any(same))
        ContainerStatus(
          service: service,
          name: name,
          state: ContainerState.running,
          health: status.contains('(healthy)')
              ? ContainerHealth.healthy
              : status.contains('(unhealthy)')
                  ? ContainerHealth.unhealthy
                  : status.contains('(health: starting)')
                      ? ContainerHealth.starting
                      : ContainerHealth.none,
          ports: parsePublishedPorts(ports).toList(),
        ),
  ];
}

/// [text] 에서 `.env` 값을 `****` 로 가린다. 4글자보다 짧은 값은 흔한 단어와 겹쳐 가리지 않는다.
String maskSecrets(String text, Iterable<String> secrets) {
  var out = text;
  for (final s in secrets.where((s) => s.length >= 4).toList()..sort((a, b) => b.length - a.length)) {
    out = out.replaceAll(s, '****');
  }
  return out;
}

/// `.env` 파일의 값들(빈 값 제외). 파일이 없거나 읽을 수 없으면 빈 목록. 읽는 규칙은 [readEnvMap] 하나만 쓴다.
List<String> readEnvValues(String path) => [for (final v in readEnvMap(path).values) if (v.isNotEmpty) v];

/// 프로세스의 stdout·stderr 를 줄 단위로 합쳐 흘려보낸다. 둘 다 끝나면 닫힌다.
Stream<String> processLines(Process process) {
  final controller = StreamController<String>();
  var open = 2;
  void done() {
    if (--open == 0) controller.close();
  }

  for (final stream in [process.stdout, process.stderr]) {
    stream
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(controller.add, onError: controller.addError, onDone: done);
  }
  return controller.stream;
}

/// `docker compose config --format json` 출력에서 이미지를 만드는(`build:` 있는) 서비스 → 이미지 이름.
///
/// 이미지 이름은 서비스의 `image:` 가 있으면 그 값, 없으면 compose 가 붙이는 `<compose 프로젝트>-<서비스>`.
/// [services] 가 비면 파일 전체를 본다.
Map<String, String> buildImages(String configJson, String composeProject, List<String> services) {
  final root = jsonDecode(configJson);
  final all = root is Map<String, Object?> && root['services'] is Map<String, Object?>
      ? root['services'] as Map<String, Object?>
      : const <String, Object?>{};
  return {
    for (final MapEntry(key: name, value: svc) in all.entries)
      if ((services.isEmpty || services.contains(name)) && svc is Map<String, Object?> && svc['build'] != null)
        name: svc['image'] is String ? svc['image'] as String : '$composeProject-$name',
  };
}

/// `docker compose up` 실패 출력에서 이미지 빌드 실패·이미지 받기 실패를 가려낸다(기획서 v1.8 §8).
///
/// 출력 전체를 줄마다 본다. 빌드 오류는 끝 몇 줄 밖에 있을 수 있어서다. 빌드 실패면 그 줄들(최대 [maxLines]줄)을
/// [errorLines] 에 담는다. 둘 다 아니면 둘 다 false 다. Docker 문구가 바뀌면 일반 실패로 떨어진다.
({bool build, bool pull, List<String> errorLines}) classifyUpFailure(String output, {int maxLines = 10}) {
  final lines = [for (final l in const LineSplitter().convert(output)) if (l.trim().isNotEmpty) l.trim()];
  final buildLines = [
    for (final l in lines)
      if (l.startsWith('ERROR [') || _buildMarks.any(l.toLowerCase().contains)) l,
  ];
  if (buildLines.isNotEmpty) {
    return (build: true, pull: false, errorLines: buildLines.take(maxLines).toList());
  }
  final pull = lines.any((l) => _pullMarks.any(l.toLowerCase().contains));
  return (build: false, pull: pull, errorLines: const <String>[]);
}

const _buildMarks = ['failed to solve', 'failed to build'];
const _pullMarks = ['pull access denied', 'manifest unknown', 'failed to resolve reference', 'manifest for'];

/// `docker compose up` 실패 출력에서 "이미 쓰이는 포트" 번호를 꺼낸다. 그런 실패가 아니거나 문구가 낯설면 null.
///
/// Docker 가 거절한 경우(`Bind for …: port is already allocated`)와 OS 가 거절한 경우(`bind: address already in use`,
/// Windows 는 `Only one usage of each socket address`)를 본다. Windows 가 예약해 둔 포트는 쓰는 쪽이 없어 뺀다.
int? busyPort(String output) {
  for (final mark in _busyPortMarks) {
    final m = mark.firstMatch(output);
    if (m != null) return int.parse(m[1]!);
  }
  return null;
}

final _busyPortMarks = [
  RegExp(r'Bind for \S*:(\d+) failed: port is already allocated'),
  RegExp(r'listen tcp[46]? \S*:(\d+): bind: (?:address already in use|Only one usage of each socket address)'),
];

/// 실패 출력에서 Docker 데몬이 보낸 오류 한 줄(주소에 든 아이디·비밀번호는 가림). 없으면 null.
///
/// 데몬 줄만 고른다. compose 가 설정을 읽다 내는 오류는 문제의 값을 그대로 찍어서(compose 파일에 직접 적은
/// 비밀번호는 `.env` 값 가리기에 걸리지 않는다) 화면과 실행 기록에 남기지 않는다.
String? dockerErrorLine(String output, {int maxLength = 200}) {
  final found = const LineSplitter().convert(output).map((l) => l.trim()).where((l) => l.startsWith('Error response from daemon'));
  if (found.isEmpty) return null;
  final line = found.last.replaceAll(_urlCredentials, '://****@');
  return line.length > maxLength ? '${line.substring(0, maxLength)}…' : line;
}

final _urlCredentials = RegExp(r'://[^/\s"@]+@');

/// `docker compose config --format json` 에서 서비스마다 compose 파일이 PC 에 열라고 한 포트(`published`).
/// PC 포트를 Docker 가 고르는 것(`published` 없음)은 뺀다. 읽지 못하면 빈 맵.
Map<String, Set<int>> wantedHostPorts(String configJson) {
  final all = _configServices(configJson);
  final out = <String, Set<int>>{};
  for (final MapEntry(key: name, value: svc) in all.entries) {
    final ports = svc is Map<String, Object?> ? svc['ports'] : null;
    final wanted = {
      for (final p in ports is List ? ports : const [])
        if (p is Map<String, Object?>) ?int.tryParse('${p['published'] ?? ''}'),
    };
    if (wanted.isNotEmpty) out[name] = wanted;
  }
  return out;
}

/// [names] 와 그것이 `depends_on` 으로 기다리는 서비스들. [names] 가 비면 파일의 모든 서비스.
/// 설정을 읽지 못하면 [names] 그대로.
Set<String> withDependencies(String configJson, Iterable<String> names) {
  final all = _configServices(configJson);
  if (all.isEmpty) return {...names};
  final found = <String>{};
  void visit(String name) {
    if (!found.add(name)) return;
    final svc = all[name];
    final deps = svc is Map<String, Object?> ? svc['depends_on'] : null;
    if (deps is Map<String, Object?>) deps.keys.forEach(visit);
  }

  (names.isEmpty ? all.keys : names).forEach(visit);
  return found;
}

Map<String, Object?> _configServices(String configJson) {
  try {
    final root = jsonDecode(configJson);
    final services = root is Map<String, Object?> ? root['services'] : null;
    return services is Map<String, Object?> ? services : const {};
  } on FormatException {
    return const {};
  }
}

/// `docker compose config --no-env-resolution --format json` 에서 서비스들의 `env_file:` 이 가리키는 파일 경로.
/// 옛 Compose 는 글자만, 새 Compose 는 `{path: ...}` 로 적는다. 읽지 못하면 빈 목록.
List<String> envFilePaths(String configJson) {
  final out = <String>[];
  for (final svc in _configServices(configJson).values) {
    final files = svc is Map<String, Object?> ? svc['env_file'] : null;
    if (files is String) out.add(files);
    for (final f in files is List ? files : const []) {
      if (f is String) {
        out.add(f);
      } else if (f is Map<String, Object?> && f['path'] is String) {
        out.add(f['path'] as String);
      }
    }
  }
  return out;
}

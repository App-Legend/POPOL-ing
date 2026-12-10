import 'dart:async';
import 'dart:io';

import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/env_refs.dart';

import 'docker_cli.dart';
import 'volume_override.dart';

/// [ItemLauncher] 의 진짜 구현. Compose 는 `docker compose` CLI 로, 원격은 [HttpProbe]·[PortProbe] 로 다룬다.
///
/// 다른 계약은 함수로 받는다. 앱에서는 `register()` 가 끝난 뒤에 꺼내야 가짜가 진짜로 바뀌어 있기 때문이다.
class DockerItemLauncher implements ItemLauncher {
  DockerItemLauncher({
    required ProjectRepository Function() projects,
    required HttpProbe Function() http,
    required PortProbe Function() ports,
    DockerCli? docker,
  })  : _projects = projects, // ignore: prefer_initializing_formals
        _http = http, // ignore: prefer_initializing_formals
        _ports = ports, // ignore: prefer_initializing_formals
        _docker = docker ?? DockerCli();

  // 이름 붙은 인자는 `_` 로 시작할 수 없어 위에서 옮겨 담는다.
  final ProjectRepository Function() _projects;
  final HttpProbe Function() _http;
  final PortProbe Function() _ports;
  final DockerCli _docker;

  /// 원격 port 확인에서 기다리는 시간. `PortProbe.defaultTimeout`(2초)보다 길게 둔다.
  /// Windows 는 거부된 연결도 약 2초 다시 시도한 뒤에야 알려서, 2초면 '연결 거부'가 '응답 없음'으로 나온다.
  static const remotePortTimeout = Duration(seconds: 3);

  /// Compose 프로젝트 이름의 앞부분. 사용자가 직접 띄운 compose 와 섞이지 않게 한다(CLAUDE.md).
  static const projectPrefix = 'popoling-';

  /// 오류 안내에 붙일 명령 출력 줄 수.
  static const _outputLines = 20;

  @override
  Future<LaunchStatus> start(String projectId, ServiceConfig service) async {
    _rejectProcess(service);
    final project = await _projects().getProject(projectId);
    switch (service) {
      case ProcessService():
        throw StateError('unreachable');
      case RemoteService():
        return _checkRemote(project, service);
      case ComposeService():
        final c = await _compose(project, service, refreshVolumes: true);
        final outside = await _beforeUp(c);
        if (outside.isNotEmpty) return ComposeStatus(const [], outside: outside);
        await c.run(['up', '-d', ...service.services], action: '시작하지');
        await _requirePortsOpen(c);
        return _status(c);
    }
  }

  /// 열려야 할 포트가 안 열린 채 켜졌으면 그 컨테이너를 한 번 새로 만든다. 이미 만든 컨테이너는 포트를 비워도 그냥 켜면
  /// 계속 안 열리기 때문이다. 그래도 안 열리면 멈추고 실패로 알린다. **지우지는 않는다**: 지우면 이름 없는 볼륨(DB 데이터)을
  /// 다음 컨테이너가 이어받지 못한다(#257). `--force-recreate` 는 볼륨을 이어받는다(`-V` 를 붙이면 안 된다).
  Future<void> _requirePortsOpen(_Compose c) async {
    var closed = await c.unopenedPorts();
    if (closed.isEmpty) return;
    try {
      await c.run(['up', '-d', '--force-recreate', '--no-deps', ...closed.keys], action: '시작하지');
      closed = await c.unopenedPorts();
      if (closed.isEmpty) return;
    } on Exception {
      // 새로 만들지 못했으면 처음에 본 안 열린 포트로 안내한다(다시 확인하면 안 켜진 컨테이너라 빠져 성공처럼 보인다).
    }
    try {
      await c.run(['stop', ...closed.keys], action: '멈추지');
    } on Exception {
      // 못 멈춰도 실패 안내는 낸다.
    }
    final MapEntry(key: serviceName, value: ports) = closed.entries.first;
    throw ComposeCommandException(action: '시작하지', exitCode: 0, message: await c._portClosedMessage(serviceName, ports.first));
  }

  @override
  Future<bool> needsBuild(String projectId, ComposeService service) async {
    final project = await _projects().getProject(projectId);
    final c = await _compose(project, service);
    if ((await _status(c)).outside.isNotEmpty) return false; // 밖에서 켜 둔 항목은 만들 것이 없다
    final config = await c.run(['config', '--format', 'json'], action: '읽지');
    final Map<String, String> images;
    try {
      images = buildImages('${config.stdout}', c.base[2], service.services);
    } on FormatException {
      throw const PopolingException('compose 설정을 읽지 못해 이미지를 만들어야 하는지 알 수 없어요.');
    }
    for (final image in images.values) {
      final r = await _docker.run(['image', 'inspect', image]);
      if (r.exitCode != 0) return true;
    }
    return false;
  }

  @override
  Future<LaunchStatus> rebuildAndStart(String projectId, ComposeService service) async {
    final project = await _projects().getProject(projectId);
    final c = await _compose(project, service, refreshVolumes: true);
    final outside = await _beforeUp(c);
    if (outside.isNotEmpty) {
      final names = outside.map((o) => o.name).join(', ');
      throw ComposeCommandException(
          action: '시작하지', exitCode: 0, message: '포폴링 밖에서 켜 둔 $names 은(는) 다시 빌드하지 않아요. 터미널에서 끈 뒤 다시 시작해 주세요.');
    }
    await c.run(['up', '-d', '--build', ...service.services], action: '시작하지');
    await _requirePortsOpen(c);
    return _status(c);
  }

  @override
  Future<void> stop(String projectId, ServiceConfig service) async {
    _rejectProcess(service);
    final project = await _projects().getProject(projectId);
    switch (service) {
      case ProcessService():
        throw StateError('unreachable');
      case RemoteService():
        return; // 원격은 켜고 끄지 않는다(FR-18).
      case ComposeService():
        final c = await _compose(project, service);
        // 이 항목의 서비스만 멈춘다. 컨테이너는 지우지 않는다. 컨테이너를 지우면 이름 없는 볼륨(compose 파일에
        // `volumes:` 로 이름을 안 붙인 DB 의 데이터)을 다음 컨테이너가 이어받지 못해 데이터가 사라진다(#257).
        // 멈춘 컨테이너는 포트를 잡지 않고, 다시 시작하면 같은 컨테이너를 그대로 켠다. 상태에는 안 보인다([_status]).
        final names = service.services.isNotEmpty ? service.services : await c.fileServices();
        if (names.isEmpty) return;
        await c.run(['stop', ...names], action: '멈추지');
    }
  }

  @override
  Future<LaunchStatus> status(String projectId, ServiceConfig service) async {
    _rejectProcess(service);
    final project = await _projects().getProject(projectId);
    switch (service) {
      case ProcessService():
        throw StateError('unreachable');
      case RemoteService():
        return _checkRemote(project, service);
      case ComposeService():
        return _status(await _compose(project, service));
    }
  }

  @override
  Stream<String> logs(String projectId, ComposeService service, {int tail = 200}) {
    final processes = <Process>[];
    final lines = StreamController<String>();
    // 구독을 끊으면 곧바로 끝낸다. `async*` 의 finally 는 다음 줄이 올 때까지 안 돌아서, 조용한 컨테이너의 `docker logs` 가 남았다.
    lines.onCancel = () {
      for (final process in processes) {
        process.kill(); // 이 함수가 띄운 `docker logs` 프로세스만 끝낸다.
      }
    };
    lines.onListen = () => unawaited(() async {
      try {
        final project = await _projects().getProject(projectId);
        final c = await _compose(project, service);
        final outside = (await _status(c)).outside;
        // 밖에서 켠 것은 그쪽 compose 프로젝트 이름으로 부르지 않고 컨테이너 로그만 읽는다.
        final commands = outside.isEmpty
            ? {'': [...c.base, 'logs', '--follow', '--no-color', '--tail', '$tail', ...service.services]}
            : {for (final o in outside) outside.length == 1 ? '' : '${o.service}  | ': ['logs', '--follow', '--tail', '$tail', o.name]};
        final secrets = await c.secrets();
        var open = commands.length;
        for (final MapEntry(key: prefix, value: args) in commands.entries) {
          if (lines.isClosed || !lines.hasListener) return; // 시작하는 사이 구독이 끊겼다
          final process = await _docker.start(args, workingDirectory: project.folderPath);
          processes.add(process);
          if (!lines.hasListener) {
            process.kill();
            return;
          }
          processLines(process).listen((line) {
            if (!lines.isClosed) lines.add(maskSecrets('$prefix$line', secrets));
          }, onError: (Object e, StackTrace st) {
            if (!lines.isClosed) lines.addError(e, st);
          }, onDone: () {
            if (--open == 0 && !lines.isClosed) unawaited(lines.close());
          });
        }
      } catch (e, st) {
        if (!lines.isClosed) {
          lines.addError(e, st);
          unawaited(lines.close());
        }
      }
    }());
    return lines.stream;
  }

  @override
  Future<ItemRef?> composeOwnerOf(int port) async {
    try {
      final r = await _docker.run([
        'ps',
        '--filter', 'label=com.docker.compose.project',
        '--format', '{{.Label "com.docker.compose.project"}}\t{{.Label "com.docker.compose.service"}}\t{{.Ports}}',
      ]);
      if (r.exitCode != 0) return null;
      for (final line in (r.stdout as String).split('\n')) {
        final cols = line.trim().split('\t');
        if (cols.length < 3 || !cols[0].startsWith(projectPrefix)) continue;
        if (!parsePublishedPorts(cols[2]).contains(port)) continue;
        try {
          final item = await _itemFor(cols[0].substring(projectPrefix.length), cols[1]);
          if (item != null) return item;
        } on Exception {
          continue; // 이 후보의 프로젝트를 못 읽으면 다음 후보를 본다.
        }
      }
      return null;
    } on Exception {
      return null; // RuntimeQuery 처럼 모르면 null(약속).
    }
  }

  /// 컨테이너의 compose 서비스 이름으로 popoling.yaml 의 Compose 항목을 찾는다.
  Future<ItemRef?> _itemFor(String projectId, String composeService) async {
    final config = (await _projects().getProject(projectId)).config;
    final items = config?.services.whereType<ComposeService>() ?? const <ComposeService>[];
    final item = items.where((s) => s.services.contains(composeService)).firstOrNull ??
        items.where((s) => s.services.isEmpty).firstOrNull;
    return item == null ? null : ItemRef(projectId: projectId, serviceId: item.id);
  }

  /// 원격 항목 연결 확인. 주소·host 의 `${이름}` 은 프로젝트 `.env` 값으로 바꿔 요청하고(FR-18),
  /// 결과에는 바꾸기 전 모양만 남긴다. `.env` 에 없는 이름이 있으면 요청하지 않는다.
  Future<RemoteStatus> _checkRemote(Project project, RemoteService service) async {
    final ready = service.ready;
    final raw = switch (ready) {
      HttpReady(:final url) => url,
      PortReady(:final host?) => host,
      _ => null,
    };
    var used = const <String, String>{};
    String? expanded;
    if (raw != null && envRef.hasMatch(raw)) {
      final r = expandEnvRefs(raw, readEnvMap('${project.folderPath}${Platform.pathSeparator}.env'));
      if (r.missing.isNotEmpty) {
        return RemoteStatus(ProbeResult(
          target: raw,
          ok: false,
          failureReason: '프로젝트 폴더의 .env 에 ${r.missing.join(', ')} 값이 없어요. .env 에 적은 뒤 [다시 확인]을 눌러 주세요.',
        ));
      }
      used = r.used;
      expanded = r.text;
    }
    final probe = switch (ready) {
      HttpReady(:final url, :final expectStatus) => await _http().get(expanded ?? url, expectStatus: expectStatus),
      PortReady(:final port, :final host) =>
        await _ports().connect(port, host: host == null ? null : expanded ?? host, timeout: remotePortTimeout),
      _ => null,
    };
    if (probe == null) {
      return RemoteStatus(
          ProbeResult(target: service.id, ok: false, failureReason: '원격 항목은 http 또는 port 준비 조건이 필요해요'));
    }
    final target = hideEnvValues(probe.target, used);
    if (probe.ok) {
      return RemoteStatus(ProbeResult(target: target, ok: true, statusCode: probe.statusCode, elapsed: probe.elapsed));
    }
    final reason = remoteFailureReason(probe.failureReason);
    return RemoteStatus(ProbeResult(
      target: target,
      ok: false,
      statusCode: probe.statusCode,
      elapsed: probe.elapsed,
      failureReason: hideEnvValues(reason, used),
    ));
  }

  /// 컨테이너 상태. **떠 있는 컨테이너만** 담는다(실행 중·재시작 중·일시 정지).
  /// 멈춘 컨테이너는 [stop] 이 데이터를 지키려고 일부러 남겨 둔 것이라 없는 것으로 본다. 그래야 `ItemLauncher` 약속
  /// ("멈추면 컨테이너가 비어 있다")과 A 의 `containers.isNotEmpty`(남아 있나?) 판단이 그대로 맞는다.
  Future<ComposeStatus> _status(_Compose c) async {
    final r = await c.run(['ps', '--all', '--format', 'json', ...c.service.services], action: '확인하지');
    final mine = [for (final s in parseComposePs(r.stdout as String)) if (_alive.contains(s.state)) s];
    if (mine.isNotEmpty) return ComposeStatus(mine);
    final found = await c.outside();
    return ComposeStatus(const [], outside: found.whole);
  }

  /// `up` 전에 밖에서 켠 컨테이너를 본다(#265). 이 항목이 모두 밖에서 켜져 있으면 그 목록(띄우지 않는다),
  /// 아니면 빈 목록. 필요한 일부만 밖에서 포트를 잡고 있으면 `up` 해도 부딪히고 서로 연결되지 않으므로 실패로 알린다.
  Future<List<ContainerStatus>> _beforeUp(_Compose c) async {
    try {
      final mine = await c.run(['ps', '--all', '--format', 'json', ...c.service.services], action: '확인하지');
      if (parseComposePs('${mine.stdout}').any((s) => _alive.contains(s.state))) return const [];
    } on Exception {
      return const []; // 확인하지 못해도 시작은 막지 않는다. 문제가 있으면 `up` 이 알려 준다.
    }
    final found = await c.outside();
    if (found.whole.isNotEmpty) return found.whole;
    if (found.blocking.isNotEmpty) {
      final blocking = found.blocking.join(', ');
      throw ComposeCommandException(
          action: '시작하지',
          exitCode: 0,
          message: '터미널 등에서 켜 둔 $blocking 이(가) 포트를 쓰고 있어 ${c.service.id} 을(를) 시작하지 않았어요. '
              '따로 띄우면 서로 연결되지 않아요. $blocking 을(를) 끈 뒤 다시 시작하거나, ${c.service.id} 도 터미널에서 켜 주세요.');
    }
    return const [];
  }

  static const _alive = {ContainerState.running, ContainerState.restarting, ContainerState.paused};

  /// Docker 가 켜져 있는지 확인하고, 이 항목의 compose 명령 앞부분을 만든다.
  Future<_Compose> _compose(Project project, ComposeService service, {bool refreshVolumes = false}) async {
    if (!await _docker.daemonRunning()) throw DockerNotRunningException();
    final file = _composeFile(project, service);
    // 터미널에서 쓰던 DB 데이터가 보이게 볼륨 이름을 터미널과 같게 맞춘다. 내용이 없으면(''/null) 덮어쓰지 않는다.
    final override = await volumeOverrideFile(_docker, composeFile: file, folder: project.folderPath, projectId: project.id, refresh: refreshVolumes);
    return _Compose(_docker, project, service, file, override: override);
  }

  /// compose 파일의 절대 경로. 프로젝트 폴더 밖을 가리키면 거절한다(CLAUDE.md "작업 폴더는 프로젝트 하위").
  static String _composeFile(Project project, ComposeService service) {
    final folder = Directory(project.folderPath).absolute.uri;
    final file = folder.resolve(service.file.replaceAll(r'\', '/'));
    if (!file.path.startsWith(folder.path)) {
      throw PopolingException('compose 파일이 프로젝트 폴더 밖에 있어요: ${service.file}');
    }
    return file.toFilePath();
  }

  static void _rejectProcess(ServiceConfig service) {
    if (service is ProcessService) {
      throw ArgumentError.value(service.id, 'service', 'process 항목은 ItemLauncher 가 아니라 runner 가 다뤄요');
    }
  }
}

/// 항목 하나에 대한 `docker compose -p popoling-<id> -f <file>` 명령.
class _Compose {
  _Compose(this._docker, this.project, this.service, this.file, {String? override})
      : base = ['compose', '-p', '${DockerItemLauncher.projectPrefix}${project.id}', '-f', file, if (override != null) ...['-f', override]];

  final DockerCli _docker;
  final Project project;
  final ComposeService service;
  final List<String> base;

  /// compose 파일의 절대 경로.
  final String file;

  Future<List<String>>? _secrets;

  /// 출력에서 가릴 `.env` 값. 로그를 보거나 실패 안내를 만들 때만 읽고 한 번 저장해 둔다(시작·상태 확인마다 읽지 않는다).
  ///
  /// compose 는 **compose 파일이 있는 폴더**의 `.env` 를 읽고(프로젝트 맨 위가 아닐 수 있다), 서비스의 `env_file:` 도 읽는다.
  /// 그래서 맨 위 `.env`, compose 파일 폴더의 `.env`, `env_file:` 이 가리키는 파일의 값을 모두 가린다.
  Future<List<String>> secrets() => _secrets ??= _readSecrets();

  Future<List<String>> _readSecrets() async {
    final sep = Platform.pathSeparator;
    final files = <String>{'${project.folderPath}$sep.env', '${File(file).parent.path}$sep.env'};
    try {
      // `env_file:` 경로는 compose 가 절대 경로로 알려 준다. 못 읽으면(옛 Compose·설정 오류) 위 두 파일만 쓴다.
      final r = await _docker.run([...base, 'config', '--no-env-resolution', '--format', 'json'], workingDirectory: project.folderPath);
      if (r.exitCode == 0) files.addAll(envFilePaths('${r.stdout}').where(_insideProject));
    } on Exception {
      // 확인하지 못해도 가리기는 계속한다.
    }
    return {for (final f in files) ...readEnvValues(f)}.toList();
  }

  /// 프로젝트 폴더 안의 파일인가. 밖의 파일은 읽지 않는다(CLAUDE.md "작업 폴더는 프로젝트 하위").
  bool _insideProject(String path) {
    String norm(Uri u) => Platform.isWindows ? u.path.toLowerCase() : u.path;
    final root = norm(Directory(project.folderPath).absolute.uri.normalizePath());
    return norm(File(path).absolute.uri.normalizePath()).startsWith(root);
  }

  Future<ProcessResult> run(List<String> args, {required String action}) async {
    final r = await _docker.run([...base, ...args], workingDirectory: project.folderPath);
    if (r.exitCode != 0) {
      final lines = '${r.stderr}'.trim().split('\n');
      final tail = lines.length > DockerItemLauncher._outputLines ? lines.length - DockerItemLauncher._outputLines : 0;
      final secrets = await this.secrets();
      final output = maskSecrets(lines.skip(tail).join('\n'), secrets);
      // 시작(up)할 때만 이미지 빌드·받기 실패를 나눈다(기획서 v1.8 §8). 멈출 때 등은 그대로 둔다.
      if (args.first == 'up') {
        final f = classifyUpFailure('${r.stderr}');
        if (f.build) {
          throw ImageBuildException(
            exitCode: r.exitCode,
            output: output,
            errorLines: [for (final l in f.errorLines) maskSecrets(l, secrets)],
          );
        }
        if (f.pull) throw ImagePullException(exitCode: r.exitCode, output: output);
        throw ComposeCommandException(
            action: action, exitCode: r.exitCode, output: output, message: await _upFailureMessage('${r.stderr}', r.exitCode, action));
      }
      throw ComposeCommandException(action: action, exitCode: r.exitCode, output: output);
    }
    return r;
  }

  /// 빌드·받기가 아닌 `up` 실패의 안내. 포트 충돌이면 누가 쓰는지, 아니면 Docker 데몬의 오류 한 줄을 덧붙인다.
  /// 데몬 줄이 없으면(설정 오류 등) 출력은 옮기지 않고 확인할 곳만 알려 준다.
  Future<String> _upFailureMessage(String stderr, int exitCode, String action) async {
    final port = busyPort(stderr);
    if (port != null) return _busyPortMessage(port);
    final general = 'Compose 를 $action 못했어요 (종료 코드 $exitCode).';
    // 가린 뒤에 자른다. 먼저 자르면 잘린 `.env` 값이 가려지지 않고 남는다.
    if (stderr.trim().isEmpty) return general;
    final line = dockerErrorLine(maskSecrets(stderr, await secrets()));
    return line == null ? '$general\ncompose 파일 설정을 확인해 주세요.' : '$general\nDocker: $line';
  }

  /// 포트 [port] 를 쓰는 컨테이너를 Docker 에 묻는다. 아무것도 끄지 않는다. 안 보이거나 확인하지 못하면 null.
  /// 컨테이너가 안 보이면 Docker 밖의 프로그램이거나 그새 꺼진 것이라 누구라고 말할 수 없다.
  Future<({String name, String composeProject})?> _holderOf(int port) async {
    try {
      final r = await _docker.run(
          ['ps', '--filter', 'publish=$port', '--format', '{{.Names}}\t{{.Label "com.docker.compose.project"}}']);
      if (r.exitCode != 0) return null;
      final cols = '${r.stdout}'.trim().split('\n').first.split('\t');
      final name = cols.first.trim();
      return name.isEmpty ? null : (name: name, composeProject: cols.length > 1 ? cols[1].trim() : '');
    } on Exception {
      return null; // 확인하지 못해도 포트 충돌이라는 안내는 남긴다.
    }
  }

  /// 포트 충돌로 `up` 이 실패했을 때의 안내.
  Future<String> _busyPortMessage(int port) async {
    final holder = await _holderOf(port);
    if (holder == null) {
      return '$port 포트가 이미 쓰이고 있어 시작하지 못했어요. 그 포트를 쓰는 프로그램을 끄거나 compose 파일의 포트를 바꾼 뒤 다시 시작해 주세요.';
    }
    final (:name, :composeProject) = holder;
    if (composeProject == base[2]) {
      return "$port 포트를 이 프로젝트의 컨테이너 '$name'에서 쓰고 있어 시작하지 못했어요. compose 파일에서 포트가 겹치지 않는지 확인해 주세요.";
    }
    if (composeProject.startsWith(DockerItemLauncher.projectPrefix)) {
      final other = composeProject.substring(DockerItemLauncher.projectPrefix.length);
      return "$port 포트를 포폴링의 다른 프로젝트 '$other'에서 쓰고 있어 시작하지 못했어요. 그 프로젝트에서 중지한 뒤 다시 시작해 주세요.";
    }
    return "$port 포트를 Docker 컨테이너 '$name'에서 쓰고 있어 시작하지 못했어요. 그 컨테이너를 끄거나 compose 파일의 포트를 바꾼 뒤 다시 시작해 주세요.";
  }

  /// 시작했는데 열려야 할 포트가 안 열린 [serviceName] 컨테이너를 멈췄다고 알리는 안내.
  Future<String> _portClosedMessage(String serviceName, int port) async {
    final head = '$serviceName 서비스가 $port 포트를 열지 못했어요.';
    const tail = '(컨테이너는 멈춰 뒀어요. 데이터는 남아 있어요.)';
    final holder = await _holderOf(port);
    if (holder == null) {
      return '$head 그 포트를 쓰는 프로그램을 끄거나 compose 파일의 포트를 바꿔 포트를 비운 뒤 다시 시작해 주세요. $tail';
    }
    final (:name, :composeProject) = holder;
    if (composeProject == base[2]) {
      return "$head 그 포트를 이 프로젝트의 컨테이너 '$name'에서 쓰고 있어요. compose 파일에서 포트가 겹치지 않는지 확인해 주세요. $tail";
    }
    if (composeProject.startsWith(DockerItemLauncher.projectPrefix)) {
      final other = composeProject.substring(DockerItemLauncher.projectPrefix.length);
      return "$head 그 포트를 포폴링의 다른 프로젝트 '$other'에서 쓰고 있어요. 그 프로젝트에서 중지해 포트를 비운 뒤 다시 시작해 주세요. $tail";
    }
    return "$head 그 포트를 Docker 컨테이너 '$name'에서 쓰고 있어요. 그 컨테이너를 끄거나 compose 파일의 포트를 바꿔 포트를 비운 뒤 다시 시작해 주세요. $tail";
  }

  /// 시작한 뒤, compose 파일이 PC 에 열라고 한 포트가 안 열린 실행 중 서비스 → 그 포트들.
  /// 이 항목의 서비스와 그것이 기다리는 서비스만 본다(그 사이 다른 항목이 켜지는 중일 수 있어서).
  /// 확인하지 못하면 빈 맵: 확인이 안 된다고 시작을 실패로 만들지 않는다.
  Future<Map<String, List<int>>> unopenedPorts() async {
    try {
      final config = '${(await run(['config', '--format', 'json'], action: '읽지')).stdout}';
      final wanted = wantedHostPorts(config);
      if (wanted.isEmpty) return const {};
      final scope = withDependencies(config, service.services);
      final ps = await run(['ps', '--all', '--format', 'json'], action: '확인하지');
      final closed = <String, List<int>>{};
      for (final c in parseComposePs('${ps.stdout}')) {
        if (c.state != ContainerState.running || !scope.contains(c.service)) continue;
        final lost = [for (final p in wanted[c.service] ?? const <int>{}) if (!c.ports.contains(p)) p];
        if (lost.isNotEmpty) closed[c.service] = (lost..sort());
      }
      return closed;
    } on Exception {
      return const {};
    }
  }

  /// 밖에서(`popoling-` 이 아닌 compose 프로젝트로) 같은 compose 파일을 켠 컨테이너 중 포트가 다 열린 것(#265).
  /// [whole] 은 이 항목의 서비스가 모두 있을 때만 채운다. [blocking] 은 이 항목과 그것이 기다리는 서비스 중 밖에서
  /// 포트를 잡고 있는 것의 이름. 확인하지 못하면 둘 다 비워, 지금처럼 `up` 이 알려 주게 한다.
  Future<({List<ContainerStatus> whole, List<String> blocking})> outside() async {
    const none = (whole: <ContainerStatus>[], blocking: <String>[]);
    try {
      final r = await _docker.run([
        'ps',
        '--filter', 'label=com.docker.compose.project.config_files',
        '--format',
        '{{.Label "com.docker.compose.project"}}\t{{.Label "com.docker.compose.service"}}\t'
            '{{.Label "com.docker.compose.project.config_files"}}\t{{.Ports}}\t{{.Names}}\t{{.State}}\t{{.Status}}',
      ]);
      if (r.exitCode != 0) return none;
      final rows = parseOutsidePs('${r.stdout}', base[4], DockerItemLauncher.projectPrefix);
      if (rows.isEmpty) return none;
      final config = '${(await run(['config', '--format', 'json'], action: '읽지')).stdout}';
      final wanted = wantedHostPorts(config);
      final up = {
        for (final row in rows)
          if ((wanted[row.service] ?? const <int>{}).every(row.ports.contains)) row.service: row,
      };
      final names = service.services.isNotEmpty ? service.services : await fileServices();
      if (names.isNotEmpty && names.every(up.containsKey)) return (whole: [for (final n in names) up[n]!], blocking: <String>[]);
      final blocking = [
        for (final n in withDependencies(config, service.services))
          if (up.containsKey(n) && (wanted[n]?.isNotEmpty ?? false)) n,
      ];
      return (whole: <ContainerStatus>[], blocking: blocking);
    } on Exception {
      return none;
    }
  }

  /// compose 파일에 정의된 서비스 이름. 항목이 `services` 를 비워 파일 전체를 쓸 때 멈출 대상을 알아낸다.
  Future<List<String>> fileServices() async {
    final r = await run(['config', '--services'], action: '읽지');
    return [for (final s in '${r.stdout}'.split('\n')) if (s.trim().isNotEmpty) s.trim()];
  }
}

/// 원격 연결이 안 될 때 카드에 보여 줄 쉬운 문장. 확인 기능이 준 짧은 이유는 괄호 안에 그대로 남긴다(근거).
///
/// 원격 서버는 포폴링이 고칠 수 없으니, 사용자가 먼저 확인할 것을 알려 준다(기획서 §6 원격 연결 안 됨).
String remoteFailureReason(String? reason) {
  final r = reason?.trim() ?? '';
  if (r == '연결 거부') return '원격 서버가 연결을 받지 않아요(연결 거부). 서버가 켜져 있는지, 주소와 포트가 맞는지 확인해 주세요.';
  if (r == '주소를 찾을 수 없음') return '원격 서버 주소를 찾을 수 없어요. 주소가 맞는지, 인터넷에 연결돼 있는지 확인해 주세요.';
  if (r.startsWith('응답 없음')) return '원격 서버가 답하지 않아요($r). 서버가 켜져 있는지, 인터넷·VPN 연결을 확인해 주세요.';
  if (r.startsWith('기대 ')) return '원격 서버가 예상과 다른 응답을 보냈어요($r). 서버 상태를 확인해 주세요.';
  if (r.isEmpty) return '원격 서버에 연결하지 못했어요. 서버가 켜져 있는지, 인터넷에 연결돼 있는지 확인해 주세요.';
  return '원격 서버에 연결하지 못했어요($r). 서버가 켜져 있는지, 인터넷에 연결돼 있는지 확인해 주세요.';
}

// 이름 있는 매개변수는 _ 로 시작할 수 없어서 생성자에서 옮겨 담는다.
// ignore_for_file: prefer_initializing_formals

import 'dart:io';

import 'package:popoling_core/contracts.dart';

import 'qa_history_store.dart';

/// 기본 QA(FR-10)의 진짜 구현.
///
/// popoling.yaml 의 checks 를 차례대로 검사한다. url 은 [HttpProbe.get], port 는 [PortProbe.connect] 로
/// 확인하고(직접 요청하지 않는다), 주소가 없으면 검사하지 않고 '설정 필요'로 둔다.
/// 검사할 때마다 [QaHistoryStore] 에 남겨 앱을 다시 켜도 이력이 있다.
///
/// `FakeQaRunner` 를 상속하지 않는다. 화면이 `qa is FakeQaRunner` 로 "샘플" 표시를 붙이기 때문이다.
class SystemQaRunner implements QaRunner {
  SystemQaRunner({
    required ProjectRepository Function() projects,
    required HttpProbe Function() http,
    required PortProbe Function() ports,
    required QaHistoryStore store,
    DateTime Function() now = DateTime.now,
  })  : _projects = projects,
        _http = http,
        _ports = ports,
        _store = store,
        _now = now;

  /// port 검사에서 기다리는 시간. `PortProbe.defaultTimeout`(2초)보다 길게 둔다.
  /// Windows 는 닫힌 포트에도 약 2초 다시 시도한 뒤에야 거부를 알려서, 2초면 '연결 거부'가 '응답 없음'으로 나온다.
  static const portTimeout = Duration(seconds: 3);

  /// [AppRegistry.read] 처럼 쓸 때 꺼낸다. 등록 중에는 아직 가짜일 수 있어서.
  final ProjectRepository Function() _projects;
  final HttpProbe Function() _http;
  final PortProbe Function() _ports;
  final QaHistoryStore _store;
  final DateTime Function() _now;

  @override
  Future<QaRun> runChecks(String projectId, {QaTrigger trigger = QaTrigger.manual}) async {
    final project = await _projects().getProject(projectId); // 없으면 ProjectNotFoundException
    final startedAt = _now();
    final checks = project.config?.checks ?? const <CheckConfig>[];
    // 한 줄로 하나씩 검사한다. 같은 서버에 한꺼번에 몰리지 않게, 결과 순서도 checks 그대로.
    final results = <QaResult>[for (final check in checks) await _check(check)];
    final run = QaRun(projectId: projectId, startedAt: startedAt, trigger: trigger, results: List.unmodifiable(results));
    try {
      await _store.add(run);
    } on FileSystemException {
      // 이력 파일이 잠겼거나(백신 등) 못 쓰면 이번 결과만 이력에 빠진다. 검사 결과는 그대로 돌려준다.
    }
    return run;
  }

  @override
  Future<List<QaRun>> history(String projectId) => _store.read(projectId);

  Future<QaResult> _check(CheckConfig check) async {
    final url = check.url;
    final port = check.port;
    if (url == null && port == null) {
      return QaResult(name: check.name, status: QaStatus.needsSetup, checkedAt: _now());
    }
    final target = url != null ? 'GET $url' : '${check.host ?? 'localhost'}:$port';
    final ProbeResult probe;
    try {
      probe = url != null
          ? await _http().get(url, expectStatus: check.expectStatus)
          : await _ports().connect(port!, host: check.host, timeout: portTimeout);
    } catch (_) {
      // 확인 기능은 예외 대신 실패 결과를 주기로 했지만(계약), 잘못된 포트 번호 등은 예외가 난다.
      // 하나 때문에 나머지 검사가 멈추지 않게 이 check 만 실패로 둔다.
      return QaResult(
        name: check.name,
        status: QaStatus.failed,
        checkedAt: _now(),
        target: target,
        failureReason: '검사하지 못했어요',
      );
    }
    return QaResult(
      name: check.name,
      status: probe.ok ? QaStatus.passed : QaStatus.failed,
      checkedAt: _now(),
      target: probe.target,
      statusCode: probe.statusCode,
      elapsed: probe.elapsed,
      failureReason: probe.ok ? null : probe.failureReason,
    );
  }
}

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_ai/src/code_check.dart';
import 'package:popoling_ai/src/project_scan_source.dart';
import 'package:popoling_core/contracts.dart';

/// 정해 둔 결과를 돌려주고, 몇 번 훑었는지 센다.
class _Scan implements ProjectScan {
  _Scan(this.report);

  final ScanReport report;
  var calls = 0;

  @override
  Future<ScanReport> scan(String projectId) async {
    calls++;
    return report;
  }
}

class _Broken implements ProjectScan {
  @override
  Future<ScanReport> scan(String projectId) async => throw StateError('폴더를 못 읽음');
}

final at = DateTime(2026, 11, 30);

Map<CheckCriterion, List<String>> texts(Map<CheckCriterion, List<AppFinding>> f) => {for (final e in f.entries) e.key: [for (final x in e.value) x.text]};
Map<CheckCriterion, List<CheckLevel>> levels(Map<CheckCriterion, List<AppFinding>> f) => {for (final e in f.entries) e.key: [for (final x in e.value) x.level]};

void main() {
  test('보낼 파일을 규칙 검사가 고른 순서 그대로 넘긴다', () async {
    final source = ProjectScanSource(_Scan(ScanReport(projectId: 'p', scannedAt: at, filesToSend: const [
      ScanFile(path: 'package.json', text: '{}', reason: ScanFileReason.config),
      ScanFile(path: 'src/main.js', text: 'start()', reason: ScanFileReason.entry),
    ])));
    final files = await source.filesToSend('p');
    expect([for (final f in files) f.path], ['package.json', 'src/main.js']);
    expect(files.last.text, 'start()');
  });

  test('기준별 "앱이 확인" 줄을 쉬운 문장으로 만든다', () async {
    final source = ProjectScanSource(_Scan(ScanReport(
      projectId: 'p',
      scannedAt: at,
      secretLines: const [SecretLine(path: 'a.js', line: 3), SecretLine(path: 'b.js', line: 9)],
      gitignoreHasEnv: true,
      longFiles: const ['src/big.js'],
      readmeHasRunSteps: true,
      testFileCount: 12,
    )));
    final f = texts(await source.appFindings('p'));
    expect(f[CheckCriterion.security], ['비밀값처럼 보이는 줄 2곳', '.gitignore에 .env 있음']);
    expect(f[CheckCriterion.memory], ['10MB 넘는 파일 없음'], reason: '12/09 600줄 넘는 파일은 세지 않는다');
    expect(f.keys, [CheckCriterion.security, CheckCriterion.memory, CheckCriterion.docs], reason: '앱이 세는 것이 있는 기준만');
    expect(f[CheckCriterion.docs], ['README 실행 방법 있음', '테스트 파일 12개', 'CI 설정 없음']);
  });

  test('12/09 앱이 세는 것이 있는 기준은 보안·메모리·성능·README·테스트뿐', () {
    expect([for (final c in CheckCriterion.values) if (c.appChecks) c], [CheckCriterion.security, CheckCriterion.memory, CheckCriterion.docs]);
  });

  test('12/08 줄마다 상태를 붙인다: 비밀값·추적 중인 .env 는 위험, 나머지 문제는 주의', () async {
    final bad = levels(await ProjectScanSource(_Scan(ScanReport(
      projectId: 'p',
      scannedAt: at,
      secretLines: const [SecretLine(path: 'a.js', line: 3)],
      trackedEnvFiles: const ['api/.env'],
      longFiles: const ['big.js'],
      largeFiles: const ['video.mp4'],
    ))).appFindings('p'));
    expect(bad[CheckCriterion.security], [CheckLevel.danger, CheckLevel.caution, CheckLevel.danger], reason: '비밀값 줄 · .gitignore 에 .env 없음 · 추적 중인 .env');
    expect(bad[CheckCriterion.memory], [CheckLevel.caution], reason: '10MB 넘는 파일(600줄 넘는 파일은 세지 않음)');
    expect(bad[CheckCriterion.docs], [CheckLevel.caution, CheckLevel.caution, CheckLevel.caution], reason: 'README 실행 방법·테스트·CI 없음');

    final good = levels(await ProjectScanSource(_Scan(ScanReport(
      projectId: 'p',
      scannedAt: at,
      gitignoreHasEnv: true,
      readmeHasRunSteps: true,
      testFileCount: 3,
      hasCi: true,
      truncated: true,
    ))).appFindings('p'));
    expect(good.values.expand((l) => l), everyElement(CheckLevel.good));
  });

  test('README·실행 정보·커밋은 아직 규칙 검사에 없어 빈 값', () async {
    final e = await ProjectScanSource(_Scan(ScanReport(projectId: 'p', scannedAt: at))).extras('p');
    expect(e.readme, isNull);
    expect(e.runInfo, isNull);
    expect(e.commits, isEmpty);
  });

  test('git 이 추적 중인 .env 가 있으면 알린다(#260)', () async {
    final source = ProjectScanSource(_Scan(ScanReport(projectId: 'p', scannedAt: at, trackedEnvFiles: const ['api/.env'])));
    final f = texts(await source.appFindings('p'));
    expect(f[CheckCriterion.security], contains('git에 올라가고 있는 .env 파일 1개'));
  });

  test('파일이 많아 중간에 멈췄으면 알린다', () async {
    final source = ProjectScanSource(_Scan(ScanReport(projectId: 'p', scannedAt: at, truncated: true)));
    final f = texts(await source.appFindings('p'));
    expect(f[CheckCriterion.memory], contains('파일이 많아 2만 개까지만 봤어요'));
  });

  test('같은 프로젝트는 한 번만 훑는다(줄 보여 주기와 보내기가 같은 결과를 쓴다)', () async {
    final scan = _Scan(ScanReport(projectId: 'p', scannedAt: at));
    final source = ProjectScanSource(scan);
    await source.appFindings('p');
    await source.filesToSend('p');
    await source.hiddenLines('p');
    expect(scan.calls, 1);
  });

  test('다시 검사하면 새로 훑는다', () async {
    final scan = _Scan(ScanReport(projectId: 'p', scannedAt: at));
    final source = ProjectScanSource(scan);
    await source.appFindings('p');
    source.forget('p');
    await source.appFindings('p');
    expect(scan.calls, 2);
  });

  test('규칙 검사가 실패해도 예외 대신 빈 결과', () async {
    final source = ProjectScanSource(_Broken());
    expect(await source.filesToSend('p'), isEmpty);
    expect(await source.appFindings('p'), isEmpty);
    expect(await source.hiddenLines('p'), isEmpty);
  });

  test('규칙 검사가 찾은 비밀값 줄 위치를 넘긴다', () async {
    final source = ProjectScanSource(_Scan(ScanReport(projectId: 'p', scannedAt: at, secretLines: const [SecretLine(path: 'a.js', line: 3)])));
    expect(await source.hiddenLines('p'), {'a.js:3'});
  });

  test('비밀값은 내 가리기 규칙과 규칙 검사 위치 중 하나라도 걸리면 가린다', () {
    final p = prepareCodeCheck(
      const [CodeCheckFile('a.js', 'const a = 1;\nconst token = loadIt();\nconst API_KEY = "sk-live-abcdefghijklmnop";')],
      const {},
      hideLines: const {'a.js:2'},
    );
    expect(p.hiddenAt, ['a.js:2', 'a.js:3']);
    expect(p.prompt, isNot(contains('loadIt')));
    expect(p.prompt, contains('1: const a = 1;'));
  });
}

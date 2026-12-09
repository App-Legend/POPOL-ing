import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_ai/src/failure_guide.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/ui.dart';

const web = ItemRef(projectId: 'my-team-project', serviceId: 'web');
const owner = ItemRef(projectId: 'shop-clone', serviceId: 'web');

ItemResult failed(FailureCause cause) => ItemResult(item: web, outcome: ItemOutcome.failed, reason: '시작하지 못했어요.', cause: cause);

List<String> labels(FailureGuide g) => [for (final (_, label) in g.actions) label];

/// 부른 순서만 남기는 실행기.
class RecordingRunner implements Orchestrator {
  final calls = <String>[];

  @override
  Stream<RunEvent> get events => const Stream.empty();

  @override
  ItemState stateOf(ItemRef item) => ItemState.stopped;

  @override
  FailureCause? causeOf(ItemRef item) => null;

  @override
  Future<RunSummary> runAll(String projectId) => throw UnimplementedError();

  @override
  Future<RunSummary> stopAll(String projectId) => throw UnimplementedError();

  @override
  Future<ItemResult> start(ItemRef item) async {
    calls.add('start ${item.projectId}/${item.serviceId}');
    return ItemResult(item: item, outcome: ItemOutcome.ok);
  }

  @override
  Future<ItemResult> stop(ItemRef item) async {
    calls.add('stop ${item.projectId}/${item.serviceId}');
    return ItemResult(item: item, outcome: ItemOutcome.ok);
  }

  @override
  Future<RunSummary?> lastRun(String projectId) async => null;
}

Finder btn(String label) => find.ancestor(of: find.text(label), matching: find.byType(Btn));

Future<String?> show(WidgetTester tester, FailureCause cause, RecordingRunner runner, {Future<ItemResult> Function(ItemRef item)? rebuild}) async {
  String? opened;
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: buildTheme(),
    onGenerateRoute: (s) {
      opened = '${s.name} ${s.arguments}';
      return MaterialPageRoute(builder: (_) => const Text('열림'));
    },
    home: Scaffold(body: SingleChildScrollView(child: FailureGuideCard(item: failed(cause), runner: runner, rebuild: rebuild))),
  ));
  await tester.pumpAndSettle();
  return opened;
}

void main() {
  group('failureGuide (기획서 §8)', () {
    test('포트를 내 다른 항목이 쓰면 그 항목 중지하고 시작·그 프로젝트로 이동', () {
      final g = failureGuide(failed(const PortBusy(PortInUse(5173, pid: 4242, processName: 'node'), owner: owner)));
      expect(g.what, '5173 포트를 shop-clone / web 항목이 쓰고 있어서 web 항목을 시작하지 않았어요.');
      expect(labels(g), ['shop-clone / web 중지하고 web 시작', 'shop-clone으로 이동']);
    });

    test('포트를 외부 프로그램이 쓰면 이름·PID 와 [종료하고 시작]', () {
      final g = failureGuide(failed(const PortBusy(PortInUse(5173, pid: 4242, processName: 'node'))));
      expect(g.evidence, contains('포트 주인: node (PID 4242), 포폴링이 띄우지 않은 프로그램'));
      expect(labels(g), ['node (PID 4242) 종료하고 web 시작', '다시 시도']);
    });

    test('외부 프로그램의 PID 를 모르면 끄는 버튼이 없다', () {
      final g = failureGuide(failed(const PortBusy(PortInUse(5173))));
      expect(labels(g), ['다시 시도']);
    });

    test('도구 없음은 필요한 도구를 근거로', () {
      final g = failureGuide(failed(const ToolMissing('java')));
      expect(g.what, 'java 명령을 찾지 못해 web 항목을 시작하지 못했어요.');
      expect(g.tryThis, isNot(contains('PATH')), reason: '#56 설명 없는 전문용어를 쓰지 않는다');
      expect(g.evidence.first, '필요한 도구: java');
    });

    test('.env 없음은 경로만 보이고 값은 없다', () {
      final g = failureGuide(failed(const EnvFileMissing('api/.env')));
      expect(g.what, 'api/.env 파일이 없어 web 항목을 시작하지 못했어요.');
      expect(g.tryThis, contains('값'));
    });

    test('준비 시간 초과는 [끄기]', () {
      final g = failureGuide(failed(const ReadyTimeout(Duration(seconds: 60))));
      expect(g.what, 'web 항목이 60초 안에 준비되지 않았어요. 프로그램은 아직 켜져 있어요.');
      expect(labels(g), ['끄기']);
    });

    test('#278 flutter run 이 기기가 여러 개라 끝나면 -d 와 기기 이름을 더하라고 안내한다(로그의 기기 이름을 예로)', () {
      final g = failureGuide(failed(const CommandFailed(exitCode: 1, evidence: [
        "More than one device connected; please specify a device with the '-d <deviceId>' flag, or use '-d all' to act on all devices.",
        'Windows (desktop) • windows • windows-x64    • Microsoft Windows [Version 10.0.26200]',
        'Chrome (web)      • chrome  • web-javascript • Google Chrome 142.0',
        'Edge (web)        • edge    • web-javascript • Microsoft Edge 142.0',
      ])));
      expect(g.what, '실행할 기기가 여러 개라 web 항목을 어느 기기로 켤지 몰라서 끝났어요.');
      expect(g.tryThis, '설정 탭에서 명령 뒤에 -d 와 기기 이름(예: windows, chrome, edge)을 한 칸씩 띄워 더한 뒤 [다시 켜기]를 눌러 주세요.');
      expect(g.evidence, hasLength(4), reason: '로그 줄은 그대로 근거로');
      expect(labels(g), ['다시 켜기']);
    });

    test('#278 기기 이름 줄이 근거에 없으면 흔한 예(chrome, windows)를 든다', () {
      final g = failureGuide(failed(const CommandFailed(evidence: ['More than one device connected; please specify a device with the \'-d <deviceId>\' flag.'])));
      expect(g.tryThis, contains('(예: chrome, windows)'));
    });

    test('기기 여러 개가 아닌 명령 실패는 원래 안내 그대로', () {
      final g = failureGuide(failed(const CommandFailed(exitCode: 1, evidence: ['npm ERR! missing script: dev'])));
      expect(g.what, 'web 명령이 준비되기 전에 끝났어요 (종료 코드 1).');
      expect(g.tryThis, contains('설정 탭에서 명령과 폴더가 맞는지'));
    });

    test('실행 중 멈춤은 종료 코드와 [다시 켜기]', () {
      final g = failureGuide(failed(const Crashed(exitCode: 137, evidence: ['Killed'])));
      expect(g.what, 'web 항목이 실행 중에 멈췄어요 (종료 코드 137).');
      expect(g.evidence, contains('Killed'));
      expect(labels(g), ['다시 켜기']);
    });

    test('#180 이미지 빌드 실패는 빌드 로그 오류 줄을 근거로, [다시 빌드하고 시작]', () {
      final g = failureGuide(failed(const ImageBuildFailed(evidence: ['ERROR: failed to solve: npm ci exited 1'])));
      expect(g.what, 'web 이미지를 만들지 못했어요.');
      expect(g.evidence, ['빌드 로그 오류 줄:', 'ERROR: failed to solve: npm ci exited 1']);
      expect(g.tryThis, contains('[다시 빌드하고 시작]'));
      expect(labels(g), ['다시 빌드하고 시작']);
    });

    test('#180 빌드 오류 줄을 못 찾았으면 근거 없이 로그 칸을 보라고 한다', () {
      final g = failureGuide(failed(const ImageBuildFailed()));
      expect(g.evidence, isEmpty);
      expect(g.tryThis, contains('로그'));
    });

    test('#180 이미지 받기 실패는 인터넷·이미지 이름 안내와 [다시 시작], 설치 버튼 없음', () {
      final g = failureGuide(failed(const ImagePullFailed()));
      expect(g.what, 'web 이미지를 받지 못했어요.');
      expect(g.tryThis, startsWith('인터넷 연결이나 이미지 이름을 확인해 주세요.'));
      expect(labels(g), ['다시 시작']);
    });

    test('근거 로그의 비밀값은 다시 한 번 가린다', () {
      final g = failureGuide(failed(const CommandFailed(exitCode: 1, evidence: ['API_KEY=sk-live-abcdefghijklmnop'])));
      expect(g.evidence.join('\n'), isNot(contains('sk-live-abcdefghijklmnop')));
    });
  });

  group('FailureGuideCard', () {
    testWidgets('.env 없음·도구 없음은 [환경 점검 탭 열기]로 같은 화면의 환경 점검 탭을 연다', (tester) async {
      for (final cause in const [EnvFileMissing('api/.env'), ToolMissing('java')]) {
        final opened = <String>[];
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MaterialApp(
          theme: buildTheme(),
          home: Scaffold(
            body: ProjectTabOpener(
              open: opened.add,
              child: SingleChildScrollView(child: FailureGuideCard(item: failed(cause), runner: RecordingRunner())),
            ),
          ),
        ));
        await tester.tap(btn('환경 점검 탭 열기'));
        await tester.pumpAndSettle();
        expect(opened, ['env'], reason: '$cause');
      }
    });

    testWidgets('탭을 열 수 없는 곳이면 [환경 점검 탭 열기]를 두지 않는다', (tester) async {
      await show(tester, const EnvFileMissing('api/.env'), RecordingRunner());
      expect(btn('환경 점검 탭 열기'), findsNothing);
      expect(find.textContaining('[예시 파일 복사해서 만들기]'), findsOneWidget);
    });

    testWidgets('API 키 없이도 무슨 일·근거·이렇게 해 보세요가 보인다', (tester) async {
      await show(tester, const ToolMissing('java'), RecordingRunner());
      expect(find.text('java 명령을 찾지 못해 web 항목을 시작하지 못했어요.'), findsOneWidget);
      expect(find.text('근거'), findsOneWidget);
      expect(find.text('이렇게 해 보세요'), findsOneWidget);
    });

    testWidgets('[종료하고 시작]은 확인 창을 거쳐 외부 프로그램을 끄고 시작한다', (tester) async {
      final runner = RecordingRunner();
      final ports = FakePortProbe(inUse: [const PortInUse(5173, pid: 4242, processName: 'node')]);
      const cause = PortBusy(PortInUse(5173, pid: 4242, processName: 'node'));
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(),
        home: Scaffold(body: SingleChildScrollView(child: FailureGuideCard(item: failed(cause), runner: runner, ports: ports))),
      ));
      await tester.tap(btn('node (PID 4242) 종료하고 web 시작'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('취소'));
      await tester.pumpAndSettle();
      expect(ports.ended, isEmpty);
      expect(runner.calls, isEmpty);
      await tester.tap(btn('node (PID 4242) 종료하고 web 시작'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '종료'));
      await tester.pumpAndSettle();
      expect(ports.ended, [(4242, false)]);
      expect(runner.calls, ['start my-team-project/web']);
    });

    testWidgets('끄는 곳(ports)이 없으면 [종료하고 시작]을 숨긴다', (tester) async {
      await show(tester, const PortBusy(PortInUse(5173, pid: 4242, processName: 'node')), RecordingRunner());
      expect(find.textContaining('종료하고'), findsNothing);
      expect(btn('다시 시도'), findsOneWidget);
    });

    testWidgets('[중지하고 시작]은 확인 창(기본 취소)을 거쳐 내 항목만 멈추고 시작한다', (tester) async {
      final runner = RecordingRunner();
      await show(tester, const PortBusy(PortInUse(5173), owner: owner), runner);
      await tester.tap(btn('shop-clone / web 중지하고 web 시작'));
      await tester.pumpAndSettle();
      expect(find.text('다른 프로젝트의 shop-clone / web을 중지할까요?'), findsOneWidget);
      await tester.tap(find.text('취소'));
      await tester.pumpAndSettle();
      expect(runner.calls, isEmpty);

      await tester.tap(btn('shop-clone / web 중지하고 web 시작'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('중지'));
      await tester.pumpAndSettle();
      expect(runner.calls, ['stop shop-clone/web', 'start my-team-project/web']);
    });

    testWidgets('[○○으로 이동]은 그 프로젝트 화면을 연다', (tester) async {
      final runner = RecordingRunner();
      String? opened;
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(),
        onGenerateRoute: (s) {
          opened = '${s.name} ${s.arguments}';
          return MaterialPageRoute(builder: (_) => const Text('열림'));
        },
        home: Scaffold(body: FailureGuideCard(item: failed(const PortBusy(PortInUse(5173), owner: owner)), runner: runner)),
      ));
      await tester.pumpAndSettle();
      await tester.tap(btn('shop-clone으로 이동'));
      await tester.pumpAndSettle();
      expect(opened, '/dashboard shop-clone');
    });

    testWidgets('#180 [다시 빌드하고 시작]은 이미지를 다시 만들어 그 항목을 시작한다', (tester) async {
      final runner = RecordingRunner();
      final rebuilt = <ItemRef>[];
      await show(tester, const ImageBuildFailed(evidence: ['ERROR: x']), runner, rebuild: (item) async {
        rebuilt.add(item);
        return ItemResult(item: item, outcome: ItemOutcome.ok);
      });
      expect(find.text('ERROR: x'), findsOneWidget);
      await tester.tap(btn('다시 빌드하고 시작'));
      await tester.pumpAndSettle();
      expect(rebuilt, [web]);
      expect(runner.calls, isEmpty, reason: '그냥 시작이 아니라 다시 빌드');
    });

    testWidgets('#180 다시 빌드할 곳이 없으면 버튼을 두지 않는다', (tester) async {
      await show(tester, const ImageBuildFailed(evidence: ['ERROR: x']), RecordingRunner());
      expect(btn('다시 빌드하고 시작'), findsNothing);
      expect(find.text('ERROR: x'), findsOneWidget, reason: '근거는 그대로 보인다');
    });

    testWidgets('[다시 켜기]는 그 항목만 시작한다', (tester) async {
      final runner = RecordingRunner();
      await show(tester, const Crashed(exitCode: 1), runner);
      await tester.tap(btn('다시 켜기'));
      await tester.pumpAndSettle();
      expect(runner.calls, ['start my-team-project/web']);
    });
  });
}

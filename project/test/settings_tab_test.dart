import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_project/src/screens/settings_tab.dart';

void main() {
  Future<void> pump(WidgetTester tester, String id, {ProjectRepository? repo}) async {
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: SettingsTab(projectId: id, projects: repo ?? FakeProjectRepository.withSamples()))),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('shows service command', (tester) async {
    await pump(tester, 'my-team-project');
    expect(find.text('./gradlew bootRun'), findsOneWidget);
    expect(find.text('2 · db 다음'), findsOneWidget);
    expect(find.text('동아리 행사 예약 웹서비스 (2025 캡스톤)'), findsOneWidget);
  });

  testWidgets('Docker 항목은 유형을 Docker 로, 포트를 함께 보여 준다', (tester) async {
    final repo = FakeProjectRepository.withSamples();
    final p = await repo.getProject('my-team-project');
    await repo.updateProject(p.copyWith(
      config: p.config!.copyWith(services: [const ComposeService(id: 'db', file: './docker-compose.yml', services: ['mysql'], ports: [3306])]),
    ));
    await pump(tester, 'my-team-project', repo: repo);
    expect(find.text('Compose'), findsNothing);
    expect(find.text('3306'), findsOneWidget);
  });

  testWidgets('실행 항목은 아직 고칠 수 없다', (tester) async {
    await pump(tester, 'my-team-project');
    expect(find.text('항목 추가'), findsNothing);
  });

  testWidgets('메모를 고치고 [저장]을 누르면 저장소에 저장된다', (tester) async {
    final repo = FakeProjectRepository.withSamples();
    await pump(tester, 'my-team-project', repo: repo);
    await tester.enterText(find.byKey(const ValueKey('settings-memo')), '새 메모');
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect((await repo.getProject('my-team-project')).about.memo, '새 메모');
    expect((await repo.getProject('my-team-project')).about.summary, '동아리 행사 예약 웹서비스 (2025 캡스톤)', reason: '다른 소개 값은 그대로');
  });

  testWidgets('이름·한 줄 설명을 고쳐 저장한다. 이름을 비우면 원래 이름을 둔다', (tester) async {
    final repo = FakeProjectRepository.withSamples();
    final before = await repo.getProject('my-team-project');
    await pump(tester, 'my-team-project', repo: repo);
    await tester.enterText(find.byKey(const ValueKey('settings-name')), '행사 예약');
    await tester.enterText(find.byKey(const ValueKey('settings-summary')), '새 설명');
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    var p = await repo.getProject('my-team-project');
    expect((p.name, p.about.summary, p.folderPath), ('행사 예약', '새 설명', before.folderPath));
    await tester.enterText(find.byKey(const ValueKey('settings-name')), '  ');
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    p = await repo.getProject('my-team-project');
    expect(p.name, '행사 예약');
  });

  testWidgets('env file name only', (tester) async {
    await pump(tester, 'my-team-project');
    await tester.tap(find.text('api'));
    await tester.pumpAndSettle();
    expect(find.text('./backend/.env'), findsOneWidget);
    expect(find.text('./backend'), findsOneWidget);
  });

  testWidgets('no config', (tester) async {
    final repo = FakeProjectRepository(projects: [
      Project(id: 'empty', name: 'empty', folderPath: '/projects/empty', registeredAt: DateTime(2026)),
    ]);
    await pump(tester, 'empty', repo: repo);
    expect(find.text('실행 방법이 아직 없어요'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('앱 밖에서 설정이 바뀌면 알리고, [다시 불러오기]를 누르면 새 값을 보여 준다 (FR-13)', (tester) async {
    final repo = FakeProjectRepository.withSamples();
    final sync = _FakeSync(repo);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: SettingsTab(projectId: 'my-team-project', projects: repo, sync: sync))),
    ));
    await tester.pumpAndSettle();
    expect(find.text('다시 불러오기'), findsNothing);

    final p = await repo.getProject('my-team-project');
    final fresh = p.copyWith(config: p.config!.copyWith(about: const About(summary: '밖에서 고친 설명')));
    sync.changes.add(fresh);
    await tester.pumpAndSettle();
    expect(find.textContaining('앱 밖에서 popoling.yaml 이 바뀌었어요'), findsOneWidget);
    expect(find.text('밖에서 고친 설명'), findsNothing, reason: '누르기 전에는 예전 값');

    sync.next = fresh;
    await tester.tap(find.text('다시 불러오기'));
    await tester.pumpAndSettle();
    expect(find.text('밖에서 고친 설명'), findsOneWidget);
    expect(find.text('다시 불러오기'), findsNothing);
    await sync.changes.close();
  });

  testWidgets('issues', (tester) async {
    final repo = FakeProjectRepository(projects: [
      Project(
        id: 'bad',
        name: 'bad',
        folderPath: '/projects/bad',
        registeredAt: DateTime(2026),
        configIssues: const [ConfigIssue(path: 'services[1].dependsOn', message: 'api와 web이 서로를 먼저 시작하라고 되어 있어요.', line: 9)],
      ),
    ]);
    await pump(tester, 'bad', repo: repo);
    expect(find.text('설정 파일에 고칠 곳이 1개 있어요'), findsOneWidget);
    expect(find.text('9번째 줄: api와 web이 서로를 먼저 시작하라고 되어 있어요.'), findsOneWidget);
    expect(find.text('저장'), findsNothing, reason: '읽지 못한 설정 위에 저장하면 원래 내용이 지워진다');
  });

  testWidgets('명령 확인과 설정 오류가 함께 있으면 둘 다 보여 준다 (#120)', (tester) async {
    final repo = FakeProjectRepository(projects: [
      Project(
        id: 'both',
        name: 'both',
        folderPath: '/projects/both',
        registeredAt: DateTime(2026),
        config: ProjectConfig(services: [ProcessService(id: 'api', command: const ['npm', 'start'])]),
        configIssues: const [
          ConfigIssue.unconfirmedCommands,
          ConfigIssue(path: 'services[0].ports', message: '포트 번호가 잘못됐어요.', line: 5),
        ],
      ),
    ]);
    await pump(tester, 'both', repo: repo);
    expect(find.textContaining('명령을 확인'), findsOneWidget);
    expect(find.text('설정 파일에 고칠 곳이 1개 있어요'), findsOneWidget);
    expect(find.text('5번째 줄: 포트 번호가 잘못됐어요.'), findsOneWidget);
  });

  testWidgets('unconfirmedCommands만 있으면 오류 상자는 안 보인다 (#120)', (tester) async {
    final repo = FakeProjectRepository(projects: [
      Project(
        id: 'only-unconfirmed',
        name: 'only-unconfirmed',
        folderPath: '/projects/only-unconfirmed',
        registeredAt: DateTime(2026),
        config: ProjectConfig(services: [ProcessService(id: 'web', command: const ['python', '-m', 'http.server'])]),
        configIssues: const [ConfigIssue.unconfirmedCommands],
      ),
    ]);
    await pump(tester, 'only-unconfirmed', repo: repo);
    expect(find.textContaining('명령을 확인'), findsOneWidget);
    expect(find.textContaining('설정 파일에 고칠 곳이'), findsNothing);
    expect(find.textContaining('0개 있어요'), findsNothing);
  });

  testWidgets('명령 확인 창은 상세 요약을 보여 준다 (#93)', (tester) async {
    final repo = FakeProjectRepository(projects: [
      Project(
        id: 'with-envfile',
        name: 'with-envfile',
        folderPath: '/projects/with-envfile',
        registeredAt: DateTime(2026),
        config: ProjectConfig(services: [
          ProcessService(id: 'api', command: const ['npm', 'start'], cwd: './backend', envFile: './backend/.env'),
        ]),
        configIssues: const [ConfigIssue.unconfirmedCommands],
      ),
    ]);
    await pump(tester, 'with-envfile', repo: repo);
    expect(find.textContaining('[ api ]'), findsOneWidget);
    expect(find.textContaining('작업 폴더: ./backend'), findsOneWidget);
    expect(find.textContaining('비밀값 파일: ./backend/.env'), findsOneWidget);
  });
}

class _FakeSync implements ConfigFileSync {
  _FakeSync(this.repo);

  final FakeProjectRepository repo;
  final changes = StreamController<Project>();
  Project? next;

  @override
  Stream<Project> watchOutsideChanges(String id) => changes.stream;

  @override
  Future<Project> reloadConfig(String id) => repo.updateProject(next!);

  @override
  Future<Project> confirmCommands(Project seen) async => seen;
}

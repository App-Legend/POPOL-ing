import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_project/src/screens/settings_tab.dart';

/// popoling.yaml 위치(예: `services[1].cwd`)로 입력칸을 찾는다.
Finder field(String path) => find.byWidgetPredicate((w) => w is TextFormField && '${(w.key as ValueKey?)?.value}'.endsWith(':$path'));

/// 긴 화면에서 아래쪽 버튼도 누를 수 있게 스크롤해서 누른다.
Future<void> tapIt(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

Future<void> enter(WidgetTester tester, Finder f, String text) async {
  await tester.ensureVisible(f);
  await tester.enterText(f, text);
  await tester.pump();
}

void main() {
  Future<void> pump(WidgetTester tester, String id, {ProjectRepository? repo, Future<void> Function(String)? openFile, double width = 1280, bool shell = false, FileHistory? fileHistory}) async {
    tester.view.physicalSize = Size(width, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Widget tab = SettingsTab(projectId: id, projects: repo ?? FakeProjectRepository.withSamples(), openFile: openFile, fileHistory: fileHistory);
    if (shell) {
      // 실제 창에서는 왼쪽 메뉴 224 + AppPage 좌우 여백 64를 뺀 폭만 쓴다(본문 최대 1240)
      final content = (width - 288).clamp(0.0, 1240.0);
      tab = Align(alignment: Alignment.topLeft, child: SizedBox(width: content, child: tab));
    }
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: tab))));
    await tester.pumpAndSettle();
  }

  testWidgets('shows service command', (tester) async {
    await pump(tester, 'my-team-project');
    expect(find.text('./gradlew bootRun'), findsOneWidget);
    expect(find.text('2 · db 다음'), findsOneWidget);
    expect(find.text('동아리 행사 예약 웹서비스 (2025 캡스톤)'), findsOneWidget);
  });

  testWidgets('열기 함수가 없으면 [파일 열기]가 없고, 있으면 설정 파일 경로로 부른다 (#92)', (tester) async {
    await pump(tester, 'my-team-project');
    expect(find.text('파일 열기'), findsNothing);

    final opened = <String>[];
    await pump(tester, 'my-team-project', openFile: (path) async => opened.add(path));
    await tapIt(tester, find.text('파일 열기'));
    expect(opened, ['/projects/my-team-project/popoling.yaml']);
  });

  testWidgets('파일을 열지 못하면 안내를 보여 준다 (#92)', (tester) async {
    await pump(tester, 'my-team-project', openFile: (_) async => throw const FileSystemException('x'));
    await tapIt(tester, find.text('파일 열기'));
    expect(find.textContaining('파일을 열지 못했어요'), findsOneWidget);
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

  testWidgets('메모를 고치고 [저장]을 누르면 저장소에 저장된다', (tester) async {
    final repo = FakeProjectRepository.withSamples();
    await pump(tester, 'my-team-project', repo: repo);
    await enter(tester, field('about.memo'), '새 메모');
    await tapIt(tester, find.text('저장'));
    expect((await repo.getProject('my-team-project')).about.memo, '새 메모');
    expect((await repo.getProject('my-team-project')).about.summary, '동아리 행사 예약 웹서비스 (2025 캡스톤)', reason: '다른 소개 값은 그대로');
  });

  testWidgets('이름·한 줄 설명을 고쳐 저장한다. 이름을 비우면 원래 이름을 둔다', (tester) async {
    final repo = FakeProjectRepository.withSamples();
    final before = await repo.getProject('my-team-project');
    await pump(tester, 'my-team-project', repo: repo);
    await enter(tester, field('name'), '행사 예약');
    await enter(tester, field('about.summary'), '새 설명');
    await tapIt(tester, find.text('저장'));
    var p = await repo.getProject('my-team-project');
    expect((p.name, p.about.summary, p.folderPath), ('행사 예약', '새 설명', before.folderPath));
    await enter(tester, field('name'), '  ');
    await tapIt(tester, find.text('저장'));
    p = await repo.getProject('my-team-project');
    expect(p.name, '행사 예약');
  });

  testWidgets('env file name only', (tester) async {
    await pump(tester, 'my-team-project');
    await tapIt(tester, find.text('api'));
    expect(find.text('./backend/.env'), findsOneWidget);
    expect(find.text('./backend'), findsOneWidget);
  });

  testWidgets('no config', (tester) async {
    final repo = FakeProjectRepository(projects: [
      Project(id: 'empty', name: 'empty', folderPath: '/projects/empty', registeredAt: DateTime(2026)),
    ]);
    await pump(tester, 'empty', repo: repo);
    expect(find.textContaining('실행 방법이 아직 없어요'), findsOneWidget);
    expect(find.textContaining('[항목 추가]로 직접 적을 수 있어요'), findsOneWidget, reason: '빈 상태에서 다음 행동을 알려 준다 (#56)');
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
    await tapIt(tester, find.text('다시 불러오기'));
    expect(find.text('밖에서 고친 설명'), findsOneWidget);
    expect(find.text('다시 불러오기'), findsNothing);
    await sync.changes.close();
  });

  testWidgets('앱 밖에서 바뀐 채로는 저장하지 않고 안내한다 (#53)', (tester) async {
    final repo = FakeProjectRepository.withSamples();
    final sync = _FakeSync(repo);
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: SettingsTab(projectId: 'my-team-project', projects: repo, sync: sync))),
    ));
    await tester.pumpAndSettle();
    final p = await repo.getProject('my-team-project');
    sync.changes.add(p.copyWith(config: p.config!.copyWith(about: const About(summary: '밖에서 고친 설명'))));
    await tester.pumpAndSettle();

    await enter(tester, field('about.memo'), '덮어쓸 메모');
    await tapIt(tester, find.text('저장'));
    expect(find.textContaining('[다시 불러오기]를 누른 뒤'), findsOneWidget);
    expect((await repo.getProject('my-team-project')).config!.about.summary, p.config!.about.summary, reason: '저장하지 않았다');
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

  testWidgets('줄 번호가 없으면 설정 파일의 키 이름 대신 칸 이름으로 알려 준다 (#56)', (tester) async {
    final repo = FakeProjectRepository(projects: [
      Project(
        id: 'bad',
        name: 'bad',
        folderPath: '/projects/bad',
        registeredAt: DateTime(2026),
        configIssues: const [ConfigIssue(path: 'services[0].dependsOn', message: '먼저 시작할 항목으로 적은 db 항목이 없어요.')],
      ),
    ]);
    await pump(tester, 'bad', repo: repo);
    expect(find.text('1번째 항목 · 먼저 시작할 항목: 먼저 시작할 항목으로 적은 db 항목이 없어요.'), findsOneWidget);
    expect(find.textContaining('services[0]'), findsNothing, reason: '설정 파일의 키 이름은 화면에 내보내지 않는다');
  });

  testWidgets('명령을 단어마다 고치고 저장하면 그대로 저장된다 (#92)', (tester) async {
    final repo = FakeProjectRepository.withSamples();
    await pump(tester, 'my-team-project', repo: repo);
    await tapIt(tester, find.text('web'));
    await enter(tester, field('services[2].command[2]'), 'start');
    await enter(tester, field('services[2].ports'), '5173, 5174');
    await tapIt(tester, find.text('저장'));
    final web = (await repo.getProject('my-team-project')).config!.services[2] as ProcessService;
    expect(web.command, ['npm', 'run', 'start']);
    expect(web.ports, [5173, 5174]);
    final api = (await repo.getProject('my-team-project')).config!.services[1] as ProcessService;
    expect(api.env, {'SPRING_PROFILES_ACTIVE': 'local'}, reason: '화면에 칸이 없는 값도 지워지지 않는다');
  });

  testWidgets('잘못된 값이면 저장이 막히고 그 칸 옆에 이유가 보인다 (#92)', (tester) async {
    final repo = FakeProjectRepository.withSamples();
    await pump(tester, 'my-team-project', repo: repo);
    await tapIt(tester, find.text('web'));
    await enter(tester, field('services[2].ports'), '99999');
    await enter(tester, field('services[2].cwd'), '../밖');
    await tapIt(tester, find.text('저장'));
    final web = (await repo.getProject('my-team-project')).config!.services[2] as ProcessService;
    expect(web.ports, [5173], reason: '저장되지 않았다');
    final cwd = tester.widget<TextField>(find.descendant(of: field('services[2].cwd'), matching: find.byType(TextField)));
    expect(cwd.decoration!.errorText, contains('프로젝트 폴더 안의 상대 경로'));
    expect(find.textContaining('고칠 곳이'), findsWidgets);
  });

  testWidgets('빈 명령 칸은 저장하지 않는다 (#92)', (tester) async {
    final repo = FakeProjectRepository.withSamples();
    await pump(tester, 'my-team-project', repo: repo);
    await tapIt(tester, find.text('web'));
    await tapIt(tester, find.text('단어 추가'));
    await tapIt(tester, find.text('저장'));
    expect((await repo.getProject('my-team-project')).config!.services[2], isA<ProcessService>().having((s) => s.command, 'command', ['npm', 'run', 'dev']));
    expect(find.textContaining('빈 칸이에요'), findsWidgets);
  });

  testWidgets('항목을 추가하고 빼서 저장할 수 있다 (#92)', (tester) async {
    final repo = FakeProjectRepository.withSamples();
    await pump(tester, 'my-team-project', repo: repo);
    await tapIt(tester, find.text('항목 추가'));
    await enter(tester, field('services[4].id'), 'worker');
    await tapIt(tester, find.text('단어 추가'));
    await enter(tester, field('services[4].command[0]'), 'node');
    await tapIt(tester, find.text('저장'));
    var services = (await repo.getProject('my-team-project')).config!.services;
    expect(services.map((s) => s.id), ['db', 'api', 'web', 'storage', 'worker']);

    await tapIt(tester, find.text('worker'));
    await tapIt(tester, find.text('이 항목 빼기'));
    await tapIt(tester, find.text('저장'));
    services = (await repo.getProject('my-team-project')).config!.services;
    expect(services.map((s) => s.id), ['db', 'api', 'web', 'storage']);
  });

  testWidgets('필요한 도구를 고칠 수 있다 (#92)', (tester) async {
    final repo = FakeProjectRepository.withSamples();
    await pump(tester, 'my-team-project', repo: repo);
    await enter(tester, field('requires[0].version'), '>=22');
    await tapIt(tester, find.byType(Checkbox));
    await tapIt(tester, find.text('저장'));
    final reqs = (await repo.getProject('my-team-project')).config!.requires;
    expect(reqs.map((r) => r.toMap()), [
      {'cli': 'node', 'version': '>=22'},
      {'cli': 'java', 'version': '>=17'},
    ]);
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

  testWidgets('창 폭 960·1100·1280·1920에서 넘치지 않는다 (#227)', (tester) async {
    for (final w in [960.0, 1100.0, 1280.0, 1920.0]) {
      final repo = FakeProjectRepository.withSamples();
      await pump(tester, 'my-team-project', width: w, repo: repo, shell: true);
      expect(tester.takeException(), isNull, reason: '폭 $w 에서 넘침/레이아웃 오류');
      await tapIt(tester, find.text('web').last); // 항목 편집을 열어 안쪽도 확인
      expect(tester.takeException(), isNull, reason: '폭 $w 에서 항목 편집이 넘치지 않는다');
      await enter(tester, field('services[2].ports'), '99999');
      await tapIt(tester, find.text('저장'));
      expect(find.textContaining('1~65535 사이의 숫자로 적어 주세요'), findsWidgets, reason: '폭 $w 에서 검증 오류 표시');
      expect(tester.takeException(), isNull, reason: '폭 $w 에서 검증 오류 표시가 넘치지 않는다');
    }
  });

  testWidgets('넓은 창에서는 명령 칸이 늘어나 마지막 칸까지 오른쪽 끝을 쓴다 (#235 리뷰)', (tester) async {
    await pump(tester, 'my-team-project', width: 1920, shell: true);
    expect(tester.getRect(find.text('시작 순서')).right, greaterThan(1100), reason: '명령 칸이 고정 폭이면 오른쪽이 빈다');
  });

  testWidgets('좁은 창에서 머리줄과 내용 줄이 하나의 가로 스크롤에 같이 있다 (#235 리뷰)', (tester) async {
    await pump(tester, 'my-team-project', width: 800, shell: true); // 표 최소 폭 660보다 좁게 해 스크롤이 생기게 한다
    final scroll = find.byWidgetPredicate((w) => w is SingleChildScrollView && w.scrollDirection == Axis.horizontal);
    expect(scroll, findsOneWidget, reason: '줄마다 스크롤이 있으면 머리줄과 내용 줄이 따로 움직인다');
    expect(find.descendant(of: scroll, matching: find.text('시작 순서')), findsOneWidget, reason: '머리줄이 표 스크롤 안에 있어야 한다');
    expect(find.descendant(of: scroll, matching: find.text('./gradlew bootRun')), findsOneWidget, reason: '내용 줄이 같은 스크롤 안에 있어야 한다');

    await tester.ensureVisible(scroll);
    await tester.pumpAndSettle();
    final before = tester.getRect(find.text('./gradlew bootRun')).left;
    final headerBefore = tester.getRect(find.text('시작 순서')).left;
    await tester.drag(scroll, const Offset(-40, 0), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('시작 순서')).left, lessThan(headerBefore), reason: '실제로 스크롤됐는지 확인');
    expect(tester.getRect(find.text('./gradlew bootRun')).left - before, tester.getRect(find.text('시작 순서')).left - headerBefore,
        reason: '머리줄과 내용 줄이 같이 움직여야 한다');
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

  testWidgets('명령을 확인받아야 할 때 popoling.yaml 의 마지막 커밋을 보여 준다 (#93)', (tester) async {
    final repo = FakeProjectRepository(projects: [
      Project(
        id: 'unconfirmed',
        name: 'unconfirmed',
        folderPath: '/projects/unconfirmed',
        registeredAt: DateTime(2026),
        config: ProjectConfig(services: [ProcessService(id: 'web', command: const ['npm', 'run', 'dev'])]),
        configIssues: const [ConfigIssue.unconfirmedCommands],
      ),
    ]);
    final history = FakeFileHistory(repo, commits: {
      ('unconfirmed', 'popoling.yaml'): FileCommit(
        shortHash: '4d6153a',
        author: '김작가',
        // Git 이 주는 시간대가 붙은 값(%cI)을 DateTime.parse 로 읽으면 UTC 가 된다. 화면은 이 컴퓨터 시간대로 보여 줘야 한다
        committedAt: DateTime.parse('2026-12-03T08:00:00+09:00'),
        subject: '실행 방법 추가',
      ),
    });
    await pump(tester, 'unconfirmed', repo: repo, fileHistory: history);
    expect(find.textContaining('4d6153a · 실행 방법 추가 · 김작가'), findsOneWidget);
    expect(find.textContaining('커밋하지 않은 변경은 반영되지 않아요'), findsOneWidget, reason: '커밋과 지금 폴더의 내용이 다를 수 있음을 알려 준다 (#240 리뷰)');
    final local = DateTime.parse('2026-12-03T08:00:00+09:00').toLocal();
    expect(
      find.textContaining('${local.month}/${local.day} ${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}'),
      findsOneWidget,
      reason: '커밋 시각은 이 컴퓨터 시간대로 보여 줘야 한다',
    );
  });

  testWidgets('커밋을 못 읽어도 명령 확인은 그대로 할 수 있다 (#93)', (tester) async {
    final repo = FakeProjectRepository(projects: [
      Project(
        id: 'no-git',
        name: 'no-git',
        folderPath: '/projects/no-git',
        registeredAt: DateTime(2026),
        config: ProjectConfig(services: [ProcessService(id: 'web', command: const ['npm', 'run', 'dev'])]),
        configIssues: const [ConfigIssue.unconfirmedCommands],
      ),
    ]);
    await pump(tester, 'no-git', repo: repo, fileHistory: FakeFileHistory(repo)); // 커밋이 없는 폴더
    expect(find.textContaining('마지막으로 바꾼 커밋'), findsNothing);
    expect(find.text('확인하고 실행 허용'), findsOneWidget);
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

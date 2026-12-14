import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/ui.dart';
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
  Future<void> pump(WidgetTester tester, String id,
      {ProjectRepository? repo,
      Future<void> Function(String)? openFile,
      double width = 1280,
      bool shell = false,
      FileHistory? fileHistory,
      ProjectAnalyzer? analyzer,
      Future<String?> Function(String)? pickFolder}) async {
    tester.view.physicalSize = Size(width, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Widget tab = SettingsTab(
      projectId: id,
      projects: repo ?? FakeProjectRepository.withSamples(),
      openFile: openFile,
      fileHistory: fileHistory,
      analyzer: analyzer,
      pickFolder: pickFolder ?? (_) async => null,
    );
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

  testWidgets('열기 함수가 없으면 경로는 링크가 아니고, 있으면 경로 링크를 눌러 설정 파일을 연다 (#92)', (tester) async {
    await pump(tester, 'my-team-project');
    expect(find.byKey(const ValueKey('config-file-link')), findsNothing);
    expect(find.text('파일 열기'), findsNothing, reason: '버튼 대신 경로 링크로 연다');

    final opened = <String>[];
    await pump(tester, 'my-team-project', openFile: (path) async => opened.add(path));
    await tapIt(tester, find.byKey(const ValueKey('config-file-link')));
    expect(opened, ['/projects/my-team-project/popoling.yaml']);
  });

  testWidgets('파일을 열지 못하면 안내를 보여 준다 (#92)', (tester) async {
    await pump(tester, 'my-team-project', openFile: (_) async => throw const FileSystemException('x'));
    await tapIt(tester, find.byKey(const ValueKey('config-file-link')));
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

  testWidgets('메모 칸을 고쳐 저장하고, 손대지 않으면 파일의 메모는 그대로 남는다', (tester) async {
    final repo = FakeProjectRepository.withSamples();
    final memo = (await repo.getProject('my-team-project')).about.memo;
    await pump(tester, 'my-team-project', repo: repo);
    await enter(tester, field('about.memo'), '새 메모');
    await tapIt(tester, find.byKey(const ValueKey('save-about')));
    expect((await repo.getProject('my-team-project')).about.memo, '새 메모');
    // 다른 값만 고쳐 저장해도 손대지 않은 메모는 지우지 않는다
    await enter(tester, field('about.summary'), '새 설명');
    await tapIt(tester, find.byKey(const ValueKey('save-about')));
    expect((await repo.getProject('my-team-project')).about.memo, '새 메모', reason: '손대지 않은 메모는 그대로 둔다');
    expect(memo, isNotNull, reason: '가짜 저장소의 원래 메모는 있다');
  });

  testWidgets('프로젝트 명 30자·소개 120자까지, 글자 수를 0/30 처럼 보인다', (tester) async {
    await pump(tester, 'my-team-project');
    await enter(tester, field('name'), '가' * 40);
    expect(find.text('30/$nameMaxLength'), findsOneWidget);
    await enter(tester, field('about.summary'), '');
    expect(find.text('0/$summaryMaxLength'), findsOneWidget);
  });

  testWidgets('파일에 이미 넘친 이름·소개는 손대지 않으면 다른 값 저장을 막지 않는다', (tester) async {
    final repo = FakeProjectRepository.withSamples();
    final p = await repo.getProject('my-team-project');
    final long = await repo.updateProject(p.copyWith(name: '가' * 31, config: p.config!.copyWith(about: About(summary: '나' * 121))));
    await pump(tester, 'my-team-project', repo: repo);
    await enter(tester, field('about.links.repo'), 'https://github.com/x/y');
    await tapIt(tester, find.byKey(const ValueKey('save-about')));
    final after = await repo.getProject('my-team-project');
    expect(after.about.links['repo'], 'https://github.com/x/y', reason: '긴 이름·소개를 줄이기 전에도 다른 값은 저장한다');
    expect((after.name, after.about.summary), (long.name, long.about.summary));
  });

  testWidgets('기술 스택: 검색해서 고르고, 목록에 없으면 Enter 로 더하고, × 로 뺀다', (tester) async {
    final repo = FakeProjectRepository.withSamples();
    final before = (await repo.getProject('my-team-project')).about.stack;
    await pump(tester, 'my-team-project', repo: repo);
    final box = find.byWidgetPredicate((w) => w is Autocomplete<String>);
    final input = find.descendant(of: box, matching: find.byType(TextField));
    await enter(tester, input, 'kotl');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kotlin').last);
    await tester.pumpAndSettle();
    expect(tester.widget<Btn>(find.byKey(const ValueKey('stack-add'))).onPressed, isNull, reason: '칸이 비면 [직접 추가]를 누를 수 없다');
    await enter(tester, input, '나만의 기술');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).controller!.text, isEmpty, reason: '고르면 칸을 비운다');
    await enter(tester, input, '사내 프레임워크');
    await tapIt(tester, find.byKey(const ValueKey('stack-add')));
    await tapIt(tester, find.byTooltip('${before.first} 빼기'));
    await tapIt(tester, find.byKey(const ValueKey('save-about')));
    expect((await repo.getProject('my-team-project')).about.stack, [...before.skip(1), 'Kotlin', '나만의 기술', '사내 프레임워크']);
  });

  testWidgets('기술 스택: 이미 더한 기술은 목록에 "이미 추가됨"으로 보이고, 다시 적으면 안내한다', (tester) async {
    await pump(tester, 'my-team-project'); // 샘플은 Spring Boot·React·MySQL
    final input = find.descendant(of: find.byWidgetPredicate((w) => w is Autocomplete<String>), matching: find.byType(TextField));
    await enter(tester, input, 'rea');
    await tester.pumpAndSettle();
    expect(find.text('이미 추가됨'), findsOneWidget);
    await enter(tester, input, 'react'); // 이름을 다 적고 Enter 면 목록 맨 위(React Native)가 아니라 그 이름을 고른다
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('React 은(는) 이미 추가되어 있어요'), findsOneWidget);
  });

  testWidgets('패널마다 따로 저장·취소한다: 소개를 저장해도 실행 항목의 고치던 값은 저장되지 않는다', (tester) async {
    final repo = FakeProjectRepository.withSamples();
    await pump(tester, 'my-team-project', repo: repo);
    Btn btn(String key) => tester.widget<Btn>(find.byKey(ValueKey(key)));
    expect(btn('save-about').onPressed, isNull, reason: '고친 게 없으면 누를 수 없다');
    await tapIt(tester, find.text('web'));
    await enter(tester, field('services[2].ports'), '5174');
    await enter(tester, field('about.summary'), '새 설명');
    await tapIt(tester, find.byKey(const ValueKey('save-about')));
    var p = await repo.getProject('my-team-project');
    expect(p.about.summary, '새 설명');
    expect((p.config!.services[2] as ProcessService).ports, [5173], reason: '실행 항목은 그 패널의 [저장]을 눌러야 저장된다');
    expect(btn('save-services').onPressed, isNotNull, reason: '실행 항목의 고치던 값은 화면에 남아 있다');
    await tapIt(tester, find.byKey(const ValueKey('cancel-services')));
    expect(btn('save-services').onPressed, isNull, reason: '[취소]는 저장된 값으로 되돌린다');
    p = await repo.getProject('my-team-project');
    expect((p.config!.services[2] as ProcessService).ports, [5173]);
  });

  testWidgets('이름·한 줄 설명을 고쳐 저장한다. 이름을 비우면 원래 이름을 둔다', (tester) async {
    final repo = FakeProjectRepository.withSamples();
    final before = await repo.getProject('my-team-project');
    await pump(tester, 'my-team-project', repo: repo);
    await enter(tester, field('name'), '행사 예약');
    await enter(tester, field('about.summary'), '새 설명');
    await tapIt(tester, find.byKey(const ValueKey('save-about')));
    var p = await repo.getProject('my-team-project');
    expect((p.name, p.about.summary, p.folderPath), ('행사 예약', '새 설명', before.folderPath));
    await enter(tester, field('name'), '  ');
    await tapIt(tester, find.byKey(const ValueKey('save-about')));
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

    await enter(tester, field('about.summary'), '덮어쓸 설명');
    await tapIt(tester, find.byKey(const ValueKey('save-about')));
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
    await enter(tester, field('services[2].command'), 'npm run start');
    await enter(tester, field('services[2].ports'), '5173, 5174');
    await tapIt(tester, find.byKey(const ValueKey('save-services')));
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
    await tapIt(tester, find.byKey(const ValueKey('save-services')));
    final web = (await repo.getProject('my-team-project')).config!.services[2] as ProcessService;
    expect(web.ports, [5173], reason: '저장되지 않았다');
    final cwd = tester.widget<TextField>(find.descendant(of: field('services[2].cwd'), matching: find.byType(TextField)));
    expect(cwd.decoration!.errorText, contains('프로젝트 폴더 안의 상대 경로'));
    expect(find.textContaining('고칠 곳이'), findsWidgets);
  });

  testWidgets('명령을 비우면 저장하지 않는다 (#92)', (tester) async {
    final repo = FakeProjectRepository.withSamples();
    await pump(tester, 'my-team-project', repo: repo);
    await tapIt(tester, find.text('web'));
    await enter(tester, field('services[2].command'), '   ');
    await tapIt(tester, find.byKey(const ValueKey('save-services')));
    expect((await repo.getProject('my-team-project')).config!.services[2], isA<ProcessService>().having((s) => s.command, 'command', ['npm', 'run', 'dev']));
    expect(find.textContaining('고칠 곳이'), findsWidgets);
  });

  testWidgets('명령은 한 줄로 적고, 따옴표로 묶은 부분은 한 단어로 저장한다', (tester) async {
    final repo = FakeProjectRepository.withSamples();
    await pump(tester, 'my-team-project', repo: repo);
    await tapIt(tester, find.text('web'));
    expect(find.text('npm run dev'), findsWidgets, reason: '저장된 단어 목록을 한 줄로 보인다');
    await enter(tester, field('services[2].command'), 'node "My Project/server.js"');
    await tapIt(tester, find.byKey(const ValueKey('save-services')));
    expect((await repo.getProject('my-team-project')).config!.services[2], isA<ProcessService>().having((s) => s.command, 'command', ['node', 'My Project/server.js']));
  });

  test('splitCommand·joinCommand: 띄어쓰기로 나누고 따옴표는 한 단어, 다시 이으면 같은 줄', () {
    expect(splitCommand('  npm   run dev '), ['npm', 'run', 'dev']);
    expect(splitCommand('node "My Project/a.js" \'x y\''), ['node', 'My Project/a.js', 'x y']);
    expect(splitCommand('echo ""'), ['echo', '']);
    expect(splitCommand('echo "열린 채'), ['echo', '열린 채'], reason: '닫지 않은 따옴표는 끝까지 한 단어');
    for (final words in [
      ['npm', 'run', 'dev'],
      ['node', 'My Project/a.js'],
      ['echo', ''],
      ['say', 'he said "hi"'],
      ['say', 'it\'s "x"'],
      ['say', '"\'q'],
    ]) {
      expect(splitCommand(joinCommand(words)), words);
    }
  });

  testWidgets('패널마다 접기·펼치기: 접으면 칸이 숨고, 고치던 값은 펼쳐도 남는다', (tester) async {
    await pump(tester, 'my-team-project');
    await enter(tester, field('about.summary'), '고치던 설명');
    await tapIt(tester, find.byKey(const ValueKey('fold-about')));
    expect(field('about.summary'), findsNothing);
    await tapIt(tester, find.byKey(const ValueKey('fold-about')));
    expect(find.text('고치던 설명'), findsOneWidget);
    await tapIt(tester, find.byKey(const ValueKey('fold-services')));
    expect(find.text('web'), findsNothing);
    await tapIt(tester, find.text('항목 추가'));
    expect(find.text('web'), findsWidgets, reason: '접힌 채 [항목 추가]를 누르면 펼쳐서 새 항목을 보인다');
  });

  testWidgets('[항목 추가]: 폴더를 고르지 않으면 더하지 않고, 이름이 겹치거나 영문이 아니면 바꿔 채운다', (tester) async {
    final repo = FakeProjectRepository.withSamples();
    final root = (await repo.getProject('my-team-project')).folderPath;
    var pick = '';
    await pump(tester, 'my-team-project', repo: repo, pickFolder: (_) async => pick.isEmpty ? null : pick);
    await tapIt(tester, find.text('항목 추가'));
    expect(field('services[4].id'), findsNothing, reason: '취소하면 항목을 더하지 않는다');
    String idAt(int i) => tester.widget<TextField>(find.descendant(of: field('services[$i].id'), matching: find.byType(TextField))).controller!.text;
    pick = '$root/web'; // 샘플에 이미 web 이 있다
    await tapIt(tester, find.text('항목 추가'));
    expect(idAt(4), 'web-2');
    pick = '$root/관리 화면';
    await tapIt(tester, find.text('항목 추가'));
    expect(idAt(5), 'item');
  });

  group('실행 명령 확인', () {
    late Directory root;
    late FakeProjectRepository repo;
    setUp(() {
      root = Directory.systemTemp.createTempSync('popoling_cmd_');
      File('${root.path}/sim/venv/bin/python').createSync(recursive: true);
      File('${root.path}/sim/simulator_3d.py').writeAsStringSync('if __name__ == "__main__":\n    run()\n');
      File('${root.path}/sim/helper.py').writeAsStringSync('def f(): pass\n');
      repo = FakeProjectRepository(projects: [
        Project(
          id: 'clean',
          name: 'clean',
          folderPath: root.path,
          registeredAt: DateTime(2026),
          config: ProjectConfig(services: [ProcessService(id: 'simulator', command: const ['python3', 'nope.py'], cwd: 'sim')]),
        ),
      ]);
    });
    tearDown(() => root.deleteSync(recursive: true));

    testWidgets('명령에 적은 파일이 없으면 경고하고, 폴더의 가상환경 파이썬으로 실행하는 명령을 추천한다', (tester) async {
      await pump(tester, 'clean', repo: repo);
      await tapIt(tester, find.text('simulator'));
      expect(find.textContaining('nope.py 파일이 없어요'), findsOneWidget);
      expect(find.text('이 폴더에서 찾은 실행 방법'), findsOneWidget);
      expect(find.text('./venv/bin/python simulator_3d.py'), findsOneWidget, reason: '__main__ 이 있는 파일만, 가상환경 파이썬으로');
      expect(find.text('가상환경(venv) 파이썬 · __main__ 이 있는 파일'), findsOneWidget, reason: '왜 추천하는지 같이 보인다');
      expect(find.textContaining('helper.py'), findsNothing);
      await tapIt(tester, find.byKey(const ValueKey('use-./venv/bin/python simulator_3d.py')));
      expect(find.textContaining('파일이 없어요'), findsNothing);
      await tapIt(tester, find.byKey(const ValueKey('save-services')));
      expect((await repo.getProject('clean')).config!.services.single, isA<ProcessService>().having((s) => s.command, 'command', ['./venv/bin/python', 'simulator_3d.py']));
    });
  });

  group('suggestCommands', () {
    late Directory root;
    setUp(() => root = Directory.systemTemp.createTempSync('popoling_suggest_'));
    tearDown(() => root.deleteSync(recursive: true));
    void write(String rel, [String text = '']) => File('${root.path}/$rel')
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
    List<String> cmds(String rel) => [for (final c in suggestCommands('${root.path}/$rel', root: root.path)) joinCommand(c.command)];

    test('Go: package main 이 있으면 go run . , cmd 아래 실행 파일은 go run ./cmd/이름', () {
      write('svc/go.mod', 'module x');
      write('svc/main.go', 'package main\nfunc main() {}');
      write('svc/cmd/worker/main.go', 'package main');
      write('svc/cmd/lib/util.go', 'package util');
      expect(cmds('svc'), ['go run .', 'go run ./cmd/worker']);
    });

    test('Java: Gradle·Maven 의 Spring Boot, Gradle application 플러그인', () {
      write('boot/build.gradle', "plugins { id 'org.springframework.boot' version '3.3.0' }");
      write('boot/gradlew');
      write('cli/build.gradle.kts', 'plugins { application }');
      write('mvn/pom.xml', '<artifactId>spring-boot-starter-web</artifactId>');
      write('mvn/mvnw');
      expect(cmds('boot'), ['./gradlew bootRun']);
      expect(cmds('cli'), ['gradle run'], reason: '래퍼가 없으면 gradle');
      expect(cmds('mvn'), ['./mvnw spring-boot:run']);
    });

    test('Python: 한 단계 아래 폴더까지 찾고 venv·node_modules 는 건너뛴다. 가상환경은 위 폴더(프로젝트 폴더까지)에서도 찾는다', () {
      write('venv/bin/python');
      write('sim/scripts/run.py', 'if __name__ == "__main__": pass');
      write('sim/node_modules/x/main.py');
      write('sim/deep/a/b.py', 'if __name__ == "__main__": pass');
      final s = suggestCommands('${root.path}/sim', root: root.path);
      expect([for (final c in s) joinCommand(c.command)], ['../venv/bin/python scripts/run.py']);
      expect(s.single.why, '가상환경(../venv) 파이썬 · __main__ 이 있는 파일');
    });

    test('Python: 가상환경이 없으면 macOS 용 python3 와 Windows 용 python 을 둘 다 추천한다', () {
      write('bot/main.py');
      final s = suggestCommands('${root.path}/bot', root: root.path);
      expect([for (final c in s) joinCommand(c.command)], ['python3 main.py', 'python main.py']);
      expect(s.map((c) => c.why), ['가상환경 없음 · macOS · 흔히 쓰는 시작 파일', '가상환경 없음 · Windows · 흔히 쓰는 시작 파일']);
    });
  });

  testWidgets('고급 설정은 접혀 있고 누르면 펼친다. 값이 있으면 처음부터 펼친다', (tester) async {
    await pump(tester, 'my-team-project');
    await tapIt(tester, find.text('web'));
    expect(field('services[2].envFile'), findsNothing);
    await tapIt(tester, find.byKey(const ValueKey('advanced-2')));
    expect(field('services[2].envFile'), findsOneWidget);
    await tapIt(tester, find.text('api').first); // 샘플 api 는 비밀값 파일이 있다(열린 web 편집에도 api 칩이 있어 첫 번째가 표의 줄)
    expect(field('services[1].envFile'), findsOneWidget);
  });

  testWidgets('항목을 추가하고 빼서 저장할 수 있다 (#92)', (tester) async {
    final repo = FakeProjectRepository.withSamples();
    final root = (await repo.getProject('my-team-project')).folderPath;
    await pump(tester, 'my-team-project', repo: repo, pickFolder: (_) async => '$root/worker');
    await tapIt(tester, find.text('항목 추가'));
    final id = tester.widget<TextField>(find.descendant(of: field('services[4].id'), matching: find.byType(TextField)));
    expect(id.controller!.text, 'worker', reason: '이름은 고른 폴더 이름으로 채운다');
    await enter(tester, field('services[4].command'), 'node');
    await tapIt(tester, find.byKey(const ValueKey('save-services')));
    var services = (await repo.getProject('my-team-project')).config!.services;
    expect(services.map((s) => s.id), ['db', 'api', 'web', 'storage', 'worker']);

    await tapIt(tester, find.byTooltip('이 항목 빼기').at(4)); // 줄 끝 휴지통

    await tapIt(tester, find.byKey(const ValueKey('save-services')));
    services = (await repo.getProject('my-team-project')).config!.services;
    expect(services.map((s) => s.id), ['db', 'api', 'web', 'storage']);
  });

  testWidgets('[폴더 고르기]: 프로젝트 안 폴더를 고르면 실행할 폴더를 바꾸고 그 폴더의 명령·포트를 채운다', (tester) async {
    final repo = FakeProjectRepository.withSamples();
    final root = (await repo.getProject('my-team-project')).folderPath;
    final analyzer = FakeProjectAnalyzer(byFolder: {
      root: ProjectAnalysis(
        services: [ProcessService(id: 'front', command: const ['npm', 'run', 'serve'], cwd: 'frontend', ports: const [4000], ready: const PortReady(port: 4000))],
        analyzedAt: DateTime(2026, 12, 11),
      ),
    });
    await pump(tester, 'my-team-project', repo: repo, analyzer: analyzer, pickFolder: (_) async => '$root/frontend');
    await tapIt(tester, find.text('web'));
    expect(find.text('준비 확인'), findsNothing, reason: '프로세스 항목은 준비 확인을 자동으로 정해 칸이 없다');
    await tapIt(tester, find.byKey(const ValueKey('pick-cwd-2')));
    expect(find.textContaining('폴더를 보고 명령·포트를 채웠어요'), findsOneWidget);
    await tapIt(tester, find.byKey(const ValueKey('save-services')));
    final web = (await repo.getProject('my-team-project')).config!.services[2] as ProcessService;
    expect(web.cwd, 'frontend');
    expect(web.command, ['npm', 'run', 'serve']);
    expect(web.ports, [4000]);
    expect(web.ready, isA<PortReady>().having((r) => r.port, 'port', 4000));
  });

  testWidgets('[폴더 고르기]: 프로젝트 밖 폴더면 바꾸지 않고 안내한다', (tester) async {
    final repo = FakeProjectRepository.withSamples();
    await pump(tester, 'my-team-project', repo: repo, pickFolder: (_) async => '/somewhere/else');
    await tapIt(tester, find.text('web'));
    await tapIt(tester, find.byKey(const ValueKey('pick-cwd-2')));
    expect(find.textContaining('프로젝트 폴더 안에 있는 폴더를 골라 주세요'), findsOneWidget);
    expect(tester.widget<Btn>(find.byKey(const ValueKey('save-services'))).onPressed, isNull, reason: '바뀐 게 없다');
  });

  testWidgets('준비 확인은 저장할 때 포트로 정한다: 포트가 있으면 포트가 열리면, 없으면 켜지면 바로', (tester) async {
    final repo = FakeProjectRepository.withSamples();
    final root = (await repo.getProject('my-team-project')).folderPath;
    await pump(tester, 'my-team-project', repo: repo, pickFolder: (_) async => '$root/worker');
    await tapIt(tester, find.text('항목 추가'));
    await enter(tester, field('services[4].command'), 'node');
    await enter(tester, field('services[4].ports'), '7000');
    await tapIt(tester, find.byKey(const ValueKey('save-services')));
    var worker = (await repo.getProject('my-team-project')).config!.services[4];
    expect(worker.ready, isA<PortReady>().having((r) => r.port, 'port', 7000));

    await tapIt(tester, find.text('worker'));
    await enter(tester, field('services[4].ports'), '');
    await tapIt(tester, find.byKey(const ValueKey('save-services')));
    worker = (await repo.getProject('my-team-project')).config!.services[4];
    expect(worker.ready, isA<NoneReady>(), reason: '포트를 지우면 예전 포트를 기다리지 않는다');
  });

  group('파일에 적힌 준비 확인은 지키기 (#343 리뷰)', () {
    const root = '/p/ready';
    late FakeProjectRepository repo;
    setUp(() => repo = FakeProjectRepository(projects: [
          Project(
            id: 'ready',
            name: 'ready',
            folderPath: root,
            registeredAt: DateTime(2026),
            config: ProjectConfig(services: [
              ProcessService(id: 'quiet', command: const ['node', 'a.js'], ports: const [3000], ready: const NoneReady()),
              ProcessService(id: 'portonly', command: const ['node', 'b.js'], ready: const PortReady(port: 5000)),
              ProcessService(id: 'web', command: const ['node', 'c.js'], cwd: 'web', ready: const HttpReady(url: 'http://localhost:8080/health')),
            ]),
          ),
        ]));
    Future<List<ServiceConfig>> saved() async => (await repo.getProject('ready')).config!.services;

    testWidgets('한 항목을 저장해도 손대지 않은 항목의 준비 확인은 그대로다', (tester) async {
      await pump(tester, 'ready', repo: repo);
      await tapIt(tester, find.text('web'));
      await enter(tester, field('services[2].command'), 'node d.js');
      await tapIt(tester, find.byKey(const ValueKey('save-services')));
      final s = await saved();
      expect(s[0].ready, isA<NoneReady>(), reason: '직접 적은 none 을 포트 확인으로 바꾸지 않는다');
      expect(s[1].ready, isA<PortReady>().having((r) => r.port, 'port', 5000), reason: 'ports 없이 적은 포트 확인도 지우지 않는다');
      expect(s[2].ready, isA<HttpReady>());
    });

    testWidgets('파일에 ready: none 을 직접 적은 항목은 고쳐 저장해도 포트 확인으로 바꾸지 않는다', (tester) async {
      final dir = Directory.systemTemp.createTempSync('popoling_none_');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('${dir.path}/popoling.yaml').writeAsStringSync('services:\n  - id: quiet\n    ready: {type: none}\n  - id: plain\n');
      repo = FakeProjectRepository(projects: [
        Project(
          id: 'ready',
          name: 'ready',
          folderPath: dir.path,
          registeredAt: DateTime(2026),
          config: ProjectConfig(services: [
            ProcessService(id: 'quiet', command: const ['node', 'a.js'], ports: const [3000]),
            ProcessService(id: 'plain', command: const ['node', 'b.js'], ports: const [4000]),
          ]),
        ),
      ]);
      await pump(tester, 'ready', repo: repo);
      await tapIt(tester, find.text('quiet').first);
      await enter(tester, field('services[0].command'), 'node x.js');
      await tapIt(tester, find.byKey(const ValueKey('save-services')));
      final s = await saved();
      expect(s[0].ready, isA<NoneReady>(), reason: '설정으로 읽으면 기본값 none 이 사라져 원문을 본다');
    });

    testWidgets('[폴더 고르기]는 직접 적은 주소 응답 확인을 덮지 않는다', (tester) async {
      final analyzer = FakeProjectAnalyzer(byFolder: {
        root: ProjectAnalysis(
          services: [ProcessService(id: 'web', command: const ['npm', 'start'], cwd: 'web', ports: const [4000], ready: const PortReady(port: 4000))],
          analyzedAt: DateTime(2026, 12, 12),
        ),
      });
      await pump(tester, 'ready', repo: repo, analyzer: analyzer, pickFolder: (_) async => '$root/web');
      await tapIt(tester, find.text('web'));
      await tapIt(tester, find.byKey(const ValueKey('pick-cwd-2')));
      expect(find.textContaining('파일에 적힌 준비 확인은 그대로 뒀어요'), findsOneWidget);
      await tapIt(tester, find.byKey(const ValueKey('save-services')));
      final web = (await saved())[2] as ProcessService;
      expect(web.command, ['npm', 'start']);
      expect(web.ready, isA<HttpReady>());
    });

    testWidgets('고급 설정의 준비 대기 시간을 바꿀 수 있다(준비 시간 초과 안내가 가리키는 칸)', (tester) async {
      await pump(tester, 'ready', repo: repo);
      await tapIt(tester, find.text('web'));
      await tapIt(tester, find.byKey(const ValueKey('advanced-2')));
      await enter(tester, field('services[2].ready.timeout'), '120');
      await tapIt(tester, find.byKey(const ValueKey('save-services')));
      expect((await saved())[2].ready, isA<HttpReady>().having((r) => r.timeout, 'timeout', const Duration(seconds: 120)));
    });
  });

  testWidgets('필요한 도구를 고칠 수 있다 (#92)', (tester) async {
    final repo = FakeProjectRepository.withSamples();
    await pump(tester, 'my-team-project', repo: repo);
    await enter(tester, field('requires[0].version'), '>=22');
    await tapIt(tester, find.byType(Checkbox));
    await tapIt(tester, find.byKey(const ValueKey('save-requires')));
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
      await tapIt(tester, find.byKey(const ValueKey('save-services')));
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

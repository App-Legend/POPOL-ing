import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/ui.dart';
import 'package:popoling_project/src/discovery/setup_controller.dart';
import 'package:popoling_project/src/discovery/code_project.dart';
import 'package:popoling_project/src/screens/add_project_screen.dart';

const _folder = '/projects/shop-clone';
const _web = ProcessService(id: 'web', command: ['npm', 'run', 'dev'], cwd: './web');

void main() {
  late FakeProjectRepository repo;
  late List<Object?> opened;
  late int home;
  late FakeProjectAnalysisStore store;
  late SetupController setup;
  setUp(() {
    repo = FakeProjectRepository(existingFolders: [_folder, '/h/a', '/h/b']);
    opened = [];
    home = 0;
    store = FakeProjectAnalysisStore();
    setup = SetupController(analyzer: FakeProjectAnalyzer(), store: store, projects: repo);
  });

  /// [config] 는 미리 읽은 popoling.yaml, [issues] 는 형식 문제.
  Future<void> pump(WidgetTester tester,
      {String? picked = _folder,
      ProjectConfig? config,
      List<ConfigIssue> issues = const [],
      List<DiscoveredProject> found = const [],
      double width = 1280,
      FileCommit? commit}) async {
    tester.view.physicalSize = Size(width, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      routes: {
        '/': (_) => AddProjectScreen(
              projects: repo,
              pickFolder: () async => picked,
              folderKind: (f) => f.contains('photos') ? CodeFolder.none : f.contains('notes') ? CodeFolder.gitOnly : CodeFolder.code,
              readConfig: (p) async => p.copyWith(config: config, configIssues: issues),
              discovery: FakeProjectDiscovery(found),
              roots: const ['/h'],
              home: '/h',
              setup: setup,
              lastCommit: (_, _) async => commit,
            ),
        '/home': (_) {
          home++;
          return const Text('개발 홈');
        },
        '/dashboard': (c) {
          opened.add(ModalRoute.of(c)!.settings.arguments);
          return const Text('프로젝트 화면');
        },
      },
    ));
    await tester.pumpAndSettle();
  }

  Future<void> pickAndRegister(WidgetTester tester) async {
    await tester.tap(find.text('폴더 고르기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('등록하기'));
    await tester.pumpAndSettle();
  }

  testWidgets('폴더를 고르면 경로와 폴더 이름이 채워진다', (tester) async {
    await pump(tester);
    expect(find.text('등록하기'), findsOneWidget);
    await tester.tap(find.text('폴더 고르기'));
    await tester.pumpAndSettle();
    expect(find.text(_folder), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('add-project-name'))).controller!.text, 'shop-clone');
  });

  testWidgets('코드가 없는 폴더(사진 등)를 고르면 등록할 수 없고 이유를 보인다', (tester) async {
    await pump(tester, picked: '/h/photos');
    await tester.tap(find.text('폴더 고르기'));
    await tester.pumpAndSettle();
    expect(find.textContaining('프로그래밍 프로젝트 폴더를 골라 주세요'), findsOneWidget);
    expect(tester.widget<Btn>(find.widgetWithText(Btn, '등록하기')).onPressed, isNull);
  });

  testWidgets('Git 기록만 있고 코드가 없는 폴더는 등록은 되지만 마스코트와 함께 실행 파일이 없다고 알린다', (tester) async {
    await pump(tester, picked: '/h/notes');
    await tester.tap(find.text('폴더 고르기'));
    await tester.pumpAndSettle();
    expect(find.text('실행 파일이 없어요'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('no-runnable-files')), matching: find.byType(Mascot)), findsOneWidget);
    expect(tester.widget<Btn>(find.widgetWithText(Btn, '등록하기')).onPressed, isNotNull);
  });

  test('codeFolderKind: 맨 위부터 두 단계 아래까지 프로젝트·코드 파일이 있어야 하고, Git 만 있으면 gitOnly', () {
    final root = Directory.systemTemp.createTempSync('popoling_code_');
    addTearDown(() => root.deleteSync(recursive: true));
    Directory mk(String rel) => Directory('${root.path}/$rel')..createSync(recursive: true);
    File('${mk('photos').path}/IMG_0001.jpg').writeAsStringSync('');
    File('${mk('docs').path}/report.pdf').writeAsStringSync('');
    File('${mk('scripts').path}/run.py').writeAsStringSync('print(1)');
    File('${mk('mono/server').path}/go.mod').writeAsStringSync('module x');
    File('${mk('deep/a/b').path}/main.py').writeAsStringSync('');
    File('${mk('deeper/a/b/c').path}/main.py').writeAsStringSync('');
    File('${mk('onlydeps/node_modules/x').path}/index.js').writeAsStringSync('');
    mk('notes/.git');
    File('${root.path}/notes/meeting.md').writeAsStringSync('');
    mk('repo/.git');
    File('${root.path}/repo/main.py').writeAsStringSync('');
    CodeFolder kind(String rel) => codeFolderKind('${root.path}/$rel');
    expect(kind('photos'), CodeFolder.none);
    expect(kind('docs'), CodeFolder.none);
    expect(kind('scripts'), CodeFolder.code);
    expect(kind('mono'), CodeFolder.code, reason: '한 단계 아래 프로젝트 파일');
    expect(kind('deep'), CodeFolder.code, reason: '두 단계 아래(apps/web 같은 구성)까지 본다');
    expect(kind('deeper'), CodeFolder.none, reason: '세 단계 아래는 보지 않는다');
    expect(kind('onlydeps'), CodeFolder.none, reason: 'node_modules 는 건너뛴다');
    expect(kind('notes'), CodeFolder.gitOnly);
    expect(kind('repo'), CodeFolder.code, reason: 'Git 이 있어도 코드가 있으면 프로젝트');
    File('${mk('site').path}/index.html').writeAsStringSync('');
    expect(kind('site'), CodeFolder.code, reason: 'HTML 하나만 있는 정적 웹페이지도 등록한다');
    File('${mk('arduino').path}/blink.ino').writeAsStringSync('');
    File('${mk('godot').path}/project.godot').writeAsStringSync('');
    expect((kind('arduino'), kind('godot')), (CodeFolder.code, CodeFolder.code), reason: '실행은 못 해도 등록은 한다');
  });

  testWidgets('폴더 고르기를 닫으면 아무것도 바뀌지 않는다', (tester) async {
    await pump(tester, picked: null);
    await tester.tap(find.text('폴더 고르기'));
    await tester.pumpAndSettle();
    expect(find.text('아직 고르지 않았어요'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, '등록하기')).onPressed, isNull);
  });

  testWidgets('명령이 없는 폴더는 바로 등록하고 개발 홈으로 가며 분석을 시작한다', (tester) async {
    await pump(tester);
    await pickAndRegister(tester);
    final projects = await repo.listProjects();
    expect(projects.single.folderPath, _folder);
    expect(home, 1);
    expect(opened, isEmpty);
    expect(store.saved.keys, [projects.single.id]);
  });

  testWidgets('명령이 있으면 등록 전에 명령 목록을 보여 주고, 취소하면 등록하지 않는다', (tester) async {
    await pump(tester, config: const ProjectConfig(services: [_web]));
    await pickAndRegister(tester);
    expect(find.text('이 폴더의 명령을 확인해 주세요'), findsOneWidget);
    expect(find.textContaining('명령: npm run dev'), findsOneWidget);
    expect(await repo.listProjects(), isEmpty, reason: '확인 전에는 등록하지 않는다');

    await tester.tap(find.descendant(of: find.byType(Dialog), matching: find.text('취소')));
    await tester.pumpAndSettle();
    expect(await repo.listProjects(), isEmpty);
    expect(opened, isEmpty);
  });

  testWidgets('확인 창에 popoling.yaml 의 마지막 커밋을 보여 준다 (#241)', (tester) async {
    await pump(tester,
        config: const ProjectConfig(services: [_web]),
        commit: FileCommit(shortHash: '4d6153a', author: '팀원', committedAt: DateTime(2026, 12, 7, 9, 5), subject: '실행 설정 추가'));
    await pickAndRegister(tester);
    expect(find.textContaining('4d6153a · 실행 설정 추가 · 팀원 · 12/7 09:05'), findsOneWidget);
  });

  testWidgets('명령이 많아도 목록만 스크롤되고 확인 버튼은 누를 수 있다 (#279)', (tester) async {
    final many = [for (var i = 0; i < 20; i++) ProcessService(id: 'svc$i', command: ['npm', 'run', 'dev'], cwd: './svc$i')];
    await pump(tester, config: ProjectConfig(services: many));
    await pickAndRegister(tester);
    expect(find.text('이 폴더의 명령을 확인해 주세요'), findsOneWidget);

    final dialog = tester.getRect(find.byType(Dialog));
    expect(dialog.bottom, lessThanOrEqualTo(1000), reason: '창이 화면 밖으로 나가면 아래 버튼을 누를 수 없다');
    final button = tester.getRect(find.widgetWithText(FilledButton, '확인하고 등록'));
    expect(button.bottom, lessThanOrEqualTo(dialog.bottom), reason: '버튼이 창 밖으로 밀리면 안 된다');
    expect(tester.takeException(), isNull, reason: '넘침 오류가 없어야 한다');

    await tester.tap(find.text('확인하고 등록'));
    await tester.pumpAndSettle();
    expect(await repo.listProjects(), hasLength(1), reason: '버튼을 실제로 눌러 등록까지 되어야 한다');
  });

  testWidgets('확인하고 등록하면 등록하고 개발 홈으로 간다', (tester) async {
    await pump(tester, config: const ProjectConfig(services: [_web]));
    await pickAndRegister(tester);
    await tester.tap(find.text('확인하고 등록'));
    await tester.pumpAndSettle();
    final projects = await repo.listProjects();
    expect(projects.single.name, 'shop-clone');
    expect(home, 1);
  });

  testWidgets('후보 두 개를 골라 등록하면 둘 다 등록되고 개발 홈으로 간다', (tester) async {
    await pump(tester, found: const [DiscoveredProject(folderPath: '/h/a', name: 'a'), DiscoveredProject(folderPath: '/h/b', name: 'b')]);
    await tester.tap(find.byType(Checkbox).at(0));
    await tester.tap(find.byType(Checkbox).at(1));
    await tester.pump();
    await tester.tap(find.text('선택한 2개 등록'));
    await tester.pumpAndSettle();
    expect((await repo.listProjects()).map((p) => p.name), ['a', 'b']);
    expect(home, 1);
    expect(store.saved.length, 2);
  });

  testWidgets('후보 하나가 실패해도 나머지는 등록되고 실패한 이름과 이유를 알린다', (tester) async {
    await pump(tester, found: const [DiscoveredProject(folderPath: '/h/a', name: 'a'), DiscoveredProject(folderPath: '/h/gone', name: 'gone')]);
    await tester.tap(find.byType(Checkbox).at(0));
    await tester.tap(find.byType(Checkbox).at(1));
    await tester.pump();
    await tester.tap(find.text('선택한 2개 등록'));
    await tester.pumpAndSettle();
    expect((await repo.listProjects()).map((p) => p.name), ['a']);
    // 알림이 사라지지 않게 화면에 남아 실패를 보여 주고, [개발 홈으로] 로 넘어간다
    expect(home, 0);
    expect(find.textContaining('gone:'), findsOneWidget);
    await tester.tap(find.text('개발 홈으로'));
    await tester.pumpAndSettle();
    expect(home, 1);
  });

  testWidgets('설정 파일에 문제가 있으면 등록하지 않고 고친 뒤 다시 등록하라고 알린다', (tester) async {
    // 등록해 두면 나중에 파일을 고쳤을 때 명령을 한 번도 확인받지 않고 실행할 수 있다
    await pump(tester, issues: const [ConfigIssue(path: 'services[0]', message: '형식이 틀렸어요', line: 3)]);
    await pickAndRegister(tester);
    expect(find.text('이 폴더의 명령을 확인해 주세요'), findsNothing);
    expect(find.textContaining('형식이 틀렸어요 (3번째 줄)'), findsOneWidget);
    expect(find.textContaining('고친 뒤 다시 등록해 주세요'), findsOneWidget);
    expect(await repo.listProjects(), isEmpty);
  });

  testWidgets('이미 등록된 폴더면 알리고 그 프로젝트로 이동할 수 있다', (tester) async {
    final existing = await repo.addProject(_folder);
    await pump(tester);
    await pickAndRegister(tester);
    expect(find.textContaining('이미 등록된 폴더예요'), findsOneWidget);
    await tester.tap(find.text('그 프로젝트로 이동'));
    await tester.pumpAndSettle();
    expect(opened, [existing.id]);
  });

  testWidgets('이름을 바꿔서 등록할 수 있다', (tester) async {
    await pump(tester);
    await tester.tap(find.text('폴더 고르기'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('add-project-name')), '쇼핑몰 클론');
    await tester.tap(find.text('등록하기'));
    await tester.pumpAndSettle();
    expect((await repo.listProjects()).single.name, '쇼핑몰 클론');
  });

  testWidgets('창 폭 960·1100·1280·1920에서 넘치지 않는다 (#227)', (tester) async {
    for (final w in [960.0, 1100.0, 1280.0, 1920.0]) {
      await pump(tester, width: w, found: const [DiscoveredProject(folderPath: '/h/a', name: 'a')]);
      expect(tester.takeException(), isNull, reason: '폭 $w 에서 넘침/레이아웃 오류');
      await tester.tap(find.text('폴더 고르기'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '폭 $w 에서 폴더 고른 뒤 넘치지 않는다');
    }
  });

  testWidgets('[취소]·[등록하기]는 폭과 관계없이 오른쪽에 붙는다 (#235 리뷰)', (tester) async {
    for (final w in [960.0, 1280.0, 1920.0]) {
      await pump(tester, width: w);
      expect(tester.getRect(find.text('등록하기')).right, greaterThan(w * 0.6), reason: '폭 $w 에서 버튼이 왼쪽에 붙는다');
    }
  });

  testWidgets('후보 등록 중 예상 밖 오류가 나도 나머지는 등록하고, 버튼이 다시 눌린다', (tester) async {
    repo = _BrokenRepo(existingFolders: ['/h/a', '/h/b']);
    setup = SetupController(analyzer: FakeProjectAnalyzer(), store: store, projects: repo);
    await pump(tester, found: const [DiscoveredProject(folderPath: '/h/a', name: 'a'), DiscoveredProject(folderPath: '/h/broken', name: 'broken'), DiscoveredProject(folderPath: '/h/b', name: 'b')]);
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byType(Checkbox).at(i));
    }
    await tester.pump();
    await tester.tap(find.text('선택한 3개 등록'));
    await tester.pumpAndSettle();
    expect((await repo.listProjects()).map((p) => p.name), ['a', 'b']);
    expect(find.textContaining('broken:'), findsOneWidget);
    expect(tester.widget<Checkbox>(find.byType(Checkbox).first).onChanged, isNotNull);
  });
}

/// 한 폴더에서 앱 데이터 쓰기 오류(약속에 없는 예외)를 낸다.
class _BrokenRepo extends FakeProjectRepository {
  _BrokenRepo({super.existingFolders});

  @override
  Future<Project> addProject(String folderPath, {String? name}) async {
    if (folderPath == '/h/broken') throw const FileSystemException('쓸 수 없어요');
    return super.addProject(folderPath, name: name);
  }
}

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_runner/src/git/git_adapter.dart';
import 'package:popoling_runner/src/screens/dashboard_screen.dart';
import 'package:popoling_runner/src/screens/html_page.dart';

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('popoling_html_'));
  tearDown(() => root.deleteSync(recursive: true));
  Directory dir(String rel, List<String> files) {
    final d = Directory('${root.path}/$rel')..createSync(recursive: true);
    for (final f in files) {
      File('${d.path}/$f').writeAsStringSync('');
    }
    return d;
  }

  test('htmlPageOf: index.html 이 먼저, 없으면 이름순 첫 HTML. 프로젝트 파일이 있거나 HTML 이 없으면 null', () {
    expect(htmlPageOf(dir('site', ['about.html', 'index.html', 'style.css']).path), endsWith('index.html'));
    expect(htmlPageOf(dir('one', ['page.htm', 'z.html']).path), endsWith('page.htm'));
    expect(htmlPageOf(dir('app', ['index.html', 'package.json']).path), isNull, reason: '빌드해야 하는 웹앱일 수 있다');
    expect(htmlPageOf(dir('none', ['notes.md']).path), isNull);
    expect(htmlPageOf(dir('py', ['index.html', 'server.py']).path), isNull, reason: '서버 코드가 맨 위에 있다');
    dir('mixed', ['index.html', 'app.js']);
    dir('mixed/backend', ['pom.xml']);
    expect(htmlPageOf('${root.path}/mixed'), isNull, reason: '하위 폴더에 프로젝트 파일이 있다');
    dir('deep', ['index.html']);
    dir('deep/apps/web', ['package.json']);
    expect(htmlPageOf('${root.path}/deep'), isNull, reason: '두 단계 아래까지 본다');
    dir('lib', ['index.html']);
    dir('lib/node_modules/x', ['package.json']);
    expect(htmlPageOf('${root.path}/lib'), endsWith('index.html'), reason: '받은 라이브러리 폴더는 보지 않는다');
  });

  test('hasGitDir: 그 폴더나 위 폴더에 .git 이 있으면 true', () {
    dir('repo/.git', []);
    expect(hasGitDir(dir('repo/web', []).path), isTrue);
    expect(hasGitDir(dir('plain', []).path), isFalse);
  });

  testWidgets('HTML 만 있는 프로젝트: 실행 대신 [브라우저로 열기], 상태 칩·로그 탭 없이 다음 탭을 보인다', (tester) async {
    final site = dir('site', ['index.html']);
    final projects = FakeProjectRepository(projects: [Project(id: 'site', name: 'site', folderPath: site.path, registeredAt: DateTime(2026))]);
    final opened = <String>[];
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: DashboardScreen(
        projectId: 'site',
        projects: projects,
        runner: FakeOrchestrator(projects),
        ports: FakePortProbe(),
        runtime: FakeRuntimeQuery(),
        tabs: [ProjectTab(id: 'settings', label: '설정', order: 30, build: (_, _) => const Text('설정 내용'))],
        openFile: (p) async => opened.add(p),
      ),
    ));
    await tester.pumpAndSettle();
    Finder tip(String label) => find.byWidgetPredicate((w) => w is Tooltip && (w.message ?? '').startsWith(label));
    expect(tip('전체 실행'), findsNothing);
    expect(find.textContaining('실행 방법'), findsNothing, reason: '실행 방법 없음 안내도 띄우지 않는다');
    expect(find.text('로그'), findsNothing);
    expect(find.text('설정 내용'), findsOneWidget, reason: '로그 탭이 없어 다음 탭을 보인다');
    await tester.tap(tip('브라우저로 열기'));
    await tester.pumpAndSettle();
    expect(opened.single, endsWith('index.html'));
  });

  testWidgets('Git 저장소가 아니면 Git 탭을 숨기고, 저장소면 보인다', (tester) async {
    final projects = FakeProjectRepository(projects: [
      Project(id: 'plain', name: 'plain', folderPath: '/p/plain', registeredAt: DateTime(2026)),
      Project(id: 'repo', name: 'repo', folderPath: '/p/repo', registeredAt: DateTime(2026)),
    ]);
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Future<void> open(String id) async {
      await tester.pumpWidget(MaterialApp(
        home: DashboardScreen(
          key: ValueKey(id),
          projectId: id,
          projects: projects,
          runner: FakeOrchestrator(projects),
          ports: FakePortProbe(),
          runtime: FakeRuntimeQuery(),
          git: _FakeGit(),
          tabs: [ProjectTab(id: 'git', label: 'Git', order: 20, build: (_, _) => const Text('Git 내용'))],
        ),
      ));
      await tester.pumpAndSettle();
    }

    await open('plain');
    expect(find.text('Git'), findsNothing);
    await open('repo');
    expect(find.text('Git'), findsOneWidget);
  });
}

/// 폴더 이름에 repo 가 들어 있으면 저장소. 실제 git 을 부르면 테스트 시계 밖에서 끝나 화면이 멈춘 채 기다린다.
class _FakeGit extends Fake implements GitAdapter {
  @override
  Future<GitStatus?> status(String folder) async => folder.contains('repo') ? const GitStatus(branch: 'main', changed: 0) : null;

  @override
  Future<bool> fetch(String folder) async => false;
}

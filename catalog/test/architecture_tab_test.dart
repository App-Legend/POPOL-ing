import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_catalog/src/architecture/architecture_tab.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/ui.dart';

const _config = ProjectConfig(services: [
  ComposeService(id: 'mysql', file: 'docker-compose.yml', services: ['mysql'], ports: [3306]),
  ProcessService(id: 'api', command: ['gradlew', 'bootRun'], cwd: 'backend', ports: [8080], dependsOn: ['mysql']),
  ProcessService(id: 'web', command: ['npm', 'run', 'dev'], cwd: 'frontend', ports: [5173], dependsOn: ['api']),
]);

final _project = Project(id: 'shop', name: 'shop', folderPath: '/p/shop', registeredAt: DateTime(2026, 12, 1), config: _config);

final _analysis = ProjectAnalysis(
  parts: const [
    ProjectPart(path: 'frontend', role: PartRole.frontend, stack: ['React'], evidence: Evidence(path: 'frontend/package.json')),
    ProjectPart(path: 'backend', role: PartRole.backend, stack: ['Spring Boot'], evidence: Evidence(path: 'backend/build.gradle')),
  ],
  databases: const [
    FoundThing(name: 'MySQL', evidence: [
      Evidence(path: 'docker-compose.yml', detail: 'mysql: mysql:8'), // 분석기는 `서비스 이름: 이미지`로 남긴다
      Evidence(path: 'backend/build.gradle', detail: 'mysql-connector-j'),
    ]),
  ],
  analyzedAt: DateTime(2026, 12, 2, 9, 30),
);

class _Env {
  _Env({ProjectAnalysis? analysis, ProjectConfig config = _config}) {
    projects = FakeProjectRepository(projects: [
      Project(id: _project.id, name: _project.name, folderPath: _project.folderPath, registeredAt: _project.registeredAt, config: config),
    ]);
    runner = FakeOrchestrator(projects);
    if (analysis != null) store.saved['shop'] = analysis;
  }

  late final FakeProjectRepository projects;
  late final FakeOrchestrator runner;
  final store = FakeProjectAnalysisStore();
  final opened = <String>[];

  Widget app({bool withOpener = true, ProjectSetupPanels? setup}) {
    Widget tab = ArchitectureTab(projectId: 'shop', projects: projects, analyses: store, runner: runner, setup: setup);
    if (withOpener) tab = ProjectTabOpener(open: opened.add, child: tab);
    return MaterialApp(theme: buildTheme(), home: Scaffold(body: SingleChildScrollView(child: tab)));
  }
}

Future<void> _pump(WidgetTester t, Widget w) async {
  t.view.physicalSize = const Size(1280, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(w);
  await t.pumpAndSettle();
}

Finder _box(String id) => find.byKey(ValueKey('arch-box-$id'));

/// 앱과 같은 글꼴을 불러온다. 테스트 기본 글꼴(Ahem)은 글자마다 정사각형이라 실제보다 훨씬 넓어 잘림을 잴 수 없다.
Future<void> _loadAppFonts() async {
  Future<void> load(String family, List<String> files) async {
    final l = FontLoader(family);
    for (final f in files) {
      l.addFont(Future.value(ByteData.sublistView(File('../core/fonts/$f').readAsBytesSync())));
    }
    await l.load();
  }

  await load('packages/popoling_core/IBMPlexSansKR', [for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) 'IBMPlexSansKR-$w.ttf']);
  await load('packages/popoling_core/JetBrainsMono', ['JetBrainsMono-Regular.ttf', 'JetBrainsMono-Medium.ttf', 'JetBrainsMono-SemiBold.ttf']);
}

void main() {
  setUpAll(_loadAppFonts);

  testWidgets('AT-43: 프론트엔드 → 백엔드 → DB 순서로 상자 3개, 근거 있는 곳만 화살표', (t) async {
    final env = _Env(analysis: _analysis);
    await _pump(t, env.app());

    final front = t.getTopLeft(_box('part:frontend')).dx;
    final back = t.getTopLeft(_box('part:backend')).dx;
    final db = t.getTopLeft(_box('db:MySQL')).dx;
    expect(front < back && back < db, isTrue);
    expect(find.descendant(of: _box('part:frontend'), matching: find.text('React')), findsOneWidget);
    // 머리줄에는 분석 날짜만. 화살표 수·안내 문장은 두지 않는다
    expect(find.text('12월 2일 09:30 분석'), findsOneWidget);
    expect(find.textContaining('화살표'), findsNothing);
  });

  testWidgets('사용자 시작점, 묶음(내 컴퓨터·Docker), 연결 방식 라벨, 기술 로고를 그린다', (t) async {
    final env = _Env(analysis: _analysis);
    await _pump(t, env.app());

    expect(t.getTopLeft(_box('user')).dx < t.getTopLeft(_box('part:frontend')).dx, isTrue);
    expect(find.descendant(of: _box('user'), matching: find.text('브라우저')), findsOneWidget);
    expect(find.text('내 컴퓨터'), findsOneWidget);
    expect(find.text('Docker Compose'), findsOneWidget);
    expect(find.text('HTTP'), findsNWidgets(2), reason: '사용자 → frontend, frontend → backend');
    expect(find.bySemanticsLabel('Spring Boot 로고'), findsOneWidget);
    expect(find.descendant(of: _box('db:MySQL'), matching: find.byType(Image)), findsOneWidget);
    expect(find.descendant(of: _box('db:MySQL'), matching: find.text('DB · mysql:8')), findsOneWidget);
  });

  /// 실제 프로젝트 화면처럼 왼쪽 메뉴·여백이 있는 [AppPage] 안에 넣는다.
  Future<void> pumpInPage(WidgetTester t, _Env env, double windowWidth, {ProjectAnalysis? analysis}) async {
    t.view.physicalSize = Size(windowWidth, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: AppPage(crumbs: const [], children: [
        ArchitectureTab(projectId: 'shop', projects: env.projects, analyses: env.store, runner: env.runner),
      ]),
    ));
    await t.pumpAndSettle();
  }

  bool truncated(WidgetTester t, String text) => t.renderObject<RenderParagraph>(find.text(text)).didExceedMaxLines;

  final cloudy = ProjectAnalysis(
    parts: _analysis.parts,
    databases: const [
      FoundThing(name: 'MySQL', evidence: [Evidence(path: 'docker-compose.yml', detail: 'mysql:8')]),
      FoundThing(name: 'PostgreSQL', evidence: [Evidence(path: 'docker-compose.yml', detail: 'postgres:16')]),
    ],
    externals: const [FoundThing(name: 'Google Cloud', evidence: [Evidence(path: 'backend/build.gradle', detail: 'google-cloud-storage')])],
    analyzedAt: DateTime(2026, 12, 2),
  );

  testWidgets('창 1280px(프로젝트 화면 안)에서 상자 이름·부제목이 잘리지 않고 가로 스크롤도 없다', (t) async {
    final env = _Env(analysis: cloudy);
    await pumpInPage(t, env, 1280);
    for (final name in ['frontend', 'backend', 'MySQL', 'PostgreSQL', 'Google Cloud', 'DB · postgres:16']) {
      expect(truncated(t, name), isFalse, reason: name);
    }
    expect(find.byWidgetPredicate((w) => w is SingleChildScrollView && w.scrollDirection == Axis.horizontal), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('창이 좁으면 클라우드 묶음을 아래로 내린다', (t) async {
    final env = _Env(analysis: cloudy);
    await pumpInPage(t, env, 1180);
    expect(t.getTopLeft(_box('ext:Google Cloud')).dy > t.getBottomLeft(_box('db:PostgreSQL')).dy, isTrue);
    expect(truncated(t, 'Google Cloud'), isFalse);
    expect(t.takeException(), isNull);
  });

  testWidgets('그래도 모자라면(최소 창 960px) 가로 스크롤 막대를 늘 보이고 안내한다', (t) async {
    final env = _Env(analysis: cloudy);
    await pumpInPage(t, env, 960);
    expect(find.byWidgetPredicate((w) => w is Scrollbar && w.thumbVisibility == true), findsOneWidget);
    expect(find.text('옆으로 밀어서 더 보기'), findsOneWidget);
    expect(truncated(t, 'frontend'), isFalse);
    expect(t.takeException(), isNull);
  });

  testWidgets('AT-43: 백엔드를 켜면 그 상자 라벨이 바뀐다 (색과 글자 함께)', (t) async {
    final env = _Env(analysis: _analysis);
    await _pump(t, env.app());
    expect(find.descendant(of: _box('part:backend'), matching: find.text('중지')), findsOneWidget);
    expect(find.descendant(of: _box('part:backend'), matching: find.text(':8080')), findsOneWidget);

    await env.runner.start(const ItemRef(projectId: 'shop', serviceId: 'api'));
    await t.pumpAndSettle();

    expect(find.descendant(of: _box('part:backend'), matching: find.text('준비 완료')), findsOneWidget);
    expect(find.descendant(of: _box('part:frontend'), matching: find.text('중지')), findsOneWidget);
  });

  testWidgets('AT-43: 상자를 누르면 근거 파일이 보인다', (t) async {
    final env = _Env(analysis: _analysis);
    await _pump(t, env.app());
    expect(find.text('docker-compose.yml'), findsNothing);

    await t.tap(_box('db:MySQL'));
    await t.pumpAndSettle();

    expect(find.text('docker-compose.yml'), findsOneWidget);
    expect(find.text('mysql: mysql:8'), findsOneWidget, reason: 'Compose 근거는 서비스 이름: 이미지');
  });

  testWidgets('Compose 서비스 이름이 db 여도(근거: db: mysql:8) DB 상자에 상태·포트가 붙고, 부제목은 이미지만', (t) async {
    const config = ProjectConfig(services: [
      ComposeService(id: 'db', file: 'docker-compose.yml', services: ['db'], ports: [3306]),
      ProcessService(id: 'api', command: ['gradlew', 'bootRun'], cwd: 'backend', ports: [8080], dependsOn: ['db']),
    ]);
    final analysis = ProjectAnalysis(
      parts: _analysis.parts,
      databases: const [
        FoundThing(name: 'MySQL', evidence: [Evidence(path: 'docker-compose.yml', detail: 'db: mysql:8')]),
      ],
      analyzedAt: DateTime(2026, 12, 2),
    );
    final env = _Env(analysis: analysis, config: config);
    await _pump(t, env.app());

    expect(find.descendant(of: _box('db:MySQL'), matching: find.text('중지')), findsOneWidget);
    expect(find.descendant(of: _box('db:MySQL'), matching: find.text(':3306')), findsOneWidget);
    expect(find.descendant(of: _box('db:MySQL'), matching: find.text('DB · mysql:8')), findsOneWidget);
  });

  testWidgets('AT-43: 분석하지 않았으면 안내와 [다시 분석] → 설정 탭', (t) async {
    final env = _Env();
    await _pump(t, env.app());

    expect(find.text('아직 구조를 파악하지 않았어요'), findsOneWidget);
    await t.tap(find.text('다시 분석'));
    expect(env.opened, ['settings']);
  });

  testWidgets('탭을 열 수 없는 곳에서는 [다시 분석] 버튼을 두지 않는다', (t) async {
    final env = _Env();
    await _pump(t, env.app(withOpener: false));
    expect(find.text('아직 구조를 파악하지 않았어요'), findsOneWidget);
    expect(find.text('다시 분석'), findsNothing);
  });

  testWidgets('분석이 새로 저장되면 다시 그린다', (t) async {
    final env = _Env();
    await _pump(t, env.app());
    await env.store.save('shop', _analysis);
    await t.pumpAndSettle();
    expect(_box('part:backend'), findsOneWidget);
  });

  group('12/09 AI 더 파악하기·분석이 없을 때', () {
    testWidgets('AI 자리가 있으면 머리줄에 [AI로 더 파악하기]가 보이고, 누르면 같은 길로 부른다', (t) async {
      final env = _Env(analysis: _analysis);
      var calls = 0;
      await _pump(t, env.app(setup: ProjectSetupPanels(aiMore: (_, p) async => calls++)));
      expect(find.widgetWithText(Btn, 'AI로 더 파악하기'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('arch-ai')));
      await t.pumpAndSettle();
      expect(calls, 1);
    });

    testWidgets('AI 가 도는 동안 달리는 캐릭터와 글자로 알리고 버튼은 숨기며, 끝나면 버튼이 돌아온다', (t) async {
      final env = _Env(analysis: _analysis);
      final gate = Completer<void>();
      await _pump(t, env.app(setup: ProjectSetupPanels(aiMore: (_, p) => gate.future)));
      await t.tap(find.byKey(const ValueKey('arch-ai')));
      await t.pump();
      expect(find.text('AI가 프로젝트를 읽고 있어요…'), findsOneWidget);
      expect(find.byType(RunnerLoader), findsOneWidget);
      expect(find.byKey(const ValueKey('arch-ai')), findsNothing, reason: '그동안 또 눌러 두 번 보내지 않게');
      gate.complete();
      await t.pumpAndSettle();
      expect(find.text('AI가 프로젝트를 읽고 있어요…'), findsNothing);
      expect(find.byKey(const ValueKey('arch-ai')), findsOneWidget);
    });

    testWidgets('AI 가 오류로 끝나도 버튼이 돌아온다(영원히 기다리지 않는다)', (t) async {
      final env = _Env(analysis: _analysis);
      await _pump(t, env.app(setup: ProjectSetupPanels(aiMore: (_, p) async => throw StateError('x'))));
      await t.tap(find.byKey(const ValueKey('arch-ai')));
      await t.pumpAndSettle();
      expect(find.text('AI로 더 파악하지 못했어요. 잠시 뒤 다시 해 주세요.'), findsOneWidget);
      expect(find.byKey(const ValueKey('arch-ai')), findsOneWidget);
    });

    testWidgets('AI 자리가 없으면 버튼이 없다', (t) async {
      final env = _Env(analysis: _analysis);
      await _pump(t, env.app());
      expect(find.byKey(const ValueKey('arch-ai')), findsNothing);
    });

    testWidgets('찾은 부분이 없어서 빈 화면이어도 [AI로 더 파악하기]를 바로 누를 수 있다', (t) async {
      final env = _Env(analysis: ProjectAnalysis(analyzedAt: DateTime(2026, 12, 2)), config: const ProjectConfig());
      await _pump(t, env.app(setup: ProjectSetupPanels(aiMore: (_, p) async {})));
      expect(find.text('구조에서 찾은 부분이 없어요'), findsOneWidget);
      expect(find.byKey(const ValueKey('arch-ai')), findsOneWidget);
    });

    testWidgets('분석이 없으면 등록 분석 위젯을 그 자리에 보여 그 자리에서 분석한다(AI 는 부르지 않는다)', (t) async {
      final env = _Env();
      var shown = 0;
      await _pump(t, env.app(setup: ProjectSetupPanels(setup: (_, p) {
        shown++;
        return Text('분석 중… ${p.id}');
      })));
      expect(shown, greaterThan(0));
      expect(find.text('구조를 파악하고 있어요'), findsOneWidget);
      expect(find.textContaining('AI는 부르지 않아요'), findsOneWidget);
      expect(find.text('분석 중… shop'), findsOneWidget);
      expect(find.text('아직 구조를 파악하지 않았어요'), findsNothing);
    });

    testWidgets('분석이 저장되면 저절로 구조도로 바뀐다', (t) async {
      final env = _Env();
      await _pump(t, env.app(setup: ProjectSetupPanels(setup: (_, p) => const Text('분석 중…'))));
      expect(_box('part:backend'), findsNothing);
      await env.store.save('shop', _analysis);
      await t.pumpAndSettle();
      expect(_box('part:backend'), findsOneWidget);
      expect(find.text('구조를 파악하고 있어요'), findsNothing);
    });
  });

  testWidgets('CI/CD: 배포 대상 상자, 부분 상자의 CI·배포 표시, 구조도 아래 목록, 줄을 누르면 근거', (t) async {
    final env = _Env(
      analysis: ProjectAnalysis(
        parts: _analysis.parts,
        databases: _analysis.databases,
        pipelines: const [
          Pipeline(
            name: 'CI Backend',
            file: '.github/workflows/ci-backend.yml',
            kind: PipelineKind.ci,
            triggers: ['PR 때', 'push 때'],
            partPaths: ['backend'],
            evidence: [Evidence(path: '.github/workflows/ci-backend.yml', detail: '12줄 paths: backend')],
          ),
          Pipeline(
            name: 'CD Backend',
            file: '.github/workflows/cd-backend.yml',
            kind: PipelineKind.deploy,
            triggers: ['수동 실행'],
            partPaths: ['backend'],
            targets: [FoundThing(name: 'AWS EC2 (SSH)', evidence: [Evidence(path: '.github/workflows/cd-backend.yml', detail: '99줄 aws ec2')])],
          ),
        ],
        analyzedAt: DateTime(2026, 12, 10),
      ),
    );
    await _pump(t, env.app());

    expect(_box('deploy:AWS EC2 (SSH)'), findsOneWidget);
    expect(find.descendant(of: _box('deploy:AWS EC2 (SSH)'), matching: find.text('배포 대상')), findsOneWidget);
    expect(find.descendant(of: _box('part:backend'), matching: find.text('CI')), findsOneWidget);
    expect(find.descendant(of: _box('part:backend'), matching: find.text('배포')), findsOneWidget);
    expect(find.descendant(of: _box('part:frontend'), matching: find.text('CI')), findsNothing);

    final list = find.byKey(const Key('pipeline-list'));
    expect(t.getTopLeft(list).dy > t.getBottomLeft(_box('part:backend')).dy, isTrue, reason: '구조도 아래');
    expect(find.descendant(of: list, matching: find.text('CI/CD · GitHub Actions 2개')), findsOneWidget);
    expect(find.descendant(of: list, matching: find.text('backend → AWS EC2 (SSH)')), findsOneWidget);
    expect(find.text('99줄 aws ec2'), findsNothing);
    await t.tap(find.byKey(const ValueKey('pipeline-.github/workflows/cd-backend.yml')));
    await t.pumpAndSettle();
    expect(find.text('99줄 aws ec2'), findsOneWidget);

    // 부분 상자를 누르면 근거 창에 배포 화살표와 워크플로 이름
    await t.tap(_box('part:backend'));
    await t.pumpAndSettle();
    expect(find.textContaining('backend → AWS EC2 (SSH) · 배포'), findsOneWidget);
    expect(find.text('CI/CD: CI Backend, CD Backend'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('워크플로가 없으면 CI/CD 목록을 두지 않는다', (t) async {
    final env = _Env(analysis: _analysis);
    await _pump(t, env.app());
    expect(find.byKey(const Key('pipeline-list')), findsNothing);
  });

  testWidgets('CI/CD 목록은 좁은 창(960px)에서도 넘치지 않는다', (t) async {
    final env = _Env(
      analysis: ProjectAnalysis(
        parts: _analysis.parts,
        pipelines: const [
          Pipeline(
            name: 'Build, test and deploy the whole monorepo to production',
            file: '.github/workflows/a-very-long-workflow-file-name-for-everything.yml',
            kind: PipelineKind.deploy,
            triggers: ['PR 때', 'push 때', '수동 실행', '정해진 시간마다'],
            partPaths: ['frontend', 'backend'],
            targets: [FoundThing(name: 'Vercel'), FoundThing(name: '컨테이너 레지스트리')],
          ),
        ],
        analyzedAt: DateTime(2026, 12, 10),
      ),
    );
    t.view.physicalSize = const Size(960, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(env.app());
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.byKey(const Key('pipeline-list')), findsOneWidget);
  });
}

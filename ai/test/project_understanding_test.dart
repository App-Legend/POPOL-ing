import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_ai/src/project_understanding.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/ui.dart';

final now = DateTime(2026, 12, 1, 10);

const reply = '''
```json
{"summary":"쇼핑몰 연습 프로젝트","stack":["Express","MySQL"],
 "databases":[{"name":"mysql","evidence":"docker-compose.yml"}],
 "externals":[{"name":"AWS S3","evidence":"api/upload.js"}],
 "apis":[{"method":"get","path":"/api/products","evidence":"api/server.js"},{"method":"POST","path":"/api/orders","evidence":"api/server.js"}],
 "services":[{"id":"api","type":"process","cwd":"api","command":["node","server.js"],"ports":[8081]}]}
```''';

ProjectAnalysis base({List<String> stack = const ['Node.js'], List<ServiceConfig> services = const []}) => ProjectAnalysis(
      stack: stack,
      databases: const [FoundThing(name: 'MySQL', evidence: [Evidence(path: 'docker-compose.yml', detail: 'mysql:8')])],
      services: services,
      sources: const {AnalysisSource.rules},
      analyzedAt: DateTime(2026, 11, 30),
    );

void main() {
  group('규칙 결과에 AI 답 합치기', () {
    test('빠진 스택·외부 연결·API 를 더하고, 같은 이름은 하나로, 근거에 AI', () {
      final merged = mergeUnderstanding(base(), parseUnderstanding(reply)!, now);
      expect(merged.stack, ['Node.js', 'Express', 'MySQL']);
      expect([for (final d in merged.databases) d.name], ['MySQL'], reason: 'mysql 과 MySQL 은 같은 것');
      expect(merged.externals.single.name, 'AWS S3');
      expect(merged.externals.single.evidence.single.detail, 'AI');
      expect([for (final a in merged.apis) '${a.method} ${a.path}'], ['GET /api/products', 'POST /api/orders']);
      expect(merged.summary, '쇼핑몰 연습 프로젝트');
      expect(merged.sources, {AnalysisSource.rules, AnalysisSource.ai});
      expect(merged.analyzedAt, now);
    });

    test('규칙이 실행 방법을 못 찾았을 때만 AI 초안을 쓴다', () {
      final ai = parseUnderstanding(reply)!;
      final fromAi = mergeUnderstanding(base(), ai, now).services.single as ProcessService;
      expect(fromAi.command, ['node', 'server.js']);
      expect(fromAi.cwd, 'api');
      final rules = [ProcessService(id: 'web', command: const ['npm', 'start'])];
      expect(mergeUnderstanding(base(services: rules), ai, now).services.single.id, 'web');
    });

    test('실행 방법 모양이 틀리면 버리고 나머지는 쓴다', () {
      final broken = parseUnderstanding('{"stack":["Vue"],"services":[{"id":"x","type":"process"}]}')!;
      final merged = mergeUnderstanding(base(), broken, now);
      expect(merged.services, isEmpty);
      expect(merged.stack, contains('Vue'));
    });

    test('JSON 이 아니면 null', () {
      expect(parseUnderstanding('잘 모르겠어요'), isNull);
    });
  });

  group('보내기', () {
    const folder = '/projects/shop';
    final project = Project(id: 'shop', name: 'shop', folderPath: folder, registeredAt: DateTime(2026));
    late FakeProjectRepository repo;
    late FakeProjectScan scan;

    setUp(() {
      repo = FakeProjectRepository(projects: [project]);
      scan = FakeProjectScan(repo, reports: {
        'shop': ScanReport(
          projectId: 'shop',
          scannedAt: now,
          secretLines: const [SecretLine(path: 'api/server.js', line: 2)],
          filesToSend: const [
            ScanFile(path: 'package.json', text: '{"name":"shop"}', reason: ScanFileReason.config),
            ScanFile(path: 'api/server.js', text: 'app.get("/api/products")\nconst dbPass = loadIt();', reason: ScanFileReason.entry),
          ],
        ),
      });
    });

    // README 는 진짜 파일 대신 이 글을 읽는다(테스트 시계 안에서 끝나게).
    Future<String?> readme(String path) async => path.endsWith('README.md') ? '# shop\n\n`npm start` 로 실행\n' : null;

    GeminiProjectAnalyzer analyzer(FakeLlmClient llm) =>
        GeminiProjectAnalyzer(client: llm, projects: repo, scan: scan, clock: () => now, readText: readme);

    Future<ProjectAnalysis?> run(WidgetTester tester, AiProjectAnalyzer ai, {required bool send}) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      ProjectAnalysis? result;
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await ai.analyze(context, folder, base()),
              child: const Text('AI로 파악하기'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('AI로 파악하기'));
      await tester.pumpAndSettle();
      final preview = tester.widget<SelectableText>(find.byKey(const Key('send-preview'))).data!;
      expect(preview, contains('[보낼 파일 3개] README.md, package.json, api/server.js'));
      expect(preview, contains('[가린 비밀값 1곳] api/server.js:2'));
      expect(preview, isNot(contains('loadIt')));
      await tester.tap(find.text(send ? '보내기' : '취소'));
      await tester.pumpAndSettle();
      return result;
    }

    testWidgets('#225: 보낼 파일에 .env 값이 섞여 있으면 그 줄을 가려 보내고, 숫자 같은 뻔한 값은 가리지 않는다', (tester) async {
      final envScan = FakeProjectScan(repo, reports: {
        'shop': ScanReport(projectId: 'shop', scannedAt: now, filesToSend: const [
          ScanFile(path: 'api/db.js', text: 'const pw = "s3cret-from-env";\napp.listen(3000);', reason: ScanFileReason.entry),
        ]),
      });
      final llm = FakeLlmClient(reply: reply);
      final ai = GeminiProjectAnalyzer(
        client: llm,
        projects: repo,
        scan: envScan,
        clock: () => now,
        readText: (_) async => null,
        envSecrets: FakeProjectSecrets(repo, values: {
          'shop': {'s3cret-from-env', '3000'},
        }),
      );
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(onPressed: () => ai.analyze(context, folder, base()), child: const Text('AI로 파악하기')),
          ),
        ),
      ));
      await tester.tap(find.text('AI로 파악하기'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('보내기'));
      await tester.pumpAndSettle();
      expect(llm.sent, hasLength(1));
      expect(llm.sent.single, isNot(contains('s3cret-from-env')));
      expect(llm.sent.single, contains('[가린 비밀값 1곳] api/db.js:1'));
      expect(llm.sent.single, contains('app.listen(3000);')); // PORT 같은 값까지 가리면 AI 가 코드를 못 읽는다
    });

    testWidgets('AT-39: 확인 창에 보낼 파일·가린 곳이 먼저 보이고, [보내기] 전에는 0건', (tester) async {
      final llm = FakeLlmClient(reply: reply);
      final result = await run(tester, analyzer(llm), send: true);
      expect(llm.sent, hasLength(1));
      expect(llm.sent.single, isNot(contains('loadIt')));
      expect(result!.apis, hasLength(2));
      expect(result.sources, contains(AnalysisSource.ai));
    });

    testWidgets('[취소]하면 아무것도 보내지 않고 null', (tester) async {
      final llm = FakeLlmClient(reply: reply);
      expect(await run(tester, analyzer(llm), send: false), isNull);
      expect(llm.sent, isEmpty);
    });

    testWidgets('답을 읽지 못하면 알리고 null', (tester) async {
      final llm = FakeLlmClient(reply: '모르겠어요');
      expect(await run(tester, analyzer(llm), send: true), isNull);
      expect(find.textContaining('AI 답을 읽지 못했어요'), findsOneWidget);
    });

    testWidgets('키가 없으면 보내지 않고 키 안내', (tester) async {
      final llm = FakeLlmClient(configured: false);
      ProjectAnalysis? result;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(onPressed: () async => result = await analyzer(llm).analyze(context, folder, base()), child: const Text('AI로 파악하기')),
          ),
        ),
      ));
      await tester.tap(find.text('AI로 파악하기'));
      await tester.pumpAndSettle();
      expect(result, isNull);
      expect(llm.sent, isEmpty);
      expect(find.textContaining('API 키 필요'), findsOneWidget);
    });
  });
}

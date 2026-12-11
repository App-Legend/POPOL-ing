import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';

void main() {
  ProjectAnalysis full() => ProjectAnalysis(
        summary: '쇼핑몰',
        stack: const ['React', 'Spring Boot'],
        platforms: const ['웹'],
        parts: const [
          ProjectPart(path: 'frontend', role: PartRole.frontend, stack: ['React'], evidence: Evidence(path: 'frontend/package.json')),
        ],
        databases: const [
          FoundThing(name: 'MySQL', evidence: [Evidence(path: 'docker-compose.yml', detail: 'mysql:8')]),
        ],
        externals: const [
          FoundThing(name: 'AWS', evidence: [Evidence(path: 'backend/build.gradle', detail: 'aws-sdk')]),
        ],
        apis: const [ApiRoute(method: 'GET', path: '/api/users', evidence: Evidence(path: 'backend/openapi.yaml'))],
        services: const [ProcessService(id: 'frontend', command: ['npm', 'run', 'dev'], cwd: 'frontend', ports: [5173])],
        pipelines: const [
          Pipeline(
            name: 'CD Backend',
            file: '.github/workflows/cd-backend.yml',
            kind: PipelineKind.deploy,
            triggers: ['수동 실행'],
            partPaths: ['backend'],
            targets: [FoundThing(name: 'AWS EC2 (SSH)', evidence: [Evidence(path: '.github/workflows/cd-backend.yml', detail: '99줄 aws ec2')])],
            evidence: [Evidence(path: '.github/workflows/cd-backend.yml', detail: 'environment: production')],
          ),
        ],
        sources: const {AnalysisSource.rules},
        analyzedAt: DateTime(2026, 11, 30, 14, 2),
      );

  test('ProjectAnalysis 는 toMap/fromMap 으로 그대로 돌아온다', () {
    final a = full();
    expect(ProjectAnalysis.fromMap(a.toMap()).toMap(), a.toMap());
  });

  test('12/10 이전에 저장한 분석(pipelines 없음)은 빈 목록으로 읽는다', () {
    final old = full().toMap()..remove('pipelines');
    expect(ProjectAnalysis.fromMap(old).pipelines, isEmpty);
    expect(ProjectAnalysis.fromMap(old).parts, hasLength(1));
  });

  test('fromMap 으로 돌아온 services 는 같은 명령·폴더·포트를 가진다', () {
    final s = ProjectAnalysis.fromMap(full().toMap()).services.single as ProcessService;
    expect(s.id, 'frontend');
    expect(s.command, ['npm', 'run', 'dev']);
    expect(s.cwd, 'frontend');
    expect(s.ports, [5173]);
  });

  test('headline 은 스택과 API 개수를 잇고 API 가 없으면 뺀다', () {
    final withApi = ProjectAnalysis(
      stack: const ['React', 'MySQL'],
      apis: const [ApiRoute(method: 'GET', path: '/a', evidence: Evidence(path: 'o.yaml'))],
      analyzedAt: DateTime(2026),
    );
    expect(withApi.headline, 'React · MySQL · API 1개');
    expect(ProjectAnalysis(stack: const ['React'], analyzedAt: DateTime(2026)).headline, 'React');
  });

  test('hasFrontAndBack 은 frontend·backend 부분이 둘 다 있을 때만 true', () {
    const fe = ProjectPart(path: 'web', role: PartRole.frontend, evidence: Evidence(path: 'web/package.json'));
    const be = ProjectPart(path: 'api', role: PartRole.backend, evidence: Evidence(path: 'api/pom.xml'));
    expect(ProjectAnalysis(parts: const [fe, be], analyzedAt: DateTime(2026)).hasFrontAndBack, isTrue);
    expect(ProjectAnalysis(parts: const [fe], analyzedAt: DateTime(2026)).hasFrontAndBack, isFalse);
  });

  test('Evidence 는 detail 이 있으면 괄호로 붙인다', () {
    expect(const Evidence(path: 'a.yml', detail: 'mysql:8').toString(), 'a.yml (mysql:8)');
    expect(const Evidence(path: 'a.yml').toString(), 'a.yml');
  });

  test('FakeProjectAnalysisStore 는 저장한 것을 돌려주고 changes 로 ID 를 알린다', () async {
    final store = FakeProjectAnalysisStore();
    expect(await store.get('p1'), isNull);
    final next = store.changes.first;
    await store.save('p1', full());
    expect(await next, 'p1');
    expect((await store.get('p1'))!.summary, '쇼핑몰');
  });

  test('FakeProjectAnalyzer 는 폴더별로 넣어 둔 분석을, 없으면 빈 분석을 준다', () async {
    final analyzer = FakeProjectAnalyzer(byFolder: {'/a': full()});
    final steps = <AnalysisStep>[];
    expect((await analyzer.analyze('/a', onStep: steps.add)).summary, '쇼핑몰');
    expect(steps.last, AnalysisStep.done);
    expect((await analyzer.analyze('/b')).services, isEmpty);
  });

  test('FakeProjectDiscovery 는 넣어 둔 후보를 차례로 내보낸다', () async {
    final d = FakeProjectDiscovery(const [DiscoveredProject(folderPath: '/h/a', name: 'a', markers: ['.git'])]);
    expect((await d.discover(['/h']).toList()).single.name, 'a');
  });

  test('FakeAiProjectAnalyzer 는 결과가 없으면 null(보내기 취소)', () async {
    expect(const ProjectSetupPanels().setup, isNull);
    expect(FakeAiProjectAnalyzer().result, isNull);
  });
}

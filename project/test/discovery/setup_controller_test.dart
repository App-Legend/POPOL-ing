import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/models.dart';
import 'package:popoling_project/src/discovery/setup_controller.dart';
import 'package:popoling_project/src/file_project_repository.dart';

void main() {
  late Directory tmp;
  late Directory folder;
  late FileProjectRepository repo;
  late FakeProjectAnalysisStore store;
  late FakeProjectAnalyzer analyzer;
  late SetupController c;

  final found = ProjectAnalysis(
    summary: '쇼핑몰',
    stack: const ['React', 'MySQL'],
    services: const [ProcessService(id: 'web', command: ['npm', 'run', 'dev'], ports: [5173])],
    sources: const {AnalysisSource.rules},
    analyzedAt: DateTime(2026, 11, 30),
  );

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('popoling_setup');
    folder = await Directory('${tmp.path}/shop').create();
    repo = FileProjectRepository(() async => File('${tmp.path}/projects.json'));
    store = FakeProjectAnalysisStore();
    analyzer = FakeProjectAnalyzer(byFolder: {folder.path: found});
    c = SetupController(analyzer: analyzer, store: store, projects: repo);
  });
  tearDown(() => tmp.delete(recursive: true));

  File yaml() => File('${folder.path}/popoling.yaml');

  test('analyze → NeedsConfirm, 저장소에 저장, 그 전에는 popoling.yaml 이 없다', () async {
    final p = await repo.addProject(folder.path);
    await c.analyze(p);
    expect(c.stateOf(p), isA<NeedsConfirm>());
    expect(store.saved[p.id]!.summary, '쇼핑몰');
    expect(yaml().existsSync(), isFalse);
  });

  test('분석 중에는 Analyzing 단계를 알린다', () async {
    final p = await repo.addProject(folder.path);
    final steps = <AnalysisStep>[];
    c.addListener(() {
      if (c.stateOf(p) case Analyzing(:final step)) steps.add(step);
    });
    await c.analyze(p);
    expect(steps, contains(AnalysisStep.structure));
  });

  test('services 가 없으면 NotFound', () async {
    analyzer.byFolder.clear();
    final p = await repo.addProject(folder.path);
    await c.analyze(p);
    expect(c.stateOf(p), isA<NotFound>());
  });

  test('실행 항목이 이미 있는 프로젝트는 Configured', () async {
    await yaml().writeAsString('version: 1\nservices:\n  - id: web\n    type: process\n    command: [npm, start]\n');
    final p = await repo.addProject(folder.path);
    expect(c.stateOf(p), isA<Configured>());
  });

  test('ensure 는 저장된 분석이 있으면 다시 분석하지 않고 그 결과로 상태를 정한다', () async {
    final p = await repo.addProject(folder.path);
    await store.save(p.id, found);
    analyzer.byFolder.clear(); // 다시 분석하면 NotFound 가 된다
    await c.ensure(p);
    expect(c.stateOf(p), isA<NeedsConfirm>());
  });

  test('confirm 하면 popoling.yaml 이 생기고 .git/info/exclude 에 popoling.yaml 한 줄', () async {
    await Directory('${folder.path}/.git').create();
    final p = await repo.addProject(folder.path);
    await c.analyze(p);
    await c.confirm(p);
    expect(c.stateOf(p), isA<Configured>());
    final saved = await repo.getProject(p.id);
    expect(saved.config!.services.single.id, 'web');
    expect(saved.about.summary, '쇼핑몰');
    expect(saved.about.stack, ['React', 'MySQL']);
    expect(await File('${folder.path}/.git/info/exclude').readAsString(), 'popoling.yaml\n');
  });

  test('confirm: about 이 비어 있으면 Git 원격 주소를 저장소 링크로 채운다 (AT-15)', () async {
    await Directory('${folder.path}/.git').create();
    await File('${folder.path}/.git/config')
        .writeAsString('[remote "origin"]\n\turl = git@github.com:example/shop.git\n');
    final p = await repo.addProject(folder.path);
    await c.analyze(p);
    await c.confirm(p);
    expect((await repo.getProject(p.id)).about.links['repo'], 'https://github.com/example/shop');
  });

  test('confirm: about 은 비었어도 repo 를 이미 적었으면 그대로 둔다 (AT-15)', () async {
    await Directory('${folder.path}/.git').create();
    await File('${folder.path}/.git/config')
        .writeAsString('[remote "origin"]\n\turl = https://github.com/u/from-git.git\n');
    await yaml().writeAsString('version: 1\nabout:\n  links:\n    repo: https://my.link/r\n');
    final p = await repo.addProject(folder.path);
    await c.analyze(p);
    await c.confirm(p);
    expect((await repo.getProject(p.id)).about.links['repo'], 'https://my.link/r');
  });

  test('confirm: about 이 이미 있으면 덮어쓰지 않는다', () async {
    await yaml().writeAsString('version: 1\nabout:\n  summary: 내 설명\n');
    final p = await repo.addProject(folder.path);
    await c.analyze(p);
    await c.confirm(p);
    final saved = await repo.getProject(p.id);
    expect(saved.about.summary, '내 설명');
    expect(saved.config!.services.single.id, 'web');
  });

  test('confirm: popoling.yaml 이 원래 있었으면 exclude 에 넣지 않는다', () async {
    await Directory('${folder.path}/.git').create();
    await yaml().writeAsString('version: 1\nabout:\n  summary: 내 설명\n');
    final p = await repo.addProject(folder.path);
    await c.analyze(p);
    await c.confirm(p);
    expect(File('${folder.path}/.git/info/exclude').existsSync(), isFalse);
  });

  test('분석 뒤 폴더가 지워지면 confirm 은 Failed, 예외 없음, 폴더를 다시 만들지 않는다', () async {
    final p = await repo.addProject(folder.path);
    await c.analyze(p);
    await folder.delete(recursive: true);
    await c.confirm(p);
    expect(c.stateOf(p), isA<Failed>().having((f) => f.message, 'message', '실행 방법을 저장하지 못했어요. 다시 시도해 주세요.'));
    expect(folder.existsSync(), isFalse);
  });

  test('merge 는 AI 결과를 저장하고 상태를 바꾼다', () async {
    analyzer.byFolder.clear();
    final p = await repo.addProject(folder.path);
    await c.analyze(p);
    expect(c.stateOf(p), isA<NotFound>());
    await c.merge(p, found);
    expect(c.stateOf(p), isA<NeedsConfirm>());
    expect(store.saved[p.id]!.services.single.id, 'web');
  });

  test('AI 분석 뒤 규칙으로 다시 분석핏 AI 결과(요약·API 목록)가 사라지지 않는다 (#240 리뷰)', () async {
    analyzer.byFolder.clear(); // 규칙으로는 실행 방법을 못 찾는 폴터
    final p = await repo.addProject(folder.path);
    await c.analyze(p);
    expect(c.stateOf(p), isA<NotFound>());

    final ai = ProjectAnalysis(
      summary: 'AI 가 찾은 설명',
      stack: const ['Next.js'],
      apis: const [ApiRoute(method: 'GET', path: '/api/users', evidence: Evidence(path: 'route.ts'))],
      sources: const {AnalysisSource.rules, AnalysisSource.ai},
      analyzedAt: DateTime(2026, 12, 1),
    );
    await c.merge(p, ai);

    await c.analyze(p); // 다시 분석
    final saved = store.saved[p.id]!;
    expect(saved.summary, 'AI 가 찾은 설명', reason: 'AI 요약이 사라지면 안 된다');
    expect(saved.apis.single.path, '/api/users', reason: 'AI 가 찾은 API 목록이 사라지면 안 된다');
    expect(saved.sources, contains(AnalysisSource.ai));
    expect(saved.stack, contains('Next.js'));
  });

  test('AI 없이 규칙만으로 다시 분석하면 새 규칙 결과로 바뀐다', () async {
    final p = await repo.addProject(folder.path);
    await c.analyze(p);
    expect(store.saved[p.id]!.summary, '쇼핑몰');
    analyzer.byFolder.clear();
    await c.analyze(p);
    expect(store.saved[p.id]!.summary, isNull);
  });

  test('confirm 뒤 실행 항목을 모두 지우면 다시 NeedsConfirm(빈 카드가 되지 않는다)', () async {
    final p = await repo.addProject(folder.path);
    await c.analyze(p);
    await c.confirm(p);
    final saved = await repo.getProject(p.id);
    expect(c.stateOf(saved), isA<Configured>());
    final emptied = await repo.updateProject(saved.copyWith(config: saved.config!.copyWith(services: const [])));
    expect(c.stateOf(emptied), isA<NeedsConfirm>());
  });

  test('실행 항목이 있는 프로젝트를 다시 분석한 뒤 항목을 지워도 NeedsConfirm', () async {
    await yaml().writeAsString('version: 1\nservices:\n  - id: web\n    type: process\n    command: [npm, start]\n');
    final p = await repo.addProject(folder.path);
    await c.analyze(p);
    expect(c.stateOf(p), isA<Configured>());
    final emptied = await repo.updateProject(p.copyWith(config: p.config!.copyWith(services: const [])));
    expect(c.stateOf(emptied), isA<NeedsConfirm>());
  });

  test('exclude 를 못 써도 popoling.yaml 은 저장됐으니 Configured', () async {
    await Directory('${folder.path}/.git/info/exclude').create(recursive: true); // 파일 자리에 폴더 → 쓰기 실패
    final p = await repo.addProject(folder.path);
    await c.analyze(p);
    await c.confirm(p);
    expect(c.stateOf(p), isA<Configured>());
    expect(yaml().existsSync(), isTrue);
  });
}

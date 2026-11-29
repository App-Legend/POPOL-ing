import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_checks/src/screens/env_change_view.dart';
import 'package:popoling_checks/src/screens/env_tab.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_checks/src/env/env_file.dart';

const _id = 'my-team-project';

/// 파일을 실제로 읽지 않는 .env 확인(위젯 테스트용).
class _NoEnvFiles extends EnvFileOps {
  const _NoEnvFiles();
  @override
  Future<List<EnvFileStatus>> statuses(String folder, List<ServiceConfig> services) async => const [];
}

void main() {
  group('쉬운 이름', () {
    test('도구·Docker 이미지·Git 커밋', () {
      expect(changeLabel('node'), 'node 버전');
      expect(changeLabel('docker'), 'Docker 버전');
      expect(changeLabel('image:mysql'), 'Docker 이미지 mysql');
      expect(changeLabel('image:ghcr.io/team/api'), 'Docker 이미지 ghcr.io/team/api');
      expect(changeLabel('commit'), 'Git 커밋');
    });
  });

  group('되돌리는 방법', () {
    test('node 는 nvm 두 줄', () {
      final g = revertGuide(const EnvChange(name: 'node', before: '20.11.1', after: '22.3.0'))!;
      expect(g.commands, ['nvm install 20.11.1', 'nvm use 20.11.1']);
      expect(g.text, contains('nvm'));
    });

    test('Docker 이미지는 compose 파일 태그와 미리 받기', () {
      final g = revertGuide(const EnvChange(name: 'image:mysql', before: '8.0', after: '8.4'))!;
      expect(g.commands, ['docker pull mysql:8.0']);
      expect(g.text, contains('docker-compose.yml'));
    });

    test('Git 커밋은 바뀐 것 보기 → 되돌리기, 브랜치에서 빠져나간다는 주의', () {
      final g = revertGuide(const EnvChange(name: 'commit', before: 'a1b2c3d4e5f6', after: '0f9e8d7c6b5a'))!;
      expect(g.commands, ['git log --oneline a1b2c3d4e5f6..0f9e8d7c6b5a', 'git switch --detach a1b2c3d4e5f6']);
      expect(g.text, contains('git switch <브랜치 이름>'));
    });

    test('다른 도구는 명령 없이 안내, 그때 없던 것은 되돌릴 게 없다', () {
      final java = revertGuide(const EnvChange(name: 'java', before: '17.0.9', after: '21.0.1'))!;
      expect(java.commands, isEmpty);
      expect(java.text, contains('17.0.9'));
      expect(revertGuide(const EnvChange(name: 'image:redis', after: '7')), isNull);
    });
  });

  group('그대로 쓰기 추천', () {
    const requires = [CliRequirement('node', version: '>=20'), CliRequirement('java', version: '17')];

    test('지금 버전이 필요 버전에 맞을 때만', () {
      expect(keepRecommended(const EnvChange(name: 'node', before: '20.11.1', after: '22.3.0'), requires), isTrue);
      expect(keepRecommended(const EnvChange(name: 'java', before: '17.0.9', after: '21.0.1'), requires), isFalse);
      expect(keepRecommended(const EnvChange(name: 'node', before: '20.11.1'), requires), isFalse, reason: '지금은 없음');
      expect(keepRecommended(const EnvChange(name: 'commit', before: 'a', after: 'b'), requires), isFalse);
    });
  });

  group('환경 점검 탭', () {
    late FakeProjectRepository projects;
    setUp(() => projects = FakeProjectRepository.withSamples());

    Future<void> pump(WidgetTester tester, List<EnvChange> changes) async {
      tester.view.physicalSize = const Size(1280, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: EnvTab(
              projectId: _id,
              projects: projects,
              env: FakeEnvChecker(installed: {'node': '22.3.0', 'java': '17.0.9'}),
              ports: FakePortProbe(),
              runtime: FakeRuntimeQuery(),
              runner: FakeOrchestrator(projects),
              diff: FakeEnvDiff(projects, changes: {_id: changes}),
              envFiles: const _NoEnvFiles(),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    const changes = [
      EnvChange(name: 'node', before: '20.11.1', after: '22.3.0'),
      EnvChange(name: 'image:mysql', before: '8.0', after: '8.4'),
      EnvChange(name: 'commit', before: 'a1b2c3d4e5f6', after: '0f9e8d7c6b5a'),
    ];

    testWidgets('맨 위 "달라진 것 n" 알림과 [자세히 확인하기]', (tester) async {
      await pump(tester, changes);
      expect(find.text('달라진 것 3'), findsOneWidget);
      expect(find.text('자세히 확인하기'), findsOneWidget);
      await tester.tap(find.text('자세히 확인하기'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('달라진 것이 없으면 알림이 없다', (tester) async {
      await pump(tester, const []);
      expect(find.textContaining('달라진 것 '), findsNothing);
      expect(find.text('자세히 확인하기'), findsNothing);
      expect(find.text('마지막으로 성공했을 때와 같아요.'), findsOneWidget);
    });

    testWidgets('쉬운 이름과 추천 조치, 그대로 쓰기·되돌리기를 펼친다', (tester) async {
      await pump(tester, changes);
      expect(find.text('node 버전'), findsOneWidget);
      expect(find.text('Docker 이미지 mysql'), findsOneWidget);
      expect(find.text('Git 커밋'), findsOneWidget);
      expect(find.text('22.3.0 그대로 쓰기 · 추천'), findsOneWidget);
      expect(find.text('8.4 그대로 쓰기'), findsOneWidget, reason: '이미지는 추천하지 않는다');

      await tester.tap(find.text('22.3.0 그대로 쓰기 · 추천'));
      await tester.pumpAndSettle();
      expect(find.textContaining('아무것도 바꾸지 않아요'), findsOneWidget);

      await tester.tap(find.text('20.11.1로 되돌리기'));
      await tester.pumpAndSettle();
      expect(find.text('nvm install 20.11.1'), findsOneWidget);
      expect(find.text('nvm use 20.11.1'), findsOneWidget);
      expect(find.text('복사'), findsNWidgets(2));
      expect(find.textContaining('아무것도 바꾸지 않아요'), findsNothing, reason: '한 번에 하나만 펼친다');
    });
  });
}

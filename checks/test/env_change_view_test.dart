import 'package:material_ui/material_ui.dart';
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

  group('읽기 쉬운 버전·메모', () {
    test('버전 조건', () {
      expect(versionLabel('>=20'), '20 이상');
      expect(versionLabel('>=18 <21'), '18 이상 21 미만');
      expect(versionLabel('17'), '17');
      expect(versionLabel('^18.2'), '^18.2', reason: '모르는 모양은 그대로');
    });

    test('메모', () {
      const requires = [CliRequirement('node', version: '>=20'), CliRequirement('java', version: '17')];
      expect(changeMemo(const EnvChange(name: 'java', before: '17.0.9', after: '21.0.1'), requires), '필요한 버전(17)과 맞지 않아요. 되돌려 보세요.');
      expect(changeMemo(const EnvChange(name: 'go', before: '1.21', after: '1.22'), requires), '실행이 실패하면 되돌려 보세요.');
      expect(changeMemo(const EnvChange(name: 'image:redis', after: '7'), requires), '마지막 성공 때는 없었어요.');
      expect(changeMemo(const EnvChange(name: 'commit', before: 'a', after: 'b'), requires), '마지막 성공 뒤로 코드가 바뀌었어요.');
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

    testWidgets('맨 위 "달라진 것 n" 알림의 [자세히 확인하기]를 누르면 상세 표가 펼쳐지고 [접기]로 닫는다', (tester) async {
      await pump(tester, changes);
      expect(find.text('달라진 것 3'), findsOneWidget);
      expect(find.byType(EnvChangeTable), findsNothing, reason: '처음에는 접혀 있다');

      await tester.tap(find.text('자세히 확인하기'));
      await tester.pumpAndSettle();
      expect(find.byType(EnvChangeTable), findsOneWidget);
      expect(find.text('자세히 확인하기'), findsNothing);

      await tester.tap(find.text('접기'));
      await tester.pumpAndSettle();
      expect(find.byType(EnvChangeTable), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('달라진 것이 없으면 알림이 없다', (tester) async {
      await pump(tester, const []);
      expect(find.textContaining('달라진 것 '), findsNothing);
      expect(find.text('자세히 확인하기'), findsNothing);
      expect(find.byType(EnvChangeTable), findsNothing);
    });

    testWidgets('맨 위 알림에 무엇이 달라졌는지 짧은 이름으로', (tester) async {
      await pump(tester, changes);
      expect(find.textContaining('node · mysql 이미지 · Git 커밋'), findsOneWidget);
    });

    testWidgets('표: 항목·지금·마지막 성공 때·메모, [자세히]를 누르면 그대로 쓰기·되돌리고 싶다면을 펼친다', (tester) async {
      await pump(tester, changes);
      await tester.tap(find.text('자세히 확인하기'));
      await tester.pumpAndSettle();
      for (final h in ['항목', '지금', '마지막 성공 때', '메모', '바꾸는 방법']) {
        expect(find.text(h), findsOneWidget);
      }
      expect(find.text('node 버전'), findsOneWidget);
      expect(find.text('Docker 이미지 mysql'), findsOneWidget);
      expect(find.text('Git 커밋'), findsOneWidget);
      expect(find.text('20.11.1'), findsOneWidget);
      expect(find.text('필요한 버전(20 이상)은 맞아요. 그대로 써도 돼요.'), findsOneWidget);
      expect(find.text('docker-compose.yml 에서 image: mysql:8.0 로 되돌릴 수 있어요.'), findsOneWidget);
      expect(find.textContaining('그대로 쓰기'), findsNothing, reason: '접혀 있다');

      await tester.tap(find.byKey(const ValueKey('detail-node')));
      await tester.pumpAndSettle();
      expect(find.text('22.3.0 그대로 쓰기'), findsOneWidget);
      expect(find.text('추천'), findsOneWidget);
      expect(find.textContaining('아무것도 바꾸지 않아도 돼요'), findsOneWidget);
      expect(find.textContaining('20.11.1로 되돌리고 싶다면'), findsOneWidget);
      expect(find.text('nvm install 20.11.1'), findsOneWidget);
      expect(find.text('nvm use 20.11.1'), findsOneWidget);
      expect(find.text('복사'), findsNWidgets(2));
      expect(find.text('안내 접기'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('detail-image:mysql')));
      await tester.pumpAndSettle();
      expect(find.text('8.4 그대로 쓰기'), findsOneWidget);
      expect(find.text('추천'), findsOneWidget, reason: '이미지는 추천하지 않는다');
      expect(find.text('docker pull mysql:8.0'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('detail-node')));
      await tester.pumpAndSettle();
      expect(find.text('22.3.0 그대로 쓰기'), findsNothing, reason: '다시 누르면 접힌다');
      expect(tester.takeException(), isNull);
    });
  });
}

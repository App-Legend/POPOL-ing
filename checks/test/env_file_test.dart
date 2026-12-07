import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_checks/src/env/env_file.dart';
import 'package:popoling_checks/src/screens/env_tab.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/models.dart';

void main() {
  late Directory temp;
  setUp(() async => temp = await Directory.systemTemp.createTemp('env_file_test'));
  tearDown(() => temp.delete(recursive: true));

  Future<void> write(String path, String text) async {
    final f = File('${temp.path}/$path');
    await f.parent.create(recursive: true);
    await f.writeAsString(text);
  }

  String read(String path) => File('${temp.path}/$path').readAsStringSync();

  group('예시 파일 찾기', () {
    test('.env 옆의 .example → .sample → .template 순서', () async {
      await write('api/.env.template', 't');
      await write('api/.env.sample', 's');
      expect(await findExample(temp.path, 'api/.env'), 'api/.env.sample');
      await write('api/.env.example', 'e');
      expect(await findExample(temp.path, './api/.env'), 'api/.env.example');
    });

    test('.env.local 이면 .env.local.example 먼저, 없으면 .env.example', () async {
      await write('.env.example', 'e');
      expect(await findExample(temp.path, '.env.local'), '.env.example');
      await write('.env.local.example', 'le');
      expect(await findExample(temp.path, '.env.local'), '.env.local.example');
    });

    test('없으면 null', () async {
      expect(await findExample(temp.path, '.env'), isNull);
    });
  });

  group('상태', () {
    test('항목마다 있음·없음·예시, 같은 파일은 한 줄로 묶는다', () async {
      await write('.env', 'A=1');
      await write('api/.env.example', 'DB_PASSWORD=');
      final rows = await envFileStatuses(temp.path, const [
        ProcessService(id: 'web', command: ['x'], envFile: './.env'),
        ProcessService(id: 'worker', command: ['x'], envFile: '.env'),
        ProcessService(id: 'api', command: ['x'], envFile: 'api/.env'),
        ProcessService(id: 'bot', command: ['x'], envFile: 'bot/.env'),
        ProcessService(id: 'no-env', command: ['x']),
      ]);
      expect(rows.map((r) => (r.path, r.services.join(','), r.exists, r.example)), [
        ('.env', 'web,worker', true, null),
        ('api/.env', 'api', false, 'api/.env.example'),
        ('bot/.env', 'bot', false, null),
      ]);
    });

    test('폴더 밖을 가리키면 outside', () async {
      final rows = await envFileStatuses(temp.path, const [ProcessService(id: 'a', command: ['x'], envFile: '../secret/.env')]);
      expect(rows.single.outside, isTrue);
      expect(rows.single.example, isNull);
    });
  });

  group('복사', () {
    test('예시를 바이트 그대로 복사한다', () async {
      await write('api/.env.example', 'DB_PASSWORD=\nAPI_KEY=your-key\n');
      final r = await copyEnvExample(temp.path, example: 'api/.env.example', target: 'api/.env');
      expect(r, isA<EnvCopied>());
      expect(read('api/.env'), 'DB_PASSWORD=\nAPI_KEY=your-key\n');
    });

    test('이미 있으면 절대 덮어쓰지 않는다', () async {
      await write('.env.example', 'DB_PASSWORD=');
      await write('.env', 'DB_PASSWORD=real-secret');
      final r = await copyEnvExample(temp.path, example: '.env.example', target: '.env');
      expect(r, isA<EnvAlreadyExists>());
      expect(read('.env'), 'DB_PASSWORD=real-secret');
    });

    test('쓰다가 실패하면 방금 만든 빈 파일을 지우고 실패로 알린다(#259)', () async {
      await write('.env.example', 'DB_PASSWORD=');
      final r = await copyEnvExample(temp.path,
          example: '.env.example', target: '.env', write: (_, _) async => throw const FileSystemException('disk full'));
      expect(r, isA<EnvCopyFailed>());
      expect(File('${temp.path}/.env').existsSync(), isFalse, reason: '빈 .env 가 남으면 다음 점검에서 있는 것으로 본다');
    });

    test('폴더 밖 경로는 하지 않는다', () async {
      await write('.env.example', 'x');
      expect(await copyEnvExample(temp.path, example: '.env.example', target: '../.env'), isA<EnvOutside>());
      expect(await copyEnvExample(temp.path, example: '/etc/passwd', target: '.env'), isA<EnvOutside>());
      expect(await copyEnvExample(temp.path, example: r'C:\x\.env.example', target: '.env'), isA<EnvOutside>());
      expect(File('${temp.path}/.env').existsSync(), isFalse);
    });

    test('insidePath', () {
      expect(insidePath('/p', 'a/../b/.env'), '/p${Platform.pathSeparator}b${Platform.pathSeparator}.env');
      expect(insidePath('/p', 'a/../../.env'), isNull);
      expect(insidePath('/p', ''), isNull);
    });
  });

  group('환경 점검 탭', () {
    const folder = '/projects/shop';

    Future<String> pump(WidgetTester tester, _MemoryEnvFiles ops, List<ServiceConfig> services) async {
      final repo = FakeProjectRepository(existingFolders: [folder])..addFolder(folder, config: ProjectConfig(services: services));
      final id = (await repo.addProject(folder)).id;
      tester.view.physicalSize = const Size(1280, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: EnvTab(
              projectId: id,
              projects: repo,
              env: FakeEnvChecker(),
              ports: FakePortProbe(),
              runtime: FakeRuntimeQuery(),
              runner: FakeOrchestrator(repo),
              envFiles: ops,
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      return id;
    }

    testWidgets('envFile 을 쓰는 항목이 없으면 칸이 없다', (tester) async {
      await pump(tester, _MemoryEnvFiles({}), const [ProcessService(id: 'web', command: ['x'])]);
      expect(find.text('.env 파일'), findsNothing);
    });

    testWidgets('없으면 [예시 파일 복사해서 만들기] → 확인 창 [취소]는 아무것도 안 한다 → 복사하면 있어요', (tester) async {
      final ops = _MemoryEnvFiles({'api/.env.example': 'DB_PASSWORD=\n'});
      await pump(tester, ops, const [ProcessService(id: 'api', command: ['x'], envFile: 'api/.env')]);

      expect(find.text('.env 파일'), findsOneWidget);
      expect(find.text('없음 1'), findsOneWidget);
      expect(find.text('api/.env.example 에서 복사'), findsOneWidget);

      await tester.tap(find.text('예시 파일 복사해서 만들기'));
      await tester.pumpAndSettle();
      expect(find.text('복사해서 만들기'), findsOneWidget);
      await tester.tap(find.text('취소'));
      await tester.pumpAndSettle();
      expect(ops.copies, isEmpty);

      await tester.tap(find.text('예시 파일 복사해서 만들기'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('복사해서 만들기'));
      await tester.pumpAndSettle();

      expect(ops.copies, [('api/.env.example', 'api/.env')]);
      expect(find.text('모두 있어요'), findsOneWidget);
      expect(find.textContaining('안에 있는 값을 실제 값으로'), findsOneWidget);
      expect(find.textContaining('DB_PASSWORD'), findsNothing, reason: '값·내용을 화면에 보여 주지 않는다');
    });

    testWidgets('예시 파일도 없으면 직접 만들라고 안내한다', (tester) async {
      await pump(tester, _MemoryEnvFiles({}), const [ProcessService(id: 'bot', command: ['x'], envFile: '.env')]);
      expect(find.textContaining('예시 파일도 없어요'), findsOneWidget);
      expect(find.text('예시 파일 복사해서 만들기'), findsNothing);
    });
  });
}

/// 파일 대신 메모리에 두는 .env 확인·복사(위젯 테스트는 실제 파일 읽기를 기다리지 못해서).
class _MemoryEnvFiles extends EnvFileOps {
  _MemoryEnvFiles(Map<String, String> files) : files = {...files};
  final Map<String, String> files;
  final copies = <(String, String)>[];

  @override
  Future<List<EnvFileStatus>> statuses(String folder, List<ServiceConfig> services) async => [
        for (final s in services.whereType<ProcessService>())
          if (s.envFile case final path?)
            EnvFileStatus(
              path: path,
              services: [s.id],
              exists: files.containsKey(path),
              example: files.containsKey(path) ? null : (files.containsKey('$path.example') ? '$path.example' : null),
            ),
      ];

  @override
  Future<EnvCopyResult> copy(String folder, {required String example, required String target}) async {
    if (files.containsKey(target)) return const EnvAlreadyExists();
    files[target] = files[example]!;
    copies.add((example, target));
    return const EnvCopied();
  }
}

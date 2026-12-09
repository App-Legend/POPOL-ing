import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';
import 'package:popoling_core/testing.dart';
import 'package:popoling_runner/src/orchestrator/runner_project_secrets.dart';

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('project_secrets_test'));
  tearDown(() => tmp.deleteSync(recursive: true));

  Project project(String id, String folder, List<ServiceConfig> services) => Project(
        id: id,
        name: id,
        folderPath: folder,
        registeredAt: DateTime(2026, 12, 9),
        config: ProjectConfig(services: services),
      );

  RunnerProjectSecrets secretsWith(List<Project> projects) =>
      RunnerProjectSecrets(projects: () => FakeProjectRepository(projects: projects));

  String folder(String name) => (Directory('${tmp.path}${Platform.pathSeparator}$name')..createSync(recursive: true)).path;

  group('RunnerProjectSecrets', () {
    projectSecretsContract(() async {
      final withEnv = folder('with-env');
      File('$withEnv${Platform.pathSeparator}.env').writeAsStringSync('DB_PASSWORD=hunter2-db\nAPI_TOKEN="tok-abc123"\n');
      final noEnv = folder('no-env');
      return ProjectSecretsFixture(
        secrets: secretsWith([
          project('with-env', withEnv, [const ProcessService(id: 'api', command: ['node', 'a.js'], envFile: './.env')]),
          // envFile 을 적었지만 파일이 없다. 건너뛴다.
          project('no-env', noEnv, [const ProcessService(id: 'web', command: ['node', 'b.js'], envFile: './.env')]),
        ]),
        projectId: 'with-env',
        values: {'hunter2-db', 'tok-abc123'},
        noEnvProjectId: 'no-env',
      );
    });

    test('여러 항목의 .env 를 합치고, 프로젝트 폴더 밖 .env 는 읽지 않는다', () async {
      final root = folder('multi');
      Directory('$root${Platform.pathSeparator}backend').createSync();
      File('$root${Platform.pathSeparator}backend${Platform.pathSeparator}.env').writeAsStringSync('SECRET_KEY=backend-secret\n');
      File('$root${Platform.pathSeparator}.env').writeAsStringSync('BOT_TOKEN=bot-token-value\n');
      File('${tmp.path}${Platform.pathSeparator}outside.env').writeAsStringSync('LEAK=outside-value\n');
      final secrets = secretsWith([
        project('multi', root, [
          const ProcessService(id: 'api', command: ['node'], envFile: './backend/.env'),
          const ProcessService(id: 'bot', command: ['node'], envFile: './.env'),
          const ProcessService(id: 'evil', command: ['node'], envFile: '../outside.env'),
        ]),
      ]);
      expect(await secrets.valuesOf('multi'), {'backend-secret', 'bot-token-value'});
    });
  });
}

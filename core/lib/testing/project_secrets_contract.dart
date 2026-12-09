import 'package:flutter_test/flutter_test.dart';

import '../contracts/project_secrets.dart';
import '../models/errors.dart';

/// [projectSecretsContract] 가 테스트마다 받는 준비물.
class ProjectSecretsFixture {
  ProjectSecretsFixture({
    required this.secrets,
    required this.projectId,
    required this.values,
    required this.noEnvProjectId,
    this.unknownProjectId = 'no-such-project',
  });

  final ProjectSecrets secrets;

  /// `.env` 에 [values] 가 든 프로젝트.
  final String projectId;
  final Set<String> values;

  /// 등록은 됐지만 읽을 `.env` 가 없는 프로젝트.
  final String noEnvProjectId;

  final String unknownProjectId;
}

/// [ProjectSecrets] 구현이 계약을 지키는지 확인하는 테스트 묶음. [setUp] 은 테스트마다 불린다.
void projectSecretsContract(Future<ProjectSecretsFixture> Function() setUp) {
  test('.env 값을 돌려준다', () async {
    final f = await setUp();
    expect(await f.secrets.valuesOf(f.projectId), containsAll(f.values));
  });

  test('.env 가 없으면 빈 집합, 없는 프로젝트면 ProjectNotFoundException', () async {
    final f = await setUp();
    expect(await f.secrets.valuesOf(f.noEnvProjectId), isEmpty);
    await expectLater(f.secrets.valuesOf(f.unknownProjectId), throwsA(isA<ProjectNotFoundException>()));
  });
}

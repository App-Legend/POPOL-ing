import '../contracts/project_repository.dart';
import '../contracts/project_secrets.dart';

/// [ProjectSecrets] 의 가짜 구현. [values] 에 없는 프로젝트는 `.env` 값이 없는 것(빈 집합)으로 친다.
/// ```dart
/// final secrets = FakeProjectSecrets(FakeProjectRepository.withSamples(), values: {
///   'my-team-project': {'hunter2-db-password'},
/// });
/// ```
class FakeProjectSecrets implements ProjectSecrets {
  FakeProjectSecrets(this._projects, {Map<String, Set<String>> values = const {}}) : _values = {...values};

  final ProjectRepository _projects;
  final Map<String, Set<String>> _values;

  @override
  Future<Set<String>> valuesOf(String projectId) async {
    await _projects.getProject(projectId); // 없으면 ProjectNotFoundException
    return Set.unmodifiable(_values[projectId] ?? const <String>{});
  }
}

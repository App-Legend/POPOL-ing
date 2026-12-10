import '../models/errors.dart';

/// 프로젝트 `.env` 에 든 값 목록(#225). AI 로 보낼 내용에서 이 값을 가리는 데 쓴다.
///
/// - 진짜 구현: A (`runner/`, 로그를 가릴 때와 같은 방식으로 `.env` 를 읽는다)
/// - 쓰는 곳: D(`ai/` AI-01 프로젝트 파악·AI-04 코드 점검). `ai/` 는 `.env` 를 직접 읽지 않는다.
///
/// 지켜야 할 약속. `package:popoling_core/testing.dart` 의 [projectSecretsContract] 로 확인한다.
/// - 값은 로그·화면에 쓰지 않는다. 가리는 데만 쓴다.
/// - 항목의 `envFile` 만 읽는다. 파일이 없거나 못 읽거나 프로젝트 폴더 밖이면 그 파일만 건너뛴다(보내기가 멈추지 않게).
abstract interface class ProjectSecrets {
  /// 그 프로젝트 항목들의 `envFile` 에 든 값. 읽을 `.env` 가 없으면 빈 집합.
  /// 없는 프로젝트면 [ProjectNotFoundException].
  Future<Set<String>> valuesOf(String projectId);
}

import '../models/errors.dart';
import '../models/project_scan.dart';

/// AI-04 코드 점검 전에 앱이 프로젝트 파일을 규칙으로 훑는다("앱이 확인" 줄, 보낼 파일 고르기).
///
/// - 진짜 구현: C (`checks/`)
/// - 쓰는 곳: D(화면 8 코드 점검의 "앱이 확인" 줄과 보내기 전 확인 창)
///
/// 지켜야 할 약속. `package:popoling_core/testing.dart` 의 [projectScanContract] 로 확인한다.
/// 1. 내 컴퓨터에서 읽기만 한다. 아무 데도 보내지 않고, 명령을 실행하지 않는다. 프로젝트 폴더 밖은 읽지 않는다.
///    예외 하나: 추적 중인 `.env` 를 찾으려고 `git ls-files` 만 부른다(#260). 저장소를 바꾸지 않고,
///    목록은 프로젝트 폴더 안 것만 받는다. git 은 위 폴더의 `.git` 을 읽을 수 있다.
/// 2. `.git` 폴더, `.gitignore` 에 적힌 것, `.env`·`.env.*`(예시 파일 빼고)는 세지도 고르지도 않는다.
/// 3. 비밀값은 위치(파일·줄)만 담고 값은 담지 않는다.
/// 4. 보낼 파일은 [ScanReport.maxFilesToSend] 개 이하, 설정 파일 → 시작 파일 → 큰 파일 순.
/// 5. 없는 프로젝트면 [ProjectNotFoundException]. 폴더가 없거나 읽을 수 없는 파일은 건너뛰고 예외를 내지 않는다.
abstract interface class ProjectScan {
  /// 프로젝트 [projectId] 의 폴더를 훑는다.
  Future<ScanReport> scan(String projectId);
}

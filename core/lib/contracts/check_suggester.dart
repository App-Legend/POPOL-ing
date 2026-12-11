import '../models/check_config.dart';
import '../models/check_suggestion.dart';
import '../models/probe.dart';
import '../models/project.dart';
import '../models/service_config.dart';

/// 헬스체크 검사 자동 채우기(#308).
///
/// - 진짜 구현: C (`checks/`) · 쓰는 곳: [검사할 주소 추가] 창
///
/// 지켜야 할 약속.
/// - 근거가 없는 경로는 지어내지 않는다. 파일을 못 읽어도 예외 없이 아는 만큼만 채운다.
/// - 프로젝트 폴더 밖과 `.env` 는 읽지 않는다.
/// - [tryOnce] 는 이 컴퓨터 주소로만 요청한다. 사용자가 누르지 않은 요청을 외부 서버로 보내지 않는다.
abstract interface class CheckSuggester {
  /// [project] 의 실행 항목 [service] 에 맞는 검사 제안.
  Future<CheckSuggestion> suggest(Project project, ServiceConfig service);

  /// [check] 를 한 번 확인해 본다. 이 컴퓨터가 아니거나 `${이름}` 이 든 값이면 보내지 않고 null.
  Future<ProbeResult?> tryOnce(CheckConfig check);
}

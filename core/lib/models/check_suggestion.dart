import 'check_config.dart';

/// 실행 항목 하나에 맞춰 채운 검사 제안(#308). `CheckSuggester.suggest` 의 결과. 저장 전의 초안이다.
class CheckSuggestion {
  const CheckSuggestion({required this.name, this.options = const [], this.note, this.portOnly = false});

  /// 제안하는 검사 이름. 예: `api 헬스`, `db 포트`. 이미 있는 이름인지는 부르는 쪽이 본다.
  final String name;

  /// 채울 값 후보. 첫 번째가 기본이고, 둘 이상이면 사용자가 고른다. 못 채우면 빈 목록.
  final List<CheckConfig> options;

  /// '포트만' 검사로 보는 항목인가. [options] 가 비었을 때 창이 어느 칸을 열지 정한다.
  final bool portOnly;

  /// 다 채우지 못한 이유. 화면에 그대로 보여줄 수 있는 짧은 문장. 다 채웠으면 null.
  final String? note;
}

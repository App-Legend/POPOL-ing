/// 설정 파일(popoling.yaml)에서 고쳐야 할 곳 하나.
class ConfigIssue {
  const ConfigIssue({required this.path, required this.message, this.line});

  /// 문제가 있는 위치. 예: `services[1].dependsOn[0]`. 파일 전체에 대한 문제면 빈 글자.
  final String path;

  /// 화면에 그대로 보여줄 안내 문장.
  final String message;

  /// popoling.yaml 의 줄 번호(1부터). 알 수 없으면 null.
  final int? line;

  /// 실행할 명령을 아직 확인받지 않았다는 표시(FR-13, #34). 고칠 곳이 아니라 확인할 것이다.
  ///
  /// 실행기는 설정 문제가 있으면 실행하지 않으므로 이것도 `Project.configIssues` 에 담는다(project 가 넣고 뺀다).
  /// 화면은 [isUnconfirmedCommands] 로 진짜 설정 오류와 나눠 보여 준다(카드의 "명령 확인 필요").
  static const unconfirmedCommands = ConfigIssue(path: '', message: '실행할 명령을 아직 확인하지 않았어요. [설정] 탭에서 명령을 확인해 주세요.');

  /// [unconfirmedCommands] 인가.
  bool get isUnconfirmedCommands => path.isEmpty && message == unconfirmedCommands.message;

  @override
  String toString() {
    final where = path.isEmpty ? '(파일 전체)' : path;
    return line == null ? '$where: $message' : '$where ($line번째 줄): $message';
  }
}

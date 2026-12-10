/// 환경 점검 대상 하나. popoling.yaml 의 `requires` 목록 한 칸이다.
///
/// ```yaml
/// requires:
///   - cli: node
///     version: ">=20"
///   - docker: true
///   - sdk: android
/// ```
sealed class Requirement {
  const Requirement();

  /// [ProjectConfig.fromMap] 이 읽는 requires 한 칸 모양으로 되돌린다.
  Map<String, Object?> toMap();
}

/// 설치돼 있어야 하는 명령줄 도구.
final class CliRequirement extends Requirement {
  const CliRequirement(this.cli, {this.version});

  /// 명령 이름. 예: `node`, `java`
  final String cli;

  /// 필요한 버전 범위. 예: `>=20`. null 이면 설치만 확인한다. 해석은 환경 점검(C)이 한다.
  final String? version;

  @override
  Map<String, Object?> toMap() => {'cli': cli, if (version != null) 'version': version};
}

/// Docker 데몬에 연결할 수 있어야 한다.
final class DockerRequirement extends Requirement {
  const DockerRequirement();

  @override
  Map<String, Object?> toMap() => {'docker': true};
}

/// 이 컴퓨터에 깔려 있어야 하는 개발 키트. 명령 하나로는 확인할 수 없는 것이다(#306).
///
/// 점검 방법은 환경 점검(C)이 정한다. Android SDK 는 SDK 폴더, Xcode 는 macOS 에서만 본다.
final class SdkRequirement extends Requirement {
  const SdkRequirement(this.kind);

  /// [android]·[xcode] 중 하나. 다른 값은 `popoling.yaml` 을 읽을 때 걸러낸다.
  final String kind;

  static const android = 'android';
  static const xcode = 'xcode';
  static const kinds = {android, xcode};

  @override
  Map<String, Object?> toMap() => {'sdk': kind};
}

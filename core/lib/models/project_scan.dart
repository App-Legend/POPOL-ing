/// AI-04 코드 점검의 "앱이 확인" 줄과 보낼 파일. `ProjectScan.scan` 의 결과(기획서 §2 '코드 점검').
///
/// 경로는 모두 프로젝트 폴더 기준 상대 경로이고 `/` 로 잇는다. 예: `config/application.yml`
library;

/// 비밀값처럼 보이는 줄 하나의 위치. **값은 담지 않는다.**
class SecretLine {
  const SecretLine({required this.path, required this.line});

  final String path;

  /// 1 부터 센다.
  final int line;

  @override
  bool operator ==(Object other) => other is SecretLine && other.path == path && other.line == line;

  @override
  int get hashCode => Object.hash(path, line);

  @override
  String toString() => '$path:$line';
}

/// 보낼 파일을 고른 이유. 이 순서대로 고른다(기획서 §16 의 10번).
enum ScanFileReason {
  /// 설정 파일. 예: `package.json`, `application.yml`, `docker-compose.yml`, `popoling.yaml`
  config,

  /// 프로그램 시작 파일. 예: `src/main.js`, `main.dart`, `app.py`
  entry,

  /// 남은 자리를 줄 수가 많은 파일부터 채운다.
  large,
}

/// AI-04 로 보낼 파일 하나.
///
/// [text] 는 원문 그대로다. 비밀값처럼 보이는 줄을 `●●●` 로 가리는 것은 보내는 쪽(D 의 보내기 단계)이 한다.
class ScanFile {
  const ScanFile({required this.path, required this.text, required this.reason, this.truncated = false});

  final String path;

  /// 파일 내용. [ScanReport.maxLinesPerFile] 줄을 넘으면 앞부분만 담고 [truncated] 가 true.
  final String text;

  final ScanFileReason reason;

  /// 앞부분만 담았는가.
  final bool truncated;
}

/// 프로젝트 한 번 훑은 결과. 내 컴퓨터에서만 규칙으로 세고, 아무 데도 보내지 않는다.
///
/// 셀 때 빼는 것: `.git` 폴더, `.gitignore` 에 적힌 파일·폴더, `.gitignore` 가 없어도 `.env`·`.env.*`
/// (`.env.example` 같은 예시 파일은 센다). 뺀 파일은 아래 어느 목록에도 나오지 않는다.
class ScanReport {
  const ScanReport({
    required this.projectId,
    required this.scannedAt,
    this.secretLines = const [],
    this.gitignoreHasEnv = false,
    this.largeFiles = const [],
    this.longFiles = const [],
    this.readmeHasRunSteps = false,
    this.testFileCount = 0,
    this.hasCi = false,
    this.filesToSend = const [],
    this.truncated = false,
    this.trackedEnvFiles = const [],
  });

  /// [largeFiles] 기준(10MB 넘음).
  static const largeFileBytes = 10 * 1024 * 1024;

  /// [longFiles] 기준(600줄 넘음).
  static const longFileLines = 600;

  /// [filesToSend] 의 최대 개수.
  static const maxFilesToSend = 5;

  /// 보낼 파일 하나에 담는 최대 줄 수. 무료 사용량을 아끼려고.
  static const maxLinesPerFile = 1000;

  final String projectId;
  final DateTime scannedAt;

  // 설정·환경 및 비밀값

  /// 비밀값처럼 보이는 줄의 위치. 파일·줄 순서.
  final List<SecretLine> secretLines;

  /// `.gitignore` 가 `.env` 를 빼는가. `.gitignore` 가 없으면 false.
  final bool gitignoreHasEnv;

  /// git 이 지금 추적 중인 `.env` 류 파일(예시 파일 빼고). `.gitignore` 에 적어도 계속 올라간다.
  /// git 저장소가 아니거나 git 을 부를 수 없으면 빈 목록.
  final List<String> trackedEnvFiles;

  // 코드 품질·유지보수성

  /// [largeFileBytes] 넘는 파일.
  final List<String> largeFiles;

  /// [longFileLines] 넘는 글자 파일.
  final List<String> longFiles;

  // 문서·테스트·릴리스 준비도

  /// README 에 실행 방법(실행·시작·설치·usage 같은 제목이나 명령 줄)이 있는가.
  final bool readmeHasRunSteps;

  /// 테스트 파일 수. 예: `test/` 아래 파일, `*_test.dart`, `*.test.js`, `test_*.py`
  final int testFileCount;

  /// CI 설정이 있는가. 예: `.github/workflows/*.yml`, `.gitlab-ci.yml`
  final bool hasCi;

  // AI 가 볼 것

  /// AI-04 로 보낼 파일. [maxFilesToSend] 개 이하, [ScanFileReason] 순서.
  final List<ScanFile> filesToSend;

  /// 파일이 너무 많아 다 훑지 못하고 멈췄는가. true 면 위 숫자·목록은 멈추기 전까지 센 것이다.
  final bool truncated;
}

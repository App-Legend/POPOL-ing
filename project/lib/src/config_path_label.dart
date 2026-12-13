/// 설정 파일의 위치(예: `services[0].dependsOn`)를 화면의 칸 이름으로 바꾼다(#56).
///
/// 설정 탭의 칸은 "먼저 시작할 항목" 처럼 한글 라벨로 보이는데, 오류가 `dependsOn` 처럼
/// 파일의 키 이름으로 나오면 어디를 고치는지 바로 알 수 없어서, 칸 이름과 같게 맞춘다.
/// 모르는 키는 원래 이름을 그대로 둔다(정보를 잃지 않으려고).
String whereInConfig(String path) {
  final head = RegExp(r'^(\w+)\[(\d+)\]').firstMatch(path);
  if (head == null) return path; // 맨 위 키(예: `servces` 오타)는 원래 이름 그대로
  final kind = _headLabel(head.group(1)!);
  final index = int.parse(head.group(2)!) + 1;
  final rest = path.substring(head.end);
  final labels = [
    '$index번째 $kind',
    for (final m in RegExp(r'\.([A-Za-z_]\w*)').allMatches(rest)) _keyLabel(m.group(1)!),
  ];
  return labels.join(' · ');
}

String _headLabel(String head) => switch (head) {
      'services' => '항목',
      'requires' => '도구',
      'checks' => '검사',
      _ => head,
    };

String _keyLabel(String key) => switch (key) {
      'id' => '이름',
      'type' => '종류',
      'dependsOn' => '먼저 시작할 항목',
      'ready' => '준비 확인',
      'command' => '명령',
      'cwd' => '실행할 폴더',
      'env' => '환경변수',
      'envFile' => '비밀값 파일',
      'ports' => '포트',
      'stopTimeout' => '중지 대기',
      'file' => 'Docker Compose 파일',
      'services' => 'Docker Compose 서비스',
      'timeout' => '최대 시간',
      'interval' => '확인 간격',
      'port' => '포트',
      'host' => '연결할 곳',
      'url' => '주소',
      'expectStatus' => '응답 코드',
      'pattern' => '로그 글자',
      'summary' => '한 줄 설명',
      'stack' => '기술',
      'links' => '링크',
      'repo' => '저장소',
      'memo' => '메모',
      'cli' => '도구 이름',
      'version' => '필요 버전',
      'docker' => 'Docker',
      'sdk' => 'SDK',
      'name' => '이름',
      _ => key,
    };

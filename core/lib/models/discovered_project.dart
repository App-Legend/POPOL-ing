/// 이 PC에서 찾은 프로젝트 후보 하나(FR-22).
class DiscoveredProject {
  const DiscoveredProject({required this.folderPath, required this.name, this.markers = const [], this.registeredId});

  final String folderPath;

  /// 폴더 이름.
  final String name;

  /// 찾은 근거 파일·폴더 이름. 예: `['.git', 'package.json']`
  final List<String> markers;

  /// 이미 등록돼 있으면 그 프로젝트 ID. 화면에 "이미 등록됨"으로 보이고 고를 수 없다.
  final String? registeredId;
}

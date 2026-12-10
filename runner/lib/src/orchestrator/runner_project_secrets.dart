import 'dart:io';

import 'package:popoling_core/contracts.dart';

import 'env_file.dart';

/// [ProjectSecrets] 의 진짜 구현(#225). 실행할 때 로그를 가리는 값과 같은 것(항목 `envFile` 의 값)을 돌려준다.
///
/// 값은 로그·화면에 쓰지 않는다. 파일이 없거나 못 읽거나 프로젝트 폴더 밖이면 그 파일만 건너뛴다.
class RunnerProjectSecrets implements ProjectSecrets {
  RunnerProjectSecrets({required this.projects});

  final ProjectRepository Function() projects;

  @override
  Future<Set<String>> valuesOf(String projectId) async {
    final project = await projects().getProject(projectId); // 없으면 ProjectNotFoundException
    final values = <String>{};
    for (final service in project.config?.services ?? const <ServiceConfig>[]) {
      if (service case ProcessService(envFile: final envFile?)) {
        final path = _inside(project.folderPath, envFile);
        if (path == null) continue;
        try {
          values.addAll(readEnvFile(path).values.where((v) => v.isNotEmpty));
        } on FileSystemException {
          continue;
        }
      }
    }
    return values;
  }

  /// [relative] 가 [folder] 안이면 실제 경로, 밖이거나 없으면 null. 실행기(`RunnerOrchestrator._inside`)와 같은 규칙.
  static String? _inside(String folder, String relative) {
    try {
      final root = Directory(folder).resolveSymbolicLinksSync();
      final path = File('$root${Platform.pathSeparator}$relative').resolveSymbolicLinksSync();
      return path == root || path.startsWith('$root${Platform.pathSeparator}') ? path : null;
    } on FileSystemException {
      return null;
    }
  }
}

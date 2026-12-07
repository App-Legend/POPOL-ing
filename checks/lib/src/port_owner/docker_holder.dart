import 'dart:convert';
import 'dart:io';

import '../env/cli_location.dart';

/// 포트를 열어 둔 Docker 컨테이너 하나. [composeFiles]·[service] 는 compose 로 띄운 것이 아니면 비어 있다.
typedef DockerHolder = ({String name, String composeProject, String service, List<String> composeFiles});

/// 포트를 쓰는 컨테이너를 알아내는 함수. 모르면 null.
typedef DockerHolderLookup = Future<DockerHolder?> Function(int port);

/// Docker 에 [port] 를 쓰는 컨테이너를 묻는다. 아무것도 바꾸지 않는다. 확인하지 못하면 null.
Future<DockerHolder?> dockerHolder(int port) async {
  try {
    final r = await Process.run(
      locateCliForPlatform('docker') ?? 'docker',
      [
        'ps',
        '--filter', 'publish=$port',
        '--format',
        '{{.Names}}\t{{.Label "com.docker.compose.project"}}\t{{.Label "com.docker.compose.service"}}\t'
            '{{.Label "com.docker.compose.project.config_files"}}',
      ],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    ).timeout(const Duration(seconds: 3));
    return r.exitCode == 0 ? parseDockerHolder('${r.stdout}') : null;
  } on Exception {
    return null;
  }
}

/// [dockerHolder] 의 출력 첫 줄을 읽는다.
DockerHolder? parseDockerHolder(String output) {
  final cols = output.trim().split('\n').first.split('\t');
  if (cols.first.trim().isEmpty) return null;
  String at(int i) => i < cols.length ? cols[i].trim() : '';
  return (
    name: at(0),
    composeProject: at(1),
    service: at(2),
    composeFiles: [for (final f in at(3).split(',')) if (f.isNotEmpty) f],
  );
}

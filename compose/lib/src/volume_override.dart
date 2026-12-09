import 'dart:convert';
import 'dart:io';

import 'docker_cli.dart';

/// 포폴링은 `-p popoling-<프로젝트>` 로 compose 를 띄워 볼륨 이름도 `popoling-<프로젝트>_<볼륨>` 이 된다.
/// 그러면 터미널에서 쓰던 `<폴더>_<볼륨>` 의 데이터가 안 보여서(데이터가 비어 보인다), 볼륨 이름만 터미널과 같게 덮어쓰는 파일을 만든다.
/// 컨테이너·네트워크 이름과 소유 규칙은 그대로다. compose 파일은 건드리지 않는다.
///
/// [composeFile] 의 `config`(프로젝트 이름 없이)가 알려 주는 볼륨 이름이 터미널이 쓰는 이름이다.
/// 이미 있는 볼륨은 `external` 로 가리키고, 아직 없으면 같은 이름으로 만들게 한다(나중에 터미널에서 켜도 같은 데이터).
/// 덮어쓸 볼륨이 없거나 확인하지 못하면 null: 이전처럼 `popoling-` 볼륨을 쓴다.
///
/// [refresh] 가 true 면(시작할 때) 볼륨이 지금 있는지 다시 읽는다. 그 사이 compose 파일의 볼륨을 바꿨거나 터미널에서 볼륨을 지웠어도 맞는다.
/// 멈추기·상태 확인은 상태를 자주 읽으니 마지막으로 읽은 것을 쓴다.
Future<String?> volumeOverrideFile(DockerCli docker, {required String composeFile, required String folder, required String projectId, bool refresh = false}) async {
  if (refresh) _cache.remove(composeFile);
  final content = await _content(docker, composeFile, folder);
  if (content == null || content.isEmpty) return null;
  final dir = Directory('${Directory.systemTemp.path}${Platform.pathSeparator}popoling-compose');
  final file = File('${dir.path}${Platform.pathSeparator}${_safe(projectId)}-${_stableHash(composeFile)}.json');
  // 임시 폴더는 OS 가 비울 수 있고, 켜 둔 동안 이 파일이 없으면 멈추기·상태 확인이 실패한다. 없거나 내용이 다르면 다시 쓴다.
  if (!file.existsSync() || file.readAsStringSync() != content) {
    dir.createSync(recursive: true);
    file.writeAsStringSync(content);
  }
  return file.path;
}

final _cache = <String, Future<String?>>{};

Future<String?> _content(DockerCli docker, String composeFile, String folder) =>
    _cache[composeFile] ??= _read(docker, composeFile, folder).then((c) {
      if (c == null) _cache.remove(composeFile); // 확인하지 못한 것은 저장하지 않고 다음에 다시 읽는다
      return c;
    });

Future<String?> _read(DockerCli docker, String composeFile, String folder) async {
  try {
    final r = await docker.run(['compose', '-f', composeFile, 'config', '--no-env-resolution', '--format', 'json'], workingDirectory: folder);
    if (r.exitCode != 0) return null;
    final volumes = (jsonDecode('${r.stdout}') as Map<String, dynamic>)['volumes'];
    if (volumes is! Map || volumes.isEmpty) return '';
    final out = <String, Object>{};
    for (final MapEntry(:key, :value) in volumes.entries) {
      if (value is! Map || value['external'] == true) continue; // 외부 볼륨은 이름이 이미 고정이다
      final name = value['name'];
      if (name is! String || name.isEmpty) continue;
      final exists = (await docker.run(['volume', 'inspect', name])).exitCode == 0;
      out['$key'] = {'name': name, if (exists) 'external': true};
    }
    return out.isEmpty ? '' : jsonEncode({'volumes': out}); // YAML 은 JSON 을 그대로 읽는다
  } on Object {
    return null; // 확인하지 못해도 시작을 막지 않는다
  }
}

/// 실행할 때마다 같은 값(String.hashCode 는 그렇다는 보장이 없어 임시 폴더에 파일이 쌓일 수 있다). FNV-1a 32비트.
String _stableHash(String s) {
  var h = 0x811c9dc5;
  for (final c in s.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0xffffffff;
  }
  return h.toRadixString(16);
}

String _safe(String s) => s.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');

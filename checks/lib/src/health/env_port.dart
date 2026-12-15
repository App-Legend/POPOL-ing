import 'dart:io';

import 'package:popoling_core/models.dart';

import '../env/env_file.dart' show insidePath;

/// 항목이 쓸 포트를 `popoling.yaml` 의 `env` 와 `envFile` 에서 찾는다(#308).
///
/// 실행기와 같은 순서다: `env` 가 `.env` 파일을 덮어쓴다. 서비스 자기 포트를 뜻하는 `PORT`·`SERVER_PORT` 만 본다
/// (`DB_PORT` 같은 다른 이름은 이 서비스의 포트가 아니라서 틀린 주소가 채워진다).
/// 1~65535 정수만 쓰고, `${PORT}` 같은 치환·빈 값·글자는 근거가 없는 것으로 본다.
/// `.env` 에서는 포트 숫자 하나만 꺼내고 나머지 값은 어디에도 남기지 않는다. 파일이 없거나 못 읽거나 프로젝트 폴더 밖이면 건너뛴다.
Future<List<int>> portsFromEnv(String projectFolder, ProcessService service) async {
  final values = <String, String>{};
  final envFile = service.envFile;
  if (envFile != null) {
    final path = insidePath(projectFolder, envFile);
    if (path != null) {
      try {
        values.addAll(_portValues(await File(path).readAsLines()));
      } on FileSystemException {
        // 없거나 못 읽는 파일은 근거가 없는 것과 같다
      }
    }
  }
  for (final key in _keys) {
    if (service.env[key] case final value?) values[key] = value.trim();
  }
  return {
    for (final key in _keys)
      if (int.tryParse(values[key] ?? '') case final port? when port >= 1 && port <= 65535) port,
  }.toList();
}

const _keys = ['PORT', 'SERVER_PORT'];

/// 실행기(`readEnvFile`)와 같은 규칙으로 줄을 읽되, 두 키만 담는다. 같은 키가 여러 번이면 마지막 값.
Map<String, String> _portValues(List<String> lines) {
  final out = <String, String>{};
  for (var line in lines) {
    line = line.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    if (line.startsWith('export ')) line = line.substring(7).trimLeft();
    final eq = line.indexOf('=');
    if (eq <= 0) continue;
    final key = line.substring(0, eq).trim();
    if (!_keys.contains(key)) continue;
    final raw = line.substring(eq + 1);
    var value = raw.trim();
    final close = value.startsWith('"') || value.startsWith("'") ? value.indexOf(value[0], 1) : -1;
    if (close > 0) {
      value = value.substring(1, close);
    } else if (raw.indexOf(RegExp(r'\s#')) case final hash when hash >= 0) {
      value = raw.substring(0, hash).trim();
    }
    out[key] = value;
  }
  return out;
}

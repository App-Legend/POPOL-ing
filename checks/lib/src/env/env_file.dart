/// `popoling.yaml` 의 `envFile` 이 있는지 보고, 없으면 예시 파일(`.env.example` 등)을 복사해 만든다(FR-07 일부, #88).
///
/// 값은 읽어서 보여 주지 않는다. 복사는 바이트 그대로 하고, 이미 있는 파일은 절대 덮어쓰지 않는다.
/// 경로는 모두 프로젝트 폴더 기준이고, 폴더 밖을 가리키면 아무것도 하지 않는다.
library;

import 'dart:io';

import 'package:popoling_core/models.dart';

/// 파일을 실제로 다루는 부분. 화면 테스트에서는 가짜로 바꿔 끼운다(위젯 테스트는 실제 파일 읽기를 기다리지 못해서).
class EnvFileOps {
  const EnvFileOps();

  Future<List<EnvFileStatus>> statuses(String folder, List<ServiceConfig> services) => envFileStatuses(folder, services);

  Future<EnvCopyResult> copy(String folder, {required String example, required String target}) =>
      copyEnvExample(folder, example: example, target: target);
}

/// `envFile` 하나의 상태. 같은 파일을 여러 항목이 쓰면 한 줄로 묶는다.
class EnvFileStatus {
  const EnvFileStatus({required this.path, required this.services, required this.exists, this.example, this.outside = false});

  /// popoling.yaml 에 적힌 경로를 `/` 로 이은 것. 예: `api/.env`
  final String path;

  /// 이 파일을 쓰는 항목 ID.
  final List<String> services;

  final bool exists;

  /// 없을 때 복사할 수 있는 예시 파일(프로젝트 기준 경로). 없으면 null.
  final String? example;

  /// 프로젝트 폴더 밖을 가리킨다. 이때는 아무것도 하지 않는다.
  final bool outside;
}

/// [services] 의 `envFile` 마다 상태를 돌려준다. 읽을 수 없으면 없는 것으로 본다.
Future<List<EnvFileStatus>> envFileStatuses(String folder, List<ServiceConfig> services) async {
  final byPath = <String, List<String>>{};
  for (final s in services.whereType<ProcessService>()) {
    final envFile = s.envFile;
    if (envFile == null || envFile.trim().isEmpty) continue;
    byPath.putIfAbsent(_slashes(envFile), () => []).add(s.id);
  }
  final out = <EnvFileStatus>[];
  for (final MapEntry(key: path, value: ids) in byPath.entries) {
    final target = insidePath(folder, path);
    if (target == null) {
      out.add(EnvFileStatus(path: path, services: ids, exists: false, outside: true));
      continue;
    }
    final exists = await _exists(target);
    out.add(EnvFileStatus(path: path, services: ids, exists: exists, example: exists ? null : await findExample(folder, path)));
  }
  return out;
}

/// 예시 파일 이름. `.env` 옆에서 이 순서로 찾는다. `.env.local` 이면 `.env.local.example` 도 본다.
const _exampleSuffixes = ['.example', '.sample', '.template'];

/// [envPath](프로젝트 기준) 대신 복사할 예시 파일. 없으면 null.
Future<String?> findExample(String folder, String envPath) async {
  final path = _slashes(envPath);
  final slash = path.lastIndexOf('/');
  final dir = slash < 0 ? '' : path.substring(0, slash + 1);
  final name = path.substring(slash + 1);
  final names = [
    for (final suffix in _exampleSuffixes) '$name$suffix',
    if (name != '.env') for (final suffix in _exampleSuffixes) '.env$suffix',
  ];
  for (final n in names) {
    final candidate = '$dir$n';
    final abs = insidePath(folder, candidate);
    if (abs != null && await _exists(abs)) return candidate;
  }
  return null;
}

/// 복사 결과.
sealed class EnvCopyResult {
  const EnvCopyResult();
}

final class EnvCopied extends EnvCopyResult {
  const EnvCopied();
}

/// 그사이 `.env` 가 생겼다. 덮어쓰지 않았다.
final class EnvAlreadyExists extends EnvCopyResult {
  const EnvAlreadyExists();
}

/// 프로젝트 폴더 밖을 가리킨다(바로가기로 빠져나가는 것 포함). 아무것도 하지 않았다.
final class EnvOutside extends EnvCopyResult {
  const EnvOutside();
}

final class EnvCopyFailed extends EnvCopyResult {
  const EnvCopyFailed(this.message);
  final String message;
}

/// [example] 을 [target] 으로 복사한다(둘 다 프로젝트 기준 경로). 이미 있으면 덮어쓰지 않는다.
Future<EnvCopyResult> copyEnvExample(String folder,
    {required String example, required String target, Future<void> Function(File file, List<int> bytes) write = _writeBytes}) async {
  final from = insidePath(folder, example);
  final to = insidePath(folder, target);
  if (from == null || to == null) return const EnvOutside();
  try {
    final root = await Directory(folder).resolveSymbolicLinks();
    final realFrom = await File(from).resolveSymbolicLinks();
    final realDir = await File(to).parent.resolveSymbolicLinks();
    if (!_under(root, realFrom) || !_under(root, realDir)) return const EnvOutside();

    final bytes = await File(from).readAsBytes();
    final file = File(to);
    if (await _exists(to)) return const EnvAlreadyExists();
    // exclusive: 그사이 누가 만들었으면 실패한다. 덮어쓰지 않으려고.
    await file.create(exclusive: true);
    try {
      await write(file, bytes);
    } on FileSystemException catch (e) {
      // 방금 우리가 만든 파일이다. 빈 채로 두면 다음 점검에서 '있음'이 되어 앱이 빈 값으로 실행된다(#259).
      try {
        await file.delete();
      } on FileSystemException {
        // 못 지워도 실패라고는 알린다.
      }
      return EnvCopyFailed(e.osError?.message ?? e.message);
    }
    return const EnvCopied();
  } on PathExistsException {
    return const EnvAlreadyExists();
  } on FileSystemException catch (e) {
    if (await _exists(to)) return const EnvAlreadyExists();
    return EnvCopyFailed(e.osError?.message ?? e.message);
  }
}

Future<void> _writeBytes(File file, List<int> bytes) async => file.writeAsBytes(bytes, flush: true);

/// 프로젝트 기준 경로 [rel] 의 절대 경로. 절대 경로이거나 `..` 로 폴더 밖을 가리키면 null.
String? insidePath(String folder, String rel) {
  final r = rel.trim();
  if (r.isEmpty || r.startsWith('/') || r.startsWith(r'\') || RegExp(r'^[A-Za-z]:').hasMatch(r)) return null;
  final parts = <String>[];
  for (final p in r.split(RegExp(r'[/\\]'))) {
    if (p.isEmpty || p == '.') continue;
    if (p == '..') {
      if (parts.isEmpty) return null;
      parts.removeLast();
    } else {
      parts.add(p);
    }
  }
  if (parts.isEmpty) return null;
  final sep = Platform.pathSeparator;
  final base = folder.endsWith('/') || folder.endsWith(r'\') ? folder.substring(0, folder.length - 1) : folder;
  return '$base$sep${parts.join(sep)}';
}

String _slashes(String p) {
  final parts = p.trim().split(RegExp(r'[/\\]')).where((s) => s.isNotEmpty && s != '.');
  return parts.join('/');
}

bool _under(String root, String path) {
  String norm(String s) => (Platform.isWindows ? s.toLowerCase() : s).replaceAll(r'\', '/');
  final r = norm(root).endsWith('/') ? norm(root) : '${norm(root)}/';
  final p = norm(path);
  return p == norm(root) || p.startsWith(r);
}

Future<bool> _exists(String path) async {
  try {
    return await FileSystemEntity.type(path, followLinks: false) != FileSystemEntityType.notFound;
  } on FileSystemException {
    return false;
  }
}

import 'dart:convert';
import 'dart:io';

import 'package:yaml/yaml.dart';

/// 찾기·분석에서 들어가지 않는 폴더 이름. `.` 으로 시작하는 이름도 건너뛴다(OS 분기 없이 이름으로만).
const skipDirNames = {'node_modules', 'Library', 'AppData', 'build', 'dist', 'target', 'vendor', 'venv', 'Pods', 'Applications'};

bool isSkippedDir(String name) => name.startsWith('.') || skipDirNames.contains(name);

/// 프로젝트 폴더 안 파일을 안전하게 읽는다. 못 읽거나 깨진 파일은 예외 없이 null.
///
/// - 폴더 밖(`..`, 절대 경로)은 읽지 않는다.
/// - `.env`·`.env.*` 는 읽지 않는다. 예시 파일 `.env.example`·`.env.sample` 만 예외.
/// - 1MB 넘는 파일은 읽지 않는다(설정 파일로 보기엔 크다).
class FolderReader {
  FolderReader(this.root);

  final String root;

  static const maxBytes = 1024 * 1024;

  File? _file(String rel) {
    final parts = rel.split('/');
    if (rel.startsWith('/') || parts.contains('..')) return null;
    final name = parts.last;
    if (name == '.env' || (name.startsWith('.env.') && name != '.env.example' && name != '.env.sample')) return null;
    return File('$root${Platform.pathSeparator}${parts.join(Platform.pathSeparator)}');
  }

  Future<String?> text(String rel) async {
    final f = _file(rel);
    if (f == null) return null;
    try {
      if (await f.length() > maxBytes) return null;
      return await f.readAsString();
    } on FileSystemException {
      return null;
    } on FormatException {
      return null; // 글자 파일이 아님
    }
  }

  Future<Map<String, Object?>?> json(String rel) async {
    final t = await text(rel);
    if (t == null) return null;
    try {
      final v = jsonDecode(t);
      return v is Map ? v.cast<String, Object?>() : null;
    } on FormatException {
      return null;
    }
  }

  Future<Object?> yaml(String rel) async {
    final t = await text(rel);
    if (t == null) return null;
    try {
      return loadYaml(t);
    } on YamlException {
      return null;
    }
  }

  Future<bool> exists(String rel) async {
    final f = _file(rel);
    return f != null && (await f.exists() || await Directory(f.path).exists());
  }

  /// [rel] 폴더 바로 아래 폴더 이름들(건너뛸 폴더 제외, 링크는 따라가지 않음). 이름순.
  Future<List<String>> childDirs([String rel = '.']) => _list(rel, dirs: true);

  /// [rel] 폴더 바로 아래 파일 이름들(링크는 따라가지 않음). 이름순. 내용은 읽지 않는다.
  Future<List<String>> childFiles([String rel = '.']) => _list(rel, dirs: false);

  Future<List<String>> _list(String rel, {required bool dirs}) async {
    final parts = rel.split('/');
    if (rel.startsWith('/') || parts.contains('..')) return const [];
    final path = rel == '.' ? root : '$root${Platform.pathSeparator}${parts.join(Platform.pathSeparator)}';
    final names = <String>[];
    try {
      await for (final e in Directory(path).list(followLinks: false)) {
        final name = e.path.split(Platform.pathSeparator).last;
        if (dirs ? e is Directory && !isSkippedDir(name) : e is File) names.add(name);
      }
    } on FileSystemException {
      return const [];
    }
    return names..sort();
  }
}

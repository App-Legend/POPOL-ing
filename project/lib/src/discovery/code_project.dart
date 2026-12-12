import 'dart:io';

import 'rules/database_rule.dart';
import 'rules/folder_reader.dart';
import 'rules/parts_rule.dart';

/// 이 파일이 있으면 프로그래밍 프로젝트로 본다. 후보 찾기의 표시 파일([markerFiles]·[composeFiles])에 다른 언어의 프로젝트 파일을 더했다.
const _projectFiles = {
  ...markerFiles,
  ...composeFiles,
  'popoling.yaml',
  'go.mod',
  'Cargo.toml',
  'setup.py',
  'Gemfile',
  'composer.json',
  'CMakeLists.txt',
  'Makefile',
  'Dockerfile',
  'project.godot',
  'platformio.ini',
};

/// 이 확장자 파일이 있어도 프로그래밍 프로젝트로 본다(표시 파일 없이 스크립트만 있는 폴더).
const _codeExtensions = {
  'py', 'js', 'mjs', 'ts', 'tsx', 'jsx', 'go', 'java', 'kt', 'dart', 'rs', 'c', 'h', 'cpp', 'cc', 'hpp', 'cs', 'rb', 'php', 'swift', 'scala', //
  'sh', 'vue', 'svelte', 'csproj', 'sln', //
  'ino', 'uproject', 'gd', // 아두이노·Unreal·Godot. 프로젝트 화면에서 실행 대신 "업데이트 예정" 안내를 둔다
  'html', 'htm', // 정적 웹페이지. 프로젝트 화면에서 실행 대신 [브라우저로 열기]를 둔다
};

/// 폴더가 어떤 폴더인지([codeFolderKind]).
enum CodeFolder {
  /// 프로젝트 파일이나 코드 파일이 있다.
  code,

  /// Git 기록(.git)만 있고 코드는 없다. 등록은 되지만 실행할 파일이 없다.
  gitOnly,

  /// 코드도 Git 도 없다(사진·문서 폴더 등). 등록하지 않는다.
  none,
}

/// [folder] 의 맨 위부터 두 단계 아래 폴더까지(분석의 [findParts] 와 같은 깊이, `apps/web/package.json`) 프로젝트 파일·코드 파일을 찾는다. 읽을 수 없는 폴더는 [CodeFolder.none].
CodeFolder codeFolderKind(String folder) {
  var git = false;
  bool hasCode(Directory d, int depth) {
    final List<FileSystemEntity> entries;
    try {
      entries = d.listSync(followLinks: false);
    } on FileSystemException {
      return false;
    }
    final subs = <Directory>[];
    for (final e in entries) {
      final name = e.uri.pathSegments.where((x) => x.isNotEmpty).last;
      if (name == '.git') git = true;
      if (_projectFiles.contains(name)) return true;
      if (e is File && name.contains('.') && _codeExtensions.contains(name.split('.').last.toLowerCase())) return true;
      if (e is Directory && depth < 2 && !isSkippedDir(name)) subs.add(e);
    }
    return subs.any((s) => hasCode(s, depth + 1));
  }

  if (hasCode(Directory(folder), 0)) return CodeFolder.code;
  return git ? CodeFolder.gitOnly : CodeFolder.none;
}

import 'dart:io';

import 'package:popoling_core/contracts.dart';

import '../folder_path.dart';
import 'rules/database_rule.dart';
import 'rules/folder_reader.dart';
import 'rules/parts_rule.dart';

/// 홈 폴더. `HOME`, 없으면 `USERPROFILE`(OS 분기 없이 환경변수만 본다).
String? homeFolder() => Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];

/// 이 PC에서 프로젝트로 보이는 폴더를 찾는다(FR-22). 읽기만 한다.
///
/// shortcut: isolate 없이 비동기 Directory.list 로 화면을 막지 않는다. 홈이 아주 크면 느릴 수 있다 — 체감되면 isolate 로.
class FileProjectDiscovery implements ProjectDiscovery {
  FileProjectDiscovery(this.projects, {this.maxDepth = 6});

  final ProjectRepository projects;

  /// roots 기준 몇 단계 아래 폴더까지 볼지.
  final int maxDepth;

  static const _markers = {...markerFiles, ...composeFiles};

  @override
  Stream<DiscoveredProject> discover(List<String> roots) async* {
    // 등록된 폴더와 같은지 비교할 때 경로 모양(구분자·대소문자)을 맞춰야 한다(#250)
    final registered = {for (final p in await projects.listProjects()) folderKey(p.folderPath): p.id};
    final seen = <String>{};
    for (final root in roots) {
      // 루트 자체는 프로젝트로 보지 않는다(홈에 .git 이 있으면 전체를 하나로 볼 수 있어서)
      yield* _walk(Directory(root), 0, registered, seen);
    }
  }

  Stream<DiscoveredProject> _walk(Directory dir, int depth, Map<String, String> registered, Set<String> seen) async* {
    final children = <Directory>[];
    final names = <String>{};
    try {
      await for (final e in dir.list(followLinks: false)) {
        final name = e.path.split(Platform.pathSeparator).last;
        names.add(name);
        if (e is Directory && !isSkippedDir(name)) children.add(e);
      }
    } on FileSystemException {
      return; // 읽을 수 없는 폴더는 건너뛴다
    }
    if (depth > 0) {
      final markers = [if (names.contains('.git')) '.git', ..._markers.where(names.contains)];
      if (markers.isNotEmpty) {
        final path = dir.path.replaceAll(RegExp(r'[\\/]+$'), ''); // 화면에 보이는 경로는 원래 모양 그대로
        final key = folderKey(path);
        if (seen.add(key)) {
          yield DiscoveredProject(folderPath: path, name: path.split(Platform.pathSeparator).last, markers: markers, registeredId: registered[key]);
        }
        return; // 프로젝트 안으로는 더 내려가지 않는다
      }
    }
    if (depth >= maxDepth) return;
    children.sort((a, b) => a.path.compareTo(b.path));
    for (final c in children) {
      yield* _walk(c, depth + 1, registered, seen);
    }
  }
}

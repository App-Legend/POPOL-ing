import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:popoling_core/contracts.dart';

/// 프로젝트마다 마지막 분석 결과를 앱 데이터 `project-analysis.json` 에 둔다. `{ "<프로젝트 ID>": <분석> }`
class FileAnalysisStore implements ProjectAnalysisStore {
  FileAnalysisStore(this._file);

  final Future<File> Function() _file;
  final _changes = StreamController<String>.broadcast();
  Map<String, Object?>? _cache;

  /// 저장을 하나씩 줄 세운다. 동시에 쓰면 같은 임시 파일을 두고 다투다 결과가 사라져서.
  Future<void> _tail = Future.value();

  Future<Map<String, Object?>> _read() async {
    if (_cache case final c?) return c;
    final file = await _file();
    if (!await file.exists()) return _cache = {};
    try {
      final v = jsonDecode(await file.readAsString());
      if (v is Map) return _cache = v.cast<String, Object?>();
    } on FormatException {
      // 아래로
    }
    // 깨졌으면 지우지 않고 .bak 으로 옮긴 뒤 새로 시작한다. 그대로 두면 다음 저장부터 영영 남지 않아서.
    await file.rename('${file.path}.bak');
    return _cache = {};
  }

  @override
  Future<ProjectAnalysis?> get(String projectId) async {
    final m = (await _read())[projectId];
    if (m is! Map) return null;
    try {
      return ProjectAnalysis.fromMap(m.cast<String, Object?>());
    } on Object {
      return null; // 형식이 바뀐 옛 기록은 없는 것으로 보고 다시 분석한다
    }
  }

  @override
  Future<void> save(String projectId, ProjectAnalysis analysis) {
    final next = _tail.then((_) => _write(projectId, analysis));
    _tail = next.catchError((Object _) {}); // 하나가 실패해도 다음 저장은 이어 간다
    return next;
  }

  Future<void> _write(String projectId, ProjectAnalysis analysis) async {
    final all = {...await _read(), projectId: analysis.toMap()};
    final file = await _file();
    await file.parent.create(recursive: true);
    // 원자적 저장: 임시 파일에 다 쓴 뒤 바꿔 끼운다
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(jsonEncode(all), flush: true);
    await temp.rename(file.path);
    _cache = all;
    _changes.add(projectId);
  }

  @override
  Stream<String> get changes => _changes.stream;
}

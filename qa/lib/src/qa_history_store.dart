import 'dart:convert';
import 'dart:io';

import 'package:popoling_core/models.dart';

/// 기본 QA 이력을 JSON 파일 하나에 프로젝트별로 남긴다. 앱을 다시 켜도 남는다(FR-10).
///
/// 파일 모양: `{ "<프로젝트ID>": [ <최근 검사>, ... ] }`. 프로젝트마다 최근 [keep] 번만 남긴다.
class QaHistoryStore {
  /// [file] 은 처음 쓸 때 정한다(앱 데이터 폴더는 비동기로 알아낸다).
  QaHistoryStore(this._file, {this.keep = 50});

  final Future<File> Function() _file;

  /// 프로젝트마다 남길 검사 수. 파일이 끝없이 커지지 않게.
  final int keep;

  /// 쓰기를 한 줄로 세운다. 동시에 두 번 쓰면 한쪽이 사라지므로.
  Future<void> _writing = Future.value();

  /// 최근 것이 앞에 온다. 없거나 파일을 못 읽으면 빈 목록.
  Future<List<QaRun>> read(String projectId) async {
    await _writing.catchError((_) {});
    final Object? runs;
    try {
      runs = (await _readAll())[projectId];
    } on FileSystemException {
      return const []; // 잠겼거나 권한이 없음. 이력을 못 보여 줄 뿐 검사는 계속 쓸 수 있다.
    }
    if (runs is! List) return const [];
    return List.unmodifiable(runs.map(_runFromJson).nonNulls);
  }

  /// [run] 을 맨 앞에 더한다. 파일을 못 읽거나 못 쓰면 [FileSystemException] 을 낸다.
  ///
  /// 못 읽었을 때 빈 이력으로 보고 쓰면 그동안의 이력이 지워지므로, 그때는 쓰지 않는다.
  Future<void> add(QaRun run) {
    final next = _writing.then((_) async {
      final all = await _readAll();
      final runs = all[run.projectId];
      all[run.projectId] = [_runToJson(run), if (runs is List) ...runs].take(keep).toList();
      final file = await _file();
      await file.parent.create(recursive: true);
      // 임시 파일에 다 쓴 뒤 바꿔 끼운다. 쓰다가 앱이 꺼져도 이전 이력은 남는다.
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(jsonEncode(all), flush: true);
      await temp.rename(file.path);
    });
    _writing = next.catchError((_) {});
    return next;
  }

  /// 깨진 파일은 빈 이력으로 본다. 파일을 못 읽으면 [FileSystemException] 을 그대로 낸다.
  Future<Map<String, Object?>> _readAll() async {
    final file = await _file();
    if (!await file.exists()) return {};
    try {
      final json = jsonDecode(await file.readAsString());
      return json is Map<String, Object?> ? json : {};
    } on FormatException {
      return {}; // 깨진 파일은 이력이 없는 것으로 본다. 다음 검사 때 새로 쓴다.
    }
  }

  static Map<String, Object?> _runToJson(QaRun run) => {
        'projectId': run.projectId,
        'startedAt': run.startedAt.toIso8601String(),
        'trigger': run.trigger.name,
        'results': [
          for (final r in run.results)
            {
              'name': r.name,
              'status': r.status.name,
              'checkedAt': r.checkedAt.toIso8601String(),
              if (r.target != null) 'target': r.target,
              if (r.statusCode != null) 'statusCode': r.statusCode,
              if (r.elapsed != null) 'elapsedMs': r.elapsed!.inMilliseconds,
              if (r.failureReason != null) 'failureReason': r.failureReason,
            },
        ],
      };

  /// 모양이 다른 줄은 건너뛴다(손으로 고친 파일·이전 버전 파일).
  static QaRun? _runFromJson(Object? json) {
    if (json is! Map) return null;
    final startedAt = DateTime.tryParse('${json['startedAt']}');
    final trigger = QaTrigger.values.asNameMap()[json['trigger']];
    final results = json['results'];
    if (json['projectId'] is! String || startedAt == null || trigger == null || results is! List) return null;
    return QaRun(
      projectId: json['projectId'] as String,
      startedAt: startedAt,
      trigger: trigger,
      results: List.unmodifiable(results.map(_resultFromJson).nonNulls),
    );
  }

  static QaResult? _resultFromJson(Object? json) {
    if (json is! Map) return null;
    final status = QaStatus.values.asNameMap()[json['status']];
    final checkedAt = DateTime.tryParse('${json['checkedAt']}');
    if (json['name'] is! String || status == null || checkedAt == null) return null;
    final elapsedMs = json['elapsedMs'];
    return QaResult(
      name: json['name'] as String,
      status: status,
      checkedAt: checkedAt,
      target: json['target'] is String ? json['target'] as String : null,
      statusCode: json['statusCode'] is int ? json['statusCode'] as int : null,
      elapsed: elapsedMs is int ? Duration(milliseconds: elapsedMs) : null,
      failureReason: json['failureReason'] is String ? json['failureReason'] as String : null,
    );
  }
}

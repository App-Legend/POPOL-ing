import 'dart:convert';

import 'package:popoling_core/models.dart';

import 'failure_analysis.dart' show Likelihood, pickNumbers;

/// AI-05 CI 실패 원인 분석에 쓰는 화면 없는 로직(기획서 §2 AI-05).
///
/// 실패한 단계마다 GitHub 오류 표시(`#A1…`)와 로그 끝부분(`#L1…`)에 번호를 붙여 보낸다.
/// 근거는 AI 가 고른 번호로 찾은 실제 줄만 보여준다.
class CiFailureInput {
  CiFailureInput({required this.pull, required this.logs});

  final PullCi pull;

  /// 실패한 단계들의 근거(`GitHubCi.failedJobLogs`).
  final List<CiJobLog> logs;

  /// 번호 순서대로의 오류 표시와 로그 줄. 답 읽기가 이 목록으로 근거를 찾는다.
  late final List<CiAnnotation> annotations = [for (final l in logs) ...l.annotations];
  late final List<String> lines = [for (final l in logs) ...?l.lines];

  String get sentSummary => [
        '실패한 단계 ${logs.length}개',
        if (annotations.isNotEmpty) '오류 표시 ${annotations.length}개',
        if (lines.isNotEmpty) '로그 ${lines.length}줄(비밀값 가림)',
      ].join(', ');

  String get prompt {
    var a = 0;
    var n = 0;
    return [
      '[PR] #${pull.number} ${pull.title} · ${pull.head} → ${pull.base}',
      '[단계 결과] ${pull.jobs.map((j) => '${j.name} ${_state(j.state)}').join(' · ')}',
      for (final l in logs) ...[
        '[실패한 단계] ${l.job.name}',
        if (l.annotations.isEmpty) '[오류 표시] 없어요.' else for (final x in l.annotations) '#A${++a} ${ciAnnotationLabel(x)}',
        if (l.lines == null)
          '[로그] 로그를 읽지 못했어요.'
        else if (l.lines!.isEmpty)
          '[로그] 남은 로그가 없어요.'
        else ...[
          '[로그] 오류가 난 곳까지 ${l.lines!.length}줄',
          for (final line in l.lines!) '#L${++n} $line',
        ],
      ],
    ].join('\n');
  }

  static String _state(CiState s) => switch (s) {
        CiState.passed => '통과',
        CiState.failed => '실패',
        CiState.running => '도는 중',
        CiState.none => 'CI 없음',
      };
}

/// `runner/test/login_test.dart:42 Expected 1`. 줄 번호를 모르면 경로만.
String ciAnnotationLabel(CiAnnotation a) => '${a.path}${a.line == null ? '' : ':${a.line}'} ${a.message}';

/// AI 에게 주는 역할·형식 지시.
const ciFailureSystem = '''
너는 개발 도구 '포폴링'의 CI 실패 원인 분석 도우미다.
- 아래는 GitHub PR 의 CI 에서 실패한 단계들의 오류 표시(#A 번호, 파일:줄 메시지)와 로그 끝부분(#L 번호)이다.
- 터미널을 잘 모르는 사람도 알아듣게 쉬운 한국어 존댓말(~해요)로 쓴다.
- 원인 후보를 1~3개, 가능성이 높은 것부터 쓴다. 후보마다 원인을 한두 문장으로 쓰고, 가능성(high 또는 possible)을 고른다.
- 후보마다 근거를 고른다: 오류 표시는 annotations 에 #A 번호, 로그 줄은 logs 에 #L 번호. 고칠 파일과 줄이 보이면 그 근거를 꼭 고른다. 근거 없는 후보는 쓰지 않는다.
- 고칠 방법은 사용자가 직접 할 수 있는 일로 1~4단계. 어느 파일의 어디를 볼지, 내 컴퓨터에서 같은 실패를 확인할 명령이 있으면 그대로 칠 수 있게 쓴다.
- 데이터를 지우는 명령은 제안하지 않는다. 로그에 없는 값(파일, 줄, 버전)을 지어내지 않는다.
- 다른 말 없이 JSON 하나만 답한다: {"candidates":[{"cause":"원인","likelihood":"high","annotations":[1],"logs":[2],"fixes":["방법"]}]}''';

/// CI 원인 후보 하나와 그 근거.
class CiCandidate {
  const CiCandidate({required this.cause, required this.likelihood, this.annotations = const [], this.logLines = const [], this.fixes = const []});

  final String cause;
  final Likelihood likelihood;
  final List<CiAnnotation> annotations;
  final List<String> logLines;
  final List<String> fixes;
}

/// AI 답에서 원인 후보를 읽는다. 못 읽거나 남는 후보가 없으면 null.
/// 이번 글에 없는 번호는 무시하고, 근거가 남지 않은 후보는 뺀다. 가능성 높음을 앞으로, 후보 3개·고칠 방법 4개까지.
List<CiCandidate>? parseCiFailure(String reply, CiFailureInput input) {
  final start = reply.indexOf('{');
  final end = reply.lastIndexOf('}');
  if (start < 0 || end <= start) return null;
  final Object? json;
  try {
    json = jsonDecode(reply.substring(start, end + 1));
  } on FormatException {
    return null;
  }
  if (json is! Map || json['candidates'] is! List) return null;
  final out = <CiCandidate>[];
  for (final c in json['candidates'] as List) {
    if (c is! Map || c['cause'] is! String) continue;
    final cause = (c['cause'] as String).trim();
    final annotations = [for (final n in pickNumbers(c['annotations'], input.annotations.length)) input.annotations[n - 1]];
    final logLines = [for (final n in pickNumbers(c['logs'], input.lines.length)) input.lines[n - 1]];
    if (cause.isEmpty || (annotations.isEmpty && logLines.isEmpty)) continue;
    out.add(CiCandidate(
      cause: cause,
      likelihood: c['likelihood'] == 'high' ? Likelihood.high : Likelihood.possible,
      annotations: annotations,
      logLines: logLines,
      fixes: [
        if (c['fixes'] is List)
          for (final f in c['fixes'] as List)
            if (f is String && f.trim().isNotEmpty) f.trim(),
      ].take(4).toList(),
    ));
  }
  final sorted = [...out.where((c) => c.likelihood == Likelihood.high), ...out.where((c) => c.likelihood != Likelihood.high)];
  return sorted.isEmpty ? null : sorted.take(3).toList();
}

import 'dart:convert';
import 'dart:io';

import 'redact.dart';
import 'reply_json.dart';

/// AI-04 코드 점검의 기준 3개(기획서 §2 '코드 점검').
///
/// 코드 품질과 성능은 나눠도 같은 파일을 보고 비슷한 말을 해서 하나로 합쳤다(#223, 사용자 피드백).
/// 예전 `performance` 결과는 읽을 때 뺀다. 기준 1 은 보안 질문이 들어가 이름만 `설정·보안`으로 바꿨다(v1.18, 저장 id 는 그대로).
enum CheckCriterion {
  config('설정·보안'),
  quality('코드 품질·성능'),
  release('문서·테스트·릴리스 준비도');

  const CheckCriterion(this.label);

  final String label;
}

/// 기준마다의 상태. 점수는 쓰지 않는다(AI 가 같은 코드에도 매번 다른 숫자를 줄 수 있어서).
enum CheckLevel {
  danger('위험'),
  caution('주의'),
  good('좋음');

  const CheckLevel(this.label);

  final String label;
}

/// AI 에게 묻는 예/아니요 질문(기획서 §2 '코드 점검' 표, v1.18).
///
/// 셀 수 있거나 파일 이름·글자 모양으로 아는 것은 앱이 확인하고([AppFinding]), 여기에는 코드 뜻을 읽어야 아는 것만 둔다.
enum CheckQuestion {
  sqlConcat(CheckCriterion.config, CheckLevel.danger, '사용자 입력을 DB 명령(SQL)에 이어 붙이는 곳이 있나'),
  missingAuth(CheckCriterion.config, CheckLevel.danger, '다른 API에는 있는 로그인 확인이 빠진 API가 있나'),
  trustClientUserId(CheckCriterion.config, CheckLevel.danger, '요청에 담긴 사용자 번호(userId 등)를 확인 없이 믿어 남의 데이터를 읽거나 바꿀 수 있나'),
  plainPassword(CheckCriterion.config, CheckLevel.danger, '비밀번호를 해시하지 않고 저장하나'),
  rawHtml(CheckCriterion.config, CheckLevel.danger, '사용자 입력을 HTML에 그대로 넣는 곳이 있나'),
  swallowedError(CheckCriterion.quality, CheckLevel.caution, '오류를 잡고 아무것도 하지 않는 곳이 있나'),
  uncheckedResult(CheckCriterion.quality, CheckLevel.caution, '실패할 수 있는 결과를 확인 없이 쓰나'),
  unclosedResource(CheckCriterion.quality, CheckLevel.caution, '열고 닫지 않는 연결·파일이 있나'),
  callInLoop(CheckCriterion.quality, CheckLevel.caution, '반복문 안에서 DB·네트워크를 부르나'),
  inconsistentApi(CheckCriterion.quality, CheckLevel.caution, 'API마다 응답 모양이나 오류 코드가 제각각인가(오류인데 200, 모든 오류가 500 등)'),
  readmeMismatch(CheckCriterion.release, CheckLevel.danger, 'README의 실행 명령·포트·필요한 도구·기능이 앱이 아는 실행 정보와 다른가'),
  vagueCommits(CheckCriterion.release, CheckLevel.caution, '커밋 제목만 보고 무엇을 바꿨는지 알 수 없는 커밋이 절반을 넘나');

  const CheckQuestion(this.criterion, this.ifFound, this.text);

  final CheckCriterion criterion;

  /// `있음`일 때의 기준 상태. 보안 질문과 README 질문은 위험, 나머지는 주의.
  final CheckLevel ifFound;
  final String text;
}

/// AI 의 질문 답. [wire] 는 AI 가 답 JSON 에 쓰는 값이다.
enum QuestionAnswer {
  found('있음', 'yes'),
  notFound('없음', 'no'),

  /// 보낸 것 중에 볼 곳이 없었거나, `있음`인데 보낸 것 안의 근거를 대지 못했다.
  unchecked('확인 못 함', 'unknown');

  const QuestionAnswer(this.label, this.wire);

  final String label;
  final String wire;
}

/// 질문 하나의 답. `있음`이면 이유와 근거가 있다.
class QuestionResult {
  const QuestionResult({required this.question, required this.answer, this.reason, this.fix, this.evidence = const []});

  final CheckQuestion question;
  final QuestionAnswer answer;
  final String? reason;
  final String? fix;

  /// 보낸 파일의 `경로:줄`, 커밋 질문은 커밋 번호.
  final List<String> evidence;

  Map<String, Object?> toJson() => {
        'id': question.name,
        'answer': answer.name,
        if (reason != null) 'reason': reason,
        if (fix != null) 'fix': fix,
        if (evidence.isNotEmpty) 'evidence': evidence,
      };

  /// 모양이 틀리면 [FormatException].
  factory QuestionResult.fromJson(Map<String, Object?> j) => QuestionResult(
        question: _byName(CheckQuestion.values, j['id']),
        answer: _byName(QuestionAnswer.values, j['answer']),
        reason: _optional(j['reason']),
        fix: _optional(j['fix']),
        evidence: _strings(j['evidence']),
      );
}

/// 앱이 규칙으로 확인한 줄 하나와 그 줄이 정하는 상태(기획서 §2 상태 규칙). 예: `비밀값처럼 보이는 줄 2곳` → 위험.
class AppFinding {
  const AppFinding(this.text, this.level, {this.fix});

  final String text;
  final CheckLevel level;
  final String? fix;
}

/// AI 의 질문 답을 읽는다. [CheckQuestion] 마다 하나씩 그 순서로. `answers` 가 없거나 JSON 이 아니면 null.
///
/// 답에 없는 질문, 모르는 답, `있음`인데 근거가 없는 질문은 `확인 못 함`으로 둔다(지어낸 근거로 위험이 뜨지 않게).
/// 근거는 보낸 것 안의 것만 남긴다: 커밋 질문은 [sentCommits] 의 커밋 번호, 나머지는 [sentFiles] 의 `경로:줄`.
List<QuestionResult>? parseQuestionAnswers(String reply, {required Iterable<String> sentFiles, Iterable<String> sentCommits = const []}) {
  final list = replyJson(reply)?['answers'];
  if (list is! List) return null;
  final files = sentFiles.toSet();
  final commits = sentCommits.toSet();
  final byId = <Object?, Map<String, Object?>>{
    for (final a in list)
      if (a is Map) a['id']: a.cast<String, Object?>(),
  };
  return [for (final q in CheckQuestion.values) _answerOf(q, byId[q.name], files, commits)];
}

QuestionResult _answerOf(CheckQuestion q, Map<String, Object?>? j, Set<String> files, Set<String> commits) {
  final unchecked = QuestionResult(question: q, answer: QuestionAnswer.unchecked);
  final answer = QuestionAnswer.values.where((a) => a.wire == j?['answer']).firstOrNull;
  if (j == null || answer == null) return unchecked;
  if (answer != QuestionAnswer.found) return QuestionResult(question: q, answer: answer);
  bool sent(String e) => q == CheckQuestion.vagueCommits ? commits.contains(e) : files.contains(_lineRef.firstMatch(e)?.group(1));
  final evidence = [for (final e in _strings(j['evidence'])) if (sent(e)) e];
  if (evidence.isEmpty) return unchecked;
  return QuestionResult(question: q, answer: answer, reason: _optional(j['reason']) ?? q.text, fix: _optional(j['fix']), evidence: evidence);
}

/// `경로:줄` 또는 `경로:줄-줄`. 1 번 묶음이 경로다.
final _lineRef = RegExp(r'^(.+):\d+(?:-\d+)?$');

/// 기준 하나의 결과를 규칙으로 정한다(기획서 §2 상태 규칙).
///
/// 상태는 앱이 확인한 줄([findings])과 이 기준 질문의 `있음` 답 중 가장 나쁜 쪽이다. 이유·고칠 방법·근거는 그 가장 나쁜 것에서
/// 가져오고, 같은 상태면 앱이 확인한 줄이 먼저다. [answers] 에서는 이 기준의 질문만 남긴다.
CriterionResult judgeCriterion(CheckCriterion c, {List<AppFinding> findings = const [], required List<QuestionResult> answers}) {
  final mine = [for (final a in answers) if (a.question.criterion == c) a];
  final bad = [
    for (final f in findings) (level: f.level, reason: f.text, fix: f.fix, evidence: const <String>[]),
    for (final a in mine)
      if (a.answer == QuestionAnswer.found) (level: a.question.ifFound, reason: a.reason ?? a.question.text, fix: a.fix, evidence: a.evidence),
  ].where((i) => i.level != CheckLevel.good);
  if (bad.isEmpty) return CriterionResult(criterion: c, level: CheckLevel.good, reason: '확인한 것에서는 문제를 찾지 못했어요.', answers: mine);
  final top = bad.reduce((a, b) => b.level.index < a.level.index ? b : a);
  return CriterionResult(criterion: c, level: top.level, reason: top.reason, fix: top.fix, evidence: top.evidence, answers: mine);
}

/// 기준 하나의 결과.
class CriterionResult {
  const CriterionResult({required this.criterion, required this.level, required this.reason, this.fix, this.evidence = const [], this.answers = const []});

  final CheckCriterion criterion;
  final CheckLevel level;

  /// 한 줄 이유.
  final String reason;

  /// 고칠 방법. 좋음이면 없을 수 있다.
  final String? fix;

  /// 근거(보낸 파일의 `경로:줄`).
  final List<String> evidence;

  /// 이 기준 질문들의 답([CheckQuestion] 순서, v1.18). 예전 결과에는 없다.
  final List<QuestionResult> answers;

  Map<String, Object?> toJson() => {
        'criterion': criterion.name,
        'level': level.name,
        'reason': reason,
        if (fix != null) 'fix': fix,
        if (evidence.isNotEmpty) 'evidence': evidence,
        if (answers.isNotEmpty) 'answers': [for (final a in answers) a.toJson()],
      };

  /// 모양이 틀리면 [FormatException]. 모르는 질문·답은 그 답만 뺀다.
  factory CriterionResult.fromJson(Map<String, Object?> j) => CriterionResult(
        criterion: _byName(CheckCriterion.values, j['criterion']),
        level: _byName(CheckLevel.values, j['level']),
        reason: _string(j['reason']),
        fix: _optional(j['fix']),
        evidence: [for (final e in (j['evidence'] as List?) ?? const []) if (e is String) e],
        answers: [
          for (final a in (j['answers'] as List?) ?? const [])
            if (a is Map && CheckQuestion.values.any((q) => q.name == a['id']) && QuestionAnswer.values.any((v) => v.name == a['answer']))
              QuestionResult.fromJson(a.cast<String, Object?>()),
        ],
      );
}

/// 프로젝트 한 번의 코드 점검 결과. `ai-checks.json` 에 프로젝트마다 마지막 하나만 둔다.
class CodeCheckResult {
  const CodeCheckResult({
    required this.projectId,
    required this.at,
    required this.model,
    required this.files,
    required this.hiddenSecrets,
    required this.results,
  });

  final String projectId;
  final DateTime at;
  final String model;

  /// 보낸 파일 경로.
  final List<String> files;

  /// 보낼 때 가린 비밀값 줄 수.
  final int hiddenSecrets;

  /// 기준마다 하나, [CheckCriterion] 순서.
  final List<CriterionResult> results;

  int count(CheckLevel level) => results.where((r) => r.level == level).length;

  /// 가장 급한 한 줄: 위험 → 주의 → 좋음 순으로 처음 것의 이유.
  String get mostUrgent => ([...results]..sort((a, b) => a.level.index.compareTo(b.level.index))).first.reason;

  /// 상태별 개수. 예: `위험 1 · 주의 2 · 좋음 1`. 0 인 상태는 뺀다.
  String get countsLabel => [for (final l in CheckLevel.values) if (count(l) > 0) '${l.label} ${count(l)}'].join(' · ');

  Map<String, Object?> toJson() => {
        'projectId': projectId,
        'at': at.toIso8601String(),
        'model': model,
        'files': files,
        'hiddenSecrets': hiddenSecrets,
        'results': [for (final r in results) r.toJson()],
      };

  factory CodeCheckResult.fromJson(Map<String, Object?> j) => CodeCheckResult(
        projectId: _string(j['projectId']),
        at: DateTime.tryParse(_string(j['at'])) ?? (throw const FormatException('시각이 아니에요')),
        model: _string(j['model']),
        files: [for (final f in (j['files'] as List?) ?? const []) if (f is String) f],
        hiddenSecrets: j['hiddenSecrets'] is int ? j['hiddenSecrets']! as int : 0,
        results: _allCriteria([
          for (final r in (j['results'] as List?) ?? const [])
            if (_known(_map(r)['criterion'])) CriterionResult.fromJson(_map(r)),
        ]),
      );
}

/// 보낼 파일 하나(경로와 내용). C 의 규칙 검사(`ProjectScan`, #107)가 고른다.
class CodeCheckFile {
  const CodeCheckFile(this.path, this.text);

  /// 프로젝트 폴더 기준 경로.
  final String path;
  final String text;
}

/// 코드 점검에 쓸 재료: 보낼 파일(최대 5개)과 기준별 "앱이 확인" 줄.
///
/// 진짜 구현은 C 의 `ProjectScan`(#107)을 이 모양으로 바꾸는 `ProjectScanSource`.
abstract interface class CodeCheckSource {
  Future<List<CodeCheckFile>> filesToSend(String projectId);

  /// 기준별로 앱이 규칙으로 센 것. 예: `.gitignore에 .env 있음`, `600줄 넘는 파일 2개`
  Future<Map<CheckCriterion, List<String>>> appFindings(String projectId);

  /// 규칙 검사가 비밀값처럼 보인다고 짚은 줄(`경로:줄`). [prepareCodeCheck] 가 내 가리기 규칙과 합쳐 가린다.
  Future<Set<String>> hiddenLines(String projectId);

  /// 기억해 둔 검사 결과를 버린다. 다음에 물으면 새로 훑는다.
  void forget(String projectId);
}

/// 보낼 파일 수의 상한(기획서 §2).
const maxCheckFiles = 5;

/// 보내기 직전 모양: 비밀값처럼 보이는 줄을 `●●●` 로 바꾼 글과 바꾼 곳.
class PreparedCheck {
  const PreparedCheck({required this.prompt, required this.files, required this.hiddenAt});

  final String prompt;
  final List<String> files;

  /// 가린 곳의 `경로:줄`.
  final List<String> hiddenAt;
}

/// 파일과 "앱이 확인" 줄로 보낼 글을 만든다. 비밀값처럼 보이는 줄은 통째로 `●●●` 로 바꾼다.
///
/// 가리는 줄: 내 가리기 규칙([redactSecrets])에 걸리거나, 규칙 검사가 짚은 [hideLines](`경로:줄`)에 있는 줄. 둘 중 하나라도 걸리면 가린다.
PreparedCheck prepareCodeCheck(
  List<CodeCheckFile> files,
  Map<CheckCriterion, List<String>> findings, {
  Iterable<String> secrets = const [],
  Set<String> hideLines = const {},
}) {
  final picked = files.take(maxCheckFiles).toList();
  final hiddenAt = <String>[];
  final out = StringBuffer();
  for (final c in CheckCriterion.values) {
    final lines = findings[c] ?? const <String>[];
    if (lines.isNotEmpty) out.writeln('[앱이 확인 · ${c.name}] ${lines.join(' / ')}');
  }
  for (final f in picked) {
    out.writeln('=== ${f.path} ===');
    for (final (i, line) in f.text.split('\n').indexed) {
      if (hideLines.contains('${f.path}:${i + 1}') || redactSecrets(line, secrets: secrets).count > 0) {
        hiddenAt.add('${f.path}:${i + 1}');
        out.writeln('${i + 1}: ●●●');
      } else {
        out.writeln('${i + 1}: $line');
      }
    }
  }
  return PreparedCheck(prompt: out.toString(), files: [for (final f in picked) f.path], hiddenAt: hiddenAt);
}

/// AI 에 주는 지시. 답은 JSON 하나로만 받는다.
const codeCheckSystem = '너는 개인 프로젝트를 살펴보는 코드 점검 도우미다. 받은 파일과 [앱이 확인] 줄만 근거로, '
    '기준 3개(config: 설정·환경 및 비밀값, quality: 코드 품질·성능(유지보수성, 리소스 사용과 데이터 흐름까지), '
    'release: 문서·테스트·릴리스 준비도)마다 level 을 good·caution·danger 중 하나로 고른다. 점수는 매기지 않는다. '
    '●●● 는 가린 비밀값이니 내용을 짐작하지 않는다. 한국어 존댓말로 짧게 쓴다. '
    '답은 다른 글 없이 JSON 하나: {"criteria":[{"id":"config","level":"caution","reason":"한 줄 이유","fix":"고칠 방법","evidence":["경로:줄"]}, ...]}';

/// AI 답을 읽는다. 기준 3개가 다 있어야 하고, 못 읽으면 null. 모르는 기준(예: 예전 `performance`)은 뺀다.
CodeCheckResult? parseCodeCheck(String reply, {required String projectId, required DateTime at, required String model, required PreparedCheck sent}) {
  final json = replyJson(reply);
  if (json == null) return null;
  try {
    final items = [
      for (final c in (json['criteria'] as List?) ?? const [])
        if (_known(_map(c)['id'])) CriterionResult.fromJson({..._map(c), 'criterion': _map(c)['id']}),
    ];
    return CodeCheckResult(projectId: projectId, at: at, model: model, files: sent.files, hiddenSecrets: sent.hiddenAt.length, results: _allCriteria(items));
  } on Object {
    return null;
  }
}

/// 프로젝트마다 마지막 코드 점검 하나(`ai-checks.json`). 분석 기록(최근 100개)에 밀려 지워지지 않게 따로 둔다.
///
/// 결과는 덤이라 파일을 못 읽거나 못 써도 예외를 내지 않는다. 그때도 이번 실행 동안은 메모리에 남는다.
class CodeCheckStore {
  CodeCheckStore(this._file);

  /// 파일에 쓰지 않는 저장소(테스트·데모용).
  CodeCheckStore.memory() : _file = null;

  final Future<File> Function()? _file;
  Map<String, CodeCheckResult>? _cache;
  Future<void> _writing = Future.value();

  Future<Map<String, CodeCheckResult>> load() async => Map.unmodifiable(_cache ??= await _read());

  Future<void> save(CodeCheckResult result) async {
    final next = {...await load(), result.projectId: result};
    _cache = next;
    _writing = _writing.then((_) => _write(next));
    await _writing;
  }

  /// [projectId] 의 검사 결과를 지운다(#222). 파일에서도 뺀다. 못 써도 예외를 내지 않는다([save] 와 같게).
  Future<void> remove(String projectId) async {
    final next = {...await load()}..remove(projectId);
    _cache = next;
    _writing = _writing.then((_) => _write(next));
    await _writing;
  }

  Future<Map<String, CodeCheckResult>> _read() async {
    try {
      final f = _file;
      if (f == null) return {};
      final file = await f();
      if (!await file.exists()) return {};
      final json = _map(jsonDecode(await file.readAsString()));
      final out = <String, CodeCheckResult>{};
      for (final MapEntry(:key, :value) in json.entries) {
        try {
          out[key] = CodeCheckResult.fromJson(_map(value));
        } on Object {
          // 한 프로젝트만 모양이 틀리면 그것만 건너뛴다.
        }
      }
      return out;
    } on Object {
      return {}; // 깨진 파일이면 결과 없이 시작한다. 다음 저장 때 새로 쓴다.
    }
  }

  Future<void> _write(Map<String, CodeCheckResult> all) async {
    try {
      final f = _file;
      if (f == null) return;
      final file = await f();
      await file.parent.create(recursive: true);
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(jsonEncode({for (final MapEntry(:key, :value) in all.entries) key: value.toJson()}), flush: true);
      await tmp.rename(file.path);
    } on Object {
      // 저장이 실패해도 결과는 화면에 그대로 보인다.
    }
  }
}

/// 지금 기준 이름인가. 예전 결과·AI 답에 섞인 `performance` 는 false.
bool _known(Object? name) => CheckCriterion.values.any((c) => c.name == name);

List<CriterionResult> _allCriteria(List<CriterionResult> items) => [
      for (final c in CheckCriterion.values) items.firstWhere((r) => r.criterion == c, orElse: () => throw FormatException('${c.name} 결과가 없어요')),
    ];

T _byName<T extends Enum>(List<T> values, Object? name) => values.firstWhere((v) => v.name == name, orElse: () => throw FormatException('$name 은 모르는 값이에요'));

String _string(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : throw const FormatException('글이 아니에요');

/// 빈 글이 아니면 앞뒤 빈칸을 뺀 글, 아니면 null.
String? _optional(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;

/// 목록 안의 빈 글이 아닌 글만.
List<String> _strings(Object? v) => [for (final e in v is List ? v : const []) ?_optional(e)];

Map<String, Object?> _map(Object? v) => v is Map ? v.cast<String, Object?>() : throw const FormatException('맵이 아니에요');

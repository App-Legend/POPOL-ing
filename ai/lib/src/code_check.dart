import 'dart:convert';
import 'dart:io';

import 'redact.dart';
import 'reply_json.dart';

/// AI-04 코드 점검의 기준 6개(기획서 §2 '코드 점검').
///
/// 처음 4개를 #223 에서 3개로 합쳤다(넓게 물으니 같은 파일을 보고 비슷한 말을 해서). 기준마다 다른 예/아니요 질문을 묻게 되면서
/// 같은 말을 되풀이하지 않아 다시 6개로 나눴다(12/09). 그 전에 저장한 결과는 [CodeCheckResult.legacy] 로 읽는다.
enum CheckCriterion {
  security('보안', appChecks: true),
  errors('오류 처리'),
  memory('메모리·성능', appChecks: true),
  api('API 설계'),
  docs('README·테스트', appChecks: true),
  commits('커밋 기록');

  const CheckCriterion(this.label, {this.appChecks = false});

  final String label;

  /// 앱이 규칙으로 세는 것("앱이 확인" 줄)이 있는 기준. 없는 기준은 그 줄을 보여 주지 않는다.
  final bool appChecks;
}

/// 기준마다의 상태. 점수는 쓰지 않는다(AI 가 같은 코드에도 매번 다른 숫자를 줄 수 있어서).
enum CheckLevel {
  danger('위험'),
  caution('주의'),
  good('좋음'),

  /// 앱이 센 것도 없고 질문도 모두 `확인 못 함`이다. 못 본 것을 좋음으로 오해하지 않게 따로 둔다(12/09).
  unchecked('확인 못 함');

  const CheckLevel(this.label);

  final String label;
}

/// AI 에게 묻는 예/아니요 질문(기획서 §2 '코드 점검' 표, 12/08).
///
/// 셀 수 있거나 파일 이름·글자 모양으로 아는 것은 앱이 확인하고([AppFinding]), 여기에는 코드 뜻을 읽어야 아는 것만 둔다.
enum CheckQuestion {
  sqlConcat(CheckCriterion.security, CheckLevel.danger, '사용자 입력을 DB 명령(SQL)에 이어 붙이는 곳이 있나'),
  missingAuth(CheckCriterion.security, CheckLevel.danger, '다른 API에는 있는 로그인 확인이 빠진 API가 있나'),
  trustClientUserId(CheckCriterion.security, CheckLevel.danger, '요청에 담긴 사용자 번호(userId 등)를 확인 없이 믿어 남의 데이터를 읽거나 바꿀 수 있나'),
  plainPassword(CheckCriterion.security, CheckLevel.danger, '비밀번호를 해시하지 않고 저장하나'),
  rawHtml(CheckCriterion.security, CheckLevel.danger, '사용자 입력을 HTML에 그대로 넣는 곳이 있나'),
  swallowedError(CheckCriterion.errors, CheckLevel.caution, '오류를 잡고 아무것도 하지 않는 곳이 있나'),
  uncheckedResult(CheckCriterion.errors, CheckLevel.caution, '실패할 수 있는 결과를 확인 없이 쓰나'),
  bulkLoad(CheckCriterion.memory, CheckLevel.caution, '큰 데이터를 한 번에 메모리에 올리나(파일 전체 읽기, 페이지를 나누지 않은 DB 전체 조회 등)'),
  unboundedGrowth(CheckCriterion.memory, CheckLevel.caution, '계속 쌓이기만 하고 비우지 않는 목록·캐시·전역 변수가 있나'),
  unclosedResource(CheckCriterion.memory, CheckLevel.caution, '열고 닫지 않는 연결·파일·타이머·이벤트 리스너가 있나'),
  callInLoop(CheckCriterion.memory, CheckLevel.caution, '반복문 안에서 DB·네트워크를 부르나'),
  inconsistentApi(CheckCriterion.api, CheckLevel.caution, 'API마다 응답 모양이나 오류 코드가 제각각인가(오류인데 200, 모든 오류가 500 등)'),
  readmeMismatch(CheckCriterion.docs, CheckLevel.danger, 'README의 실행 명령·포트·필요한 도구·기능이 앱이 아는 실행 정보와 다른가'),
  vagueCommits(CheckCriterion.commits, CheckLevel.caution, '커밋 제목만 보고 무엇을 바꿨는지 알 수 없는 커밋이 절반을 넘나');

  const CheckQuestion(this.criterion, this.ifFound, this.text);

  final CheckCriterion criterion;

  /// `있음`일 때의 기준 상태. 보안 질문과 README 질문은 위험, 나머지는 주의(메모리·성능은 코드 모양으로 짐작한 가능성이라 주의).
  final CheckLevel ifFound;
  final String text;
}

/// 질문이 `있음`일 때 왜 문제인지, 처음 보는 사람도 알 수 있게 푼 설명. 코드 뜻과 상관없이 늘 같은 글이라 AI 에게 쓰게 하지 않는다.
extension CheckQuestionRisk on CheckQuestion {
  String get risk => switch (this) {
        CheckQuestion.sqlConcat => '입력한 글에 SQL 조각이 섞여 있으면 DB가 그것을 명령으로 실행해요. 다른 사람의 정보를 빼 가거나 데이터를 지울 수 있는, 가장 흔한 해킹 방식이에요.',
        CheckQuestion.missingAuth => '로그인 확인이 없는 API는 주소만 알면 누구나 부를 수 있어요. 로그인하지 않은 사람이 데이터를 읽거나 지우거나 바꿀 수 있어요.',
        CheckQuestion.trustClientUserId => '요청에 적힌 사용자 번호는 보낸 사람이 마음대로 바꿀 수 있어요. 그대로 믿으면 번호만 바꿔서 다른 사람의 데이터를 보거나 고칠 수 있어요.',
        CheckQuestion.plainPassword => '비밀번호를 그대로 저장하면 DB가 한 번만 유출돼도 모든 사용자의 비밀번호가 드러나요. 같은 비밀번호를 다른 사이트에서 쓰는 사람까지 피해를 봐요.',
        CheckQuestion.rawHtml => '입력한 글을 HTML에 그대로 넣으면 악성 스크립트가 다른 사용자의 화면에서 실행될 수 있어요. 로그인 정보를 훔치거나 가짜 화면을 띄우는 데 쓰여요.',
        CheckQuestion.swallowedError => '오류를 잡고 아무것도 하지 않으면 문제가 나도 아무도 몰라요. 데이터가 조용히 틀어지고, 나중에 원인을 찾기 어려워져요.',
        CheckQuestion.uncheckedResult => '실패할 수 있는 결과(없는 값, 실패한 요청)를 확인 없이 쓰면 앱이 갑자기 멈추거나 빈 값 때문에 엉뚱하게 동작해요.',
        CheckQuestion.bulkLoad => '큰 데이터를 한 번에 올리면 메모리가 꽉 차서 앱이 느려지거나 꺼질 수 있어요. 데이터가 늘수록 더 심해져요.',
        CheckQuestion.unboundedGrowth => '쌓이기만 하고 비우지 않으면 오래 켜 둘수록 메모리가 늘어요. 결국 느려지거나 꺼져요.',
        CheckQuestion.unclosedResource => '열어 둔 연결·파일·타이머를 닫지 않으면 계속 자원을 붙잡고 있어요. 쌓이면 새 연결을 못 열거나 앱이 느려져요.',
        CheckQuestion.callInLoop => '반복할 때마다 DB나 네트워크를 부르면 횟수만큼 기다려요. 데이터가 많아질수록 눈에 띄게 느려져요.',
        CheckQuestion.inconsistentApi => '응답 모양이나 오류 코드가 제각각이면, 이 API를 쓰는 쪽이 경우마다 따로 처리해야 해서 버그가 생기기 쉬워요.',
        CheckQuestion.readmeMismatch => 'README와 실제가 다르면 처음 쓰는 사람이 따라 해도 실행되지 않아요. 팀원이나 평가하는 사람이 앱을 켜 보지도 못할 수 있어요.',
        CheckQuestion.vagueCommits => '커밋 제목만으로 무엇을 바꿨는지 알 수 없으면, 문제가 생겼을 때 어느 변경이 원인인지 찾기 어렵고 팀원이 작업 기록을 이해하기 힘들어요.',
      };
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
  const AppFinding(this.text, this.level, {this.fix, this.why});

  final String text;
  final CheckLevel level;
  final String? fix;

  /// 왜 문제인지 풀어 쓴 설명. `좋음`이 아닌 줄에만 보여 준다.
  final String? why;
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
  final commit = q == CheckQuestion.vagueCommits;
  // AI 가 경로를 `./a.js`·`a\b.js` 처럼 써도 보낸 경로(`a.js`·`a/b.js`)에 맞춰 본다
  String norm(String e) => commit ? e : e.replaceAll(r'\', '/').replaceFirst(RegExp(r'^\./'), '');
  bool sent(String e) => commit ? commits.contains(e) : files.contains(_lineRef.firstMatch(e)?.group(1));
  final evidence = [for (final e in _strings(j['evidence']).map(norm)) if (sent(e)) e];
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
  if (bad.isEmpty) {
    // 앱이 센 줄도 없고 질문도 모두 확인 못 함이면 본 것이 없다. 좋음으로 보이지 않게 따로 둔다(12/09)
    final saw = findings.isNotEmpty || mine.any((a) => a.answer != QuestionAnswer.unchecked);
    return saw
        ? CriterionResult(criterion: c, level: CheckLevel.good, reason: '확인한 것에서는 문제를 찾지 못했어요.', answers: mine)
        : CriterionResult(criterion: c, level: CheckLevel.unchecked, reason: '보낸 것에서 볼 곳이 없어 확인하지 못했어요.', answers: mine);
  }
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

  /// 이 기준 질문들의 답([CheckQuestion] 순서, 12/08). 예전 결과에는 없다.
  final List<QuestionResult> answers;

  /// 보낸 것 중에 볼 곳이 없어 `확인 못 함`인 질문 수. 화면에는 개수만 보여 준다(기획서 §2).
  int get uncheckedCount => answers.where((a) => a.answer == QuestionAnswer.unchecked).length;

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
    this.readme,
    this.hasRunInfo = false,
    this.commitCount = 0,
    this.legacy = false,
  });

  /// 기준을 6개로 나누기 전(12/09 전)에 저장한 결과. 새 기준에 맞출 수 없어 기준별 결과 없이 시각만 남기고,
  /// "AI 검사를 시작해 주세요"로 보인다. 파일은 지우지 않고 다음 검사 때 덮어쓴다.
  final bool legacy;

  final String projectId;
  final DateTime at;
  final String model;

  /// 보낸 코드 파일 경로.
  final List<String> files;

  /// 보낼 때 가린 비밀값 줄 수.
  final int hiddenSecrets;

  /// 기준마다 하나, [CheckCriterion] 순서.
  final List<CriterionResult> results;

  /// 함께 보낸 README 경로·앱이 아는 실행 정보·커밋 수(12/08). 예전 결과에는 없다.
  final String? readme;
  final bool hasRunInfo;
  final int commitCount;

  int count(CheckLevel level) => results.where((r) => r.level == level).length;

  /// 결과 화면 "보낸 것" 줄. 예: `코드 파일 5개 · README · 실행 정보 · 커밋 30개 · 가린 비밀값 2개`
  String get sentLabel => [
        '코드 파일 ${files.length}개',
        if (readme != null) 'README',
        if (hasRunInfo) '실행 정보',
        if (commitCount > 0) '커밋 $commitCount개',
        '가린 비밀값 $hiddenSecrets개',
      ].join(' · ');

  /// 가장 급한 한 줄: 위험 → 주의 → 좋음 → 확인 못 함 순으로 처음 것의 이유. 예전 결과면 다시 검사 안내.
  String get mostUrgent =>
      legacy ? '예전 방식으로 검사했어요 · AI 검사를 시작해 주세요' : ([...results]..sort((a, b) => a.level.index.compareTo(b.level.index))).first.reason;

  /// 상태별 개수. 예: `위험 1 · 주의 2 · 좋음 1 · 확인 못 함 2`. 0 인 상태는 뺀다. 예전 결과면 `예전 방식`.
  String get countsLabel => legacy ? '예전 방식' : [for (final l in CheckLevel.values) if (count(l) > 0) '${l.label} ${count(l)}'].join(' · ');

  Map<String, Object?> toJson() => {
        'projectId': projectId,
        'at': at.toIso8601String(),
        'model': model,
        'files': files,
        'hiddenSecrets': hiddenSecrets,
        'results': [for (final r in results) r.toJson()],
        if (readme != null) 'readme': readme,
        if (hasRunInfo) 'runInfo': true,
        if (commitCount > 0) 'commits': commitCount,
      };

  /// 기준 6개가 다 있으면 그대로, 하나라도 없으면(기준 3·4개로 저장한 예전 결과) [legacy] 로 읽는다.
  factory CodeCheckResult.fromJson(Map<String, Object?> j) {
    final known = [
      for (final r in (j['results'] as List?) ?? const [])
        if (_known(_map(r)['criterion'])) CriterionResult.fromJson(_map(r)),
    ];
    final complete = CheckCriterion.values.every((c) => known.any((r) => r.criterion == c));
    return CodeCheckResult(
      projectId: _string(j['projectId']),
      at: DateTime.tryParse(_string(j['at'])) ?? (throw const FormatException('시각이 아니에요')),
      model: _string(j['model']),
      files: [for (final f in (j['files'] as List?) ?? const []) if (f is String) f],
      hiddenSecrets: j['hiddenSecrets'] is int ? j['hiddenSecrets']! as int : 0,
      readme: _optional(j['readme']),
      hasRunInfo: j['runInfo'] == true,
      commitCount: j['commits'] is int ? j['commits']! as int : 0,
      results: complete ? [for (final c in CheckCriterion.values) known.firstWhere((r) => r.criterion == c)] : const [],
      legacy: !complete,
    );
  }
}

/// 보낼 파일 하나(경로와 내용). C 의 규칙 검사(`ProjectScan`, #107)가 고른다.
class CodeCheckFile {
  const CodeCheckFile(this.path, this.text);

  /// 프로젝트 폴더 기준 경로.
  final String path;
  final String text;
}

/// 앱이 아는 실행 정보(기획서 §2 'AI가 보는 것', 12/08). README 가 실제와 맞는지 볼 때 쓴다.
///
/// 내 컴퓨터 경로(도구 설치 경로 등)·`.env` 값은 넣지 않는다.
class RunInfo {
  const RunInfo({this.items = const [], this.tools = const [], this.lastRunSucceeded, this.apis = const []});

  /// 실행 항목별 이름·명령·포트. 예: `api: node server.js · 포트 3001`
  final List<String> items;

  /// 환경 점검에서 찾은 도구 이름·버전. 예: `node 20.11.0`
  final List<String> tools;

  /// 마지막 전체 실행이 성공했는가. 전체 실행을 한 번도 안 했으면 null(설정의 명령과만 비교한다).
  final bool? lastRunSucceeded;

  /// 등록 분석이 찾은 API(방식·경로). 예: `GET /products`
  final List<String> apis;
}

/// 커밋 하나: 번호·제목(메시지 첫 줄)·바꾼 파일 이름. 본문과 작성자 이름·이메일은 담지 않는다.
class CommitInfo {
  const CommitInfo(this.hash, this.subject, this.files);

  final String hash;
  final String subject;
  final List<String> files;
}

/// 코드 파일과 따로 보내는 것(12/08): README·앱이 아는 실행 정보·최근 커밋. 없으면 빈 값.
class CheckExtras {
  const CheckExtras({this.readme, this.runInfo, this.commits = const []});

  final CodeCheckFile? readme;
  final RunInfo? runInfo;
  final List<CommitInfo> commits;
}

/// 코드 점검에 쓸 재료: 보낼 파일(최대 5개)과 기준별 "앱이 확인" 줄.
///
/// 진짜 구현은 C 의 `ProjectScan`(#107)을 이 모양으로 바꾸는 `ProjectScanSource`.
abstract interface class CodeCheckSource {
  Future<List<CodeCheckFile>> filesToSend(String projectId);

  /// 기준별로 앱이 규칙으로 센 것과 그 줄이 정하는 상태. 예: `.gitignore에 .env 없음` → 주의
  Future<Map<CheckCriterion, List<AppFinding>>> appFindings(String projectId);

  /// 코드 파일과 따로 보낼 README·실행 정보·커밋.
  Future<CheckExtras> extras(String projectId);

  /// 규칙 검사가 비밀값처럼 보인다고 짚은 줄(`경로:줄`). [prepareCodeCheck] 가 내 가리기 규칙과 합쳐 가린다.
  Future<Set<String>> hiddenLines(String projectId);

  /// 기억해 둔 검사 결과를 버린다. 다음에 물으면 새로 훑는다.
  void forget(String projectId);
}

/// 보낼 파일 수의 상한(기획서 §2).
const maxCheckFiles = 5;

/// 보낼 커밋 수의 상한(기획서 §2).
const maxCheckCommits = 30;

/// 보내기 직전 모양: 비밀값처럼 보이는 줄을 `●●●` 로 바꾼 글과 바꾼 곳.
class PreparedCheck {
  const PreparedCheck({
    required this.prompt,
    required this.files,
    required this.hiddenAt,
    this.readme,
    this.hasRunInfo = false,
    this.commits = const [],
    this.findings = const {},
  });

  /// 앱이 아는 실행 정보를 함께 보냈는가.
  final bool hasRunInfo;

  final String prompt;

  /// 보낸 코드 파일 경로(README 는 [readme]).
  final List<String> files;

  /// 가린 곳. 파일은 `경로:줄`, 실행 정보는 `실행 정보:줄`, 커밋은 `커밋:번호`.
  final List<String> hiddenAt;

  /// 보낸 README 경로. 안 보냈으면 null.
  final String? readme;

  /// 보낸 커밋 번호.
  final List<String> commits;

  /// 함께 보낸 "앱이 확인" 줄. 답을 읽을 때 기준 상태에 넣는다.
  final Map<CheckCriterion, List<AppFinding>> findings;
}

/// 파일·"앱이 확인" 줄·README·실행 정보·커밋으로 보낼 글을 만든다. 비밀값처럼 보이는 줄은 통째로 `●●●` 로 바꾼다.
///
/// 가리는 줄: 내 가리기 규칙([redactSecrets])에 걸리거나, 규칙 검사가 짚은 [hideLines](`경로:줄`)에 있는 줄. 둘 중 하나라도 걸리면 가린다.
/// 코드 파일은 [maxCheckFiles] 개, 커밋은 [maxCheckCommits] 개까지. README 는 코드 파일과 따로 센다.
PreparedCheck prepareCodeCheck(
  List<CodeCheckFile> files,
  Map<CheckCriterion, List<AppFinding>> findings, {
  CodeCheckFile? readme,
  RunInfo? runInfo,
  List<CommitInfo> commits = const [],
  Iterable<String> secrets = const [],
  Set<String> hideLines = const {},
}) {
  final picked = files.take(maxCheckFiles).toList();
  final sentCommits = commits.take(maxCheckCommits).toList();
  final hiddenAt = <String>[];
  final out = StringBuffer();
  bool secret(String line) => redactSecrets(line, secrets: secrets).count > 0;
  for (final c in CheckCriterion.values) {
    final lines = findings[c] ?? const <AppFinding>[];
    if (lines.isNotEmpty) out.writeln('[앱이 확인 · ${c.name}] ${lines.map((f) => f.text).join(' / ')}');
  }
  for (final f in [...picked, ?readme]) {
    out.writeln('=== ${f.path} ===');
    for (final (i, line) in f.text.split('\n').indexed) {
      final at = '${f.path}:${i + 1}';
      if (hideLines.contains(at) || secret(line)) {
        hiddenAt.add(at);
        out.writeln('${i + 1}: ●●●');
      } else {
        out.writeln('${i + 1}: $line');
      }
    }
  }
  if (runInfo != null) {
    out.writeln('[실행 정보]');
    final lines = [
      for (final s in runInfo.items) '실행 항목 · $s',
      for (final t in runInfo.tools) '도구 · $t',
      '마지막 전체 실행 · ${switch (runInfo.lastRunSucceeded) { true => '성공', false => '실패', null => '기록 없음' }}',
      for (final a in runInfo.apis) 'API · $a',
    ];
    for (final (i, line) in lines.indexed) {
      if (secret(line)) {
        hiddenAt.add('실행 정보:${i + 1}');
        out.writeln('●●●');
      } else {
        out.writeln(line);
      }
    }
  }
  for (final c in sentCommits) {
    final line = '[커밋] ${c.hash} ${c.subject} · 파일 ${c.files.join(', ')}';
    if (secret(line)) {
      hiddenAt.add('커밋:${c.hash}');
      out.writeln('[커밋] ${c.hash} ●●●');
    } else {
      out.writeln(line);
    }
  }
  return PreparedCheck(
    prompt: out.toString(),
    files: [for (final f in picked) f.path],
    hiddenAt: hiddenAt,
    readme: readme?.path,
    commits: [for (final c in sentCommits) c.hash],
    findings: findings,
    hasRunInfo: runInfo != null,
  );
}

/// AI 에 주는 지시. 상태는 고르게 하지 않고 질문마다 예/아니요만 받는다(상태는 [judgeCriterion] 이 규칙으로 정한다). 답은 JSON 하나로만 받는다.
final codeCheckSystem = [
  '너는 개인 프로젝트를 살펴보는 코드 점검 도우미다. 받은 코드 파일·README·[실행 정보]·[커밋] 줄만 근거로 아래 질문마다 답한다.',
  '질문:',
  for (final q in CheckQuestion.values) '- ${q.name}: ${q.text}',
  '답(answer)은 yes(있음)·no(없음)·unknown(보낸 것에 볼 곳이 없어 판단할 수 없음) 중 하나다. 짐작으로 yes 를 고르지 않는다.',
  'yes 이면 reason(한 줄 이유)·fix(고칠 방법)·evidence(근거)를 꼭 쓴다. evidence 는 보낸 파일의 "경로:줄"(README 도 같다)이고, '
      'vagueCommits 만 [커밋] 줄의 커밋 번호다. 보내지 않은 파일은 근거로 쓰지 않는다.',
  'readmeMismatch 는 README 의 실행 명령·포트·필요한 도구·기능을 [실행 정보]와 비교한다. README 가 없으면 unknown 이다.',
  'vagueCommits 는 [커밋] 줄의 제목과 바꾼 파일을 보고 판단한다. [커밋] 줄이 없으면 unknown 이다.',
  '[앱이 확인] 줄은 앱이 규칙으로 센 것이라 다시 판단하지 않는다. ●●● 는 가린 비밀값이니 내용을 짐작하지 않는다. 점수는 매기지 않는다. 한국어 존댓말로 짧게 쓴다.',
  '답은 다른 글 없이 JSON 하나: {"answers":[{"id":"sqlConcat","answer":"yes","reason":"한 줄 이유","fix":"고칠 방법","evidence":["경로:줄"]},{"id":"plainPassword","answer":"no"}, ...]}',
].join('\n');

/// AI 답을 읽어 기준 6개의 결과를 규칙으로 정한다([parseQuestionAnswers] → [judgeCriterion]). `answers` 가 없으면 null.
///
/// 근거로 받는 것은 [sent] 로 보낸 코드 파일·README·커밋뿐이고, 함께 보낸 "앱이 확인" 줄도 상태에 넣는다.
CodeCheckResult? parseCodeCheck(String reply, {required String projectId, required DateTime at, required String model, required PreparedCheck sent}) {
  final answers = parseQuestionAnswers(reply, sentFiles: [...sent.files, ?sent.readme], sentCommits: sent.commits);
  if (answers == null) return null;
  return CodeCheckResult(
    projectId: projectId,
    at: at,
    model: model,
    files: sent.files,
    hiddenSecrets: sent.hiddenAt.length,
    results: [for (final c in CheckCriterion.values) judgeCriterion(c, findings: sent.findings[c] ?? const [], answers: answers)],
    readme: sent.readme,
    hasRunInfo: sent.hasRunInfo,
    commitCount: sent.commits.length,
  );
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

/// 지금 기준 이름인가. 예전 결과에 섞인 `config`·`quality`·`release`·`performance` 는 false.
bool _known(Object? name) => CheckCriterion.values.any((c) => c.name == name);

T _byName<T extends Enum>(List<T> values, Object? name) => values.firstWhere((v) => v.name == name, orElse: () => throw FormatException('$name 은 모르는 값이에요'));

String _string(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : throw const FormatException('글이 아니에요');

/// 빈 글이 아니면 앞뒤 빈칸을 뺀 글, 아니면 null.
String? _optional(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;

/// 목록 안의 빈 글이 아닌 글만.
List<String> _strings(Object? v) => [for (final e in v is List ? v : const []) ?_optional(e)];

Map<String, Object?> _map(Object? v) => v is Map ? v.cast<String, Object?>() : throw const FormatException('맵이 아니에요');

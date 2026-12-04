import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import 'ai_request.dart';
import 'analysis_history.dart';
import 'api_key_dialog.dart';
import 'api_key_store.dart';
import 'ci_failure_analysis.dart';
import 'failure_analysis.dart' show Likelihood, likelihoodLabel;
import 'messages.dart';
import 'redact.dart';

/// 보내기 전 확인 창에 쓰는 분석 이름.
const ciFailureRequestName = 'CI 실패 원인 분석';

const _sendNote = 'GitHub에서 읽은 실패 단계의 오류 표시와 로그 끝부분만 보내요. GitHub 토큰과 .env 값은 보내지 않아요.';
const _caution = 'AI 결과는 틀릴 수 있어요. 근거(파일·줄, 로그 줄)를 확인한 뒤 판단해 주세요.';

/// AI-05 CI 실패 원인 분석 패널(#97). Git 탭에서 CI 가 실패한 PR 아래에 붙는다.
class CiFailureAnalysisPanel extends StatefulWidget {
  const CiFailureAnalysisPanel({
    super.key,
    required this.projectId,
    required this.folder,
    required this.pull,
    required this.ci,
    required this.client,
    required this.keys,
    this.checkKey,
    this.onRecord,
    this.openUrl,
  });

  final String projectId;

  /// 그 프로젝트의 저장소 폴더.
  final String folder;
  final PullCi pull;

  /// 실패 단계의 로그를 읽는다.
  final GitHubCi ci;
  final LlmClient client;
  final ApiKeyStore keys;
  final ApiKeyCheck? checkKey;

  /// 분석이 끝나면(답 받음·보내지 못함) 기록 하나를 넘긴다.
  final void Function(AnalysisRecord record)? onRecord;

  /// 주소를 브라우저로 연다. 있으면 결과 아래에 실패한 단계의 [로그 전체]를 둔다. 없으면 그 버튼을 그리지 않는다.
  final Future<void> Function(Uri url)? openUrl;

  @override
  State<CiFailureAnalysisPanel> createState() => _CiFailureAnalysisPanelState();
}

class _CiFailureAnalysisPanelState extends State<CiFailureAnalysisPanel> {
  /// 마지막으로 보낸 글의 입력. 답 읽기가 이 입력의 번호로 근거를 찾는다.
  CiFailureInput? _input;

  /// 보낼 때마다 GitHub 에서 새로 읽는다.
  Future<String> _content() async {
    final input = CiFailureInput(pull: widget.pull, logs: await widget.ci.failedJobLogs(widget.folder, widget.pull));
    _input = input;
    return input.prompt;
  }

  @override
  Widget build(BuildContext context) => AiRequestView<List<CiCandidate>>(
        client: widget.client,
        keys: widget.keys,
        requestName: ciFailureRequestName,
        content: _content,
        parse: (reply) => parseCiFailure(reply, _input!),
        done: (context, candidates, again) => _done(candidates, again),
        startLabel: '원인 분석',
        againLabel: '다시 분석',
        system: ciFailureSystem,
        notes: const [_sendNote],
        checkKey: widget.checkKey,
        onDone: (candidates) => _record(
          AnalysisOutcome.received,
          candidates.first.cause,
          [
            for (final c in candidates) ...[
              '원인 후보 · ${likelihoodLabel(c.likelihood)}: ${c.cause}',
              for (final a in c.annotations) '근거: ${redactSecrets(ciAnnotationLabel(a)).text}',
              for (final line in c.logLines) '근거 로그: ${redactSecrets(line).text}',
              for (final (i, fix) in c.fixes.indexed) '고칠 방법 ${i + 1}. $fix',
            ],
          ].join('\n'),
        ),
        onFailed: (failure) => _record(AnalysisOutcome.failed, llmErrorText(failure).title, null),
        onUnreadable: () => _record(AnalysisOutcome.received, 'AI 답을 읽지 못했어요.', null),
      );

  void _record(AnalysisOutcome outcome, String title, String? body) => widget.onRecord?.call(AnalysisRecord(
        kind: AnalysisKind.ci,
        projectId: widget.projectId,
        title: title,
        body: body,
        sentSummary: 'PR #${widget.pull.number} · ${_input?.sentSummary ?? '실패한 단계'}',
        model: outcome == AnalysisOutcome.received ? widget.client.modelName : null,
        at: DateTime.now(),
        outcome: outcome,
      ));

  Widget _done(List<CiCandidate> candidates, VoidCallback again) {
    const body = TextStyle(fontSize: 14, height: 1.6);
    const label = TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: C.text2);
    const muted = TextStyle(fontSize: 13, color: C.muted, height: 1.6);
    final evidence = mono.copyWith(fontSize: 12, color: C.text2);
    // 실패한 단계의 GitHub 주소. 연 곳이 없으면 버튼을 두지 않는다.
    final failedJob = widget.pull.jobs.where((j) => j.state == CiState.failed && j.url.startsWith('https://')).firstOrNull;
    final open = widget.openUrl;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [
      Text('방금 · 보낸 것: ${_input?.sentSummary ?? '실패한 단계 로그'}', style: muted),
      for (final (i, c) in candidates.indexed)
        Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
          // 첫 후보가 가장 그럴듯한 원인이다. 가능성이 높지 않으면 글자로 함께 적는다.
          Text(
            i == 0
                ? '가장 그럴듯한 원인${c.likelihood == Likelihood.high ? '' : ' · 가능성 ${likelihoodLabel(c.likelihood)}'}'
                : '다른 원인 후보 · 가능성 ${likelihoodLabel(c.likelihood)}',
            style: label,
          ),
          Text(c.cause, style: body),
          if (c.annotations.isNotEmpty || c.logLines.isNotEmpty) ...[
            const Text('근거', style: label),
            for (final a in c.annotations) Text(redactSecrets(ciAnnotationLabel(a)).text, style: evidence),
            // 보낸 글은 AiSender 가 가렸다. 화면의 근거 줄도 같이 가린다.
            for (final line in c.logLines) Text(redactSecrets(line).text, style: evidence),
          ],
          if (c.fixes.isNotEmpty) ...[
            const Text('이렇게 해 보세요', style: label),
            for (final (i, fix) in c.fixes.indexed) Text('${i + 1}. $fix', style: body),
          ],
        ]),
      const Text(_caution, style: muted),
      Row(mainAxisAlignment: MainAxisAlignment.end, spacing: 8, children: [
        if (open != null && failedJob != null) Btn('${failedJob.name} 로그 전체', onPressed: () => open(Uri.parse(failedJob.url))),
        Btn('다시 분석', onPressed: again),
      ]),
    ]);
  }
}

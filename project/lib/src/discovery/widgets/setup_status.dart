import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import '../setup_controller.dart';
import '../skipped_note.dart';
import 'ai_busy.dart';
import 'confirm_services_dialog.dart';

/// 실행 항목이 없는 프로젝트의 카드·대시보드 빈 자리(`ProjectSetupPanels.setup`). 분석 상태와 다음 버튼을 보여 준다.
class SetupStatus extends StatefulWidget {
  const SetupStatus({super.key, required this.project, required this.controller, this.ai, required this.onEdit, this.showActions = true});

  final Project project;
  final SetupController controller;

  /// AI-01. 없으면 [AI로 파악하기] 를 숨긴다.
  final AiProjectAnalyzer? ai;

  /// [직접 적기] — 설정 탭으로.
  final VoidCallback onEdit;

  /// false 면 [다시 분석]·[AI로 파악하기]·[직접 적기] 를 두지 않고 상태와 안내만 보여 준다(개발 홈 카드).
  /// 프로젝트 화면에서는 true 라 지금처럼 버튼으로 다시 분석할 수 있다.
  final bool showActions;

  @override
  State<SetupStatus> createState() => _SetupStatusState();
}

class _SetupStatusState extends State<SetupStatus> {
  @override
  void initState() {
    super.initState();
    if (widget.controller.stateOf(widget.project) == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => widget.controller.ensure(widget.project));
    }
  }

  static String _step(AnalysisStep s) => switch (s) {
        AnalysisStep.stack => '기술 스택 확인',
        AnalysisStep.structure => '구조 파악',
        AnalysisStep.services => '실행 방법 찾기',
        AnalysisStep.done => '마무리',
      };

  Future<void> _confirm(ProjectAnalysis a) async {
    if (await showConfirmServicesDialog(context, a)) await widget.controller.confirm(widget.project);
  }

  /// AI 가 도는 동안 버튼 자리에 로딩을 보인다.
  bool _aiBusy = false;

  Future<void> _ai(ProjectAnalysis base) async {
    if (_aiBusy) return;
    setState(() => _aiBusy = true);
    try {
      final r = await widget.ai!.analyze(context, widget.project.folderPath, base);
      if (r != null) await widget.controller.merge(widget.project, r);
    } finally {
      if (mounted) setState(() => _aiBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) {
          const small = TextStyle(fontSize: 13.5, color: C.text2);
          Widget column(List<Widget> children) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, spacing: 8, children: children);
          Widget headline(ProjectAnalysis a) => a.headline.isEmpty ? const SizedBox.shrink() : Text(a.headline, style: small);
          return switch (widget.controller.stateOf(widget.project)) {
            null => const StatusChip('분석 중…', C.idle),
            Analyzing(:final step) => Row(mainAxisSize: MainAxisSize.min, spacing: 8, children: [
                const StatusChip('분석 중…', C.idle),
                Text(_step(step), style: small),
              ]),
            NeedsConfirm(:final analysis) => column([
                const StatusChip('실행 방법 확인 필요', C.warn),
                headline(analysis),
                Btn('실행 방법 확인', primary: true, small: true, onPressed: () => _confirm(analysis)),
              ]),
            NotFound(:final analysis) => column([
                const StatusChip('실행 방법 못 찾음', C.idle),
                headline(analysis),
                if (skippedNote(analysis, fix: '[직접 적기]로 고칠 수 있어요.') case final note?) Text(note, style: small),
                // 빈 폴더로 등록한 뒤 코드를 넣으면 저장된 '못 찾음' 이 그대로라, 다시 분석하는 길이 필요하다(#217)
                Text(
                  // index.html 은 실행할 서버가 없는 정적 웹 페이지다. 이미 코드가 있어 '나중에 넣었다면' 안내는 맞지 않다.
                  !widget.showActions
                      ? '실행 방법은 프로젝트 화면에서 다시 찾거나 직접 적을 수 있어요.'
                      : File('${widget.project.folderPath}/index.html').existsSync()
                          ? 'index.html 은 실행 없이 브라우저로 바로 열기 가능'
                          : analysis.parts.isEmpty
                              ? '나중에 코드를 넣었다면 [다시 분석]으로 실행 방법을 다시 찾아요.'
                              : '[다시 분석]으로 코드를 다시 살펴봐요.',
                  style: small,
                ),
                if (widget.showActions)
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    Btn('다시 분석', small: true, onPressed: () => widget.controller.analyze(widget.project)),
                    if (widget.ai != null) _aiBusy ? const AiBusy() : Btn('AI로 파악하기', small: true, onPressed: () => _ai(analysis)),
                    Btn('직접 적기', small: true, onPressed: widget.onEdit),
                  ]),
              ]),
            Failed(:final message) => column([
                Text(message, style: TextStyle(fontSize: 13.5, color: C.bad.$2)),
                if (widget.showActions) Btn('다시 분석', small: true, onPressed: () => widget.controller.analyze(widget.project)),
              ]),
            Configured() => const SizedBox.shrink(),
          };
        },
      );
}

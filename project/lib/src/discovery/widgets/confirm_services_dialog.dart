import 'package:flutter/widgets.dart';
import 'package:popoling_core/contracts.dart';

import '../../confirm_commands_dialog.dart';
import '../skipped_note.dart';

/// [실행 방법 확인] 창(FR-23). 앱이 찾은 명령은 남이 만든 설정처럼 확인받은 뒤에만 저장한다.
Future<bool> showConfirmServicesDialog(BuildContext context, ProjectAnalysis a) => confirmCommandsDialog(
      context,
      title: '실행 방법 확인',
      headline: a.headline,
      message: '[확인하고 저장]을 누르면 아래 명령을 popoling.yaml 에 저장해요. 저장한 뒤에 [전체 실행]으로 실행할 수 있어요.',
      services: a.services,
      confirmLabel: '확인하고 저장',
      note: [a.sources.contains(AnalysisSource.ai) ? 'AI가 찾았어요' : '규칙으로 찾았어요', ?skippedNote(a)].join('\n'),
    );

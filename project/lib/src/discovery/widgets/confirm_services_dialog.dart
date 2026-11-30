import 'package:flutter/material.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import '../../command_summary.dart';

/// [실행 방법 확인] 창(FR-23). 앱이 찾은 명령은 남이 만든 설정처럼 확인받은 뒤에만 저장한다.
Future<bool> showConfirmServicesDialog(BuildContext context, ProjectAnalysis a) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => Dialog(
        child: DialogBody('실행 방법 확인', maxWidth: 560, [
          if (a.headline.isNotEmpty) Text(a.headline, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          const Text('[확인하고 저장]을 누르면 아래 명령을 popoling.yaml 에 저장해요. 저장한 뒤에 [전체 실행]으로 실행할 수 있어요.',
              style: TextStyle(fontSize: 14, color: C.text2, height: 1.6)),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: C.headBg, border: Border.all(color: C.border), borderRadius: BorderRadius.circular(8)),
            child: SelectableText(summarizeCommands(a.services), style: mono.copyWith(fontSize: 12.5, color: C.text, height: 1.6)),
          ),
          Text(a.sources.contains(AnalysisSource.ai) ? 'AI가 찾았어요' : '규칙으로 찾았어요', style: const TextStyle(fontSize: 13, color: C.muted)),
          Row(mainAxisAlignment: MainAxisAlignment.end, spacing: 8, children: [
            OutlinedButton(autofocus: true, onPressed: () => closeDialog(c, false), child: const Text('취소')),
            FilledButton(onPressed: () => closeDialog(c, true), child: const Text('확인하고 저장')),
          ]),
        ]),
      ),
    ) ??
    false;

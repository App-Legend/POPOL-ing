import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import 'command_summary.dart';

/// 실행될 명령을 보여 주고 확인받는 창(남이 만든 설정·앱이 찾은 명령, FR-13·FR-23). 기본(Enter)은 [취소].
/// 확인 버튼을 누르면 true.
Future<bool> confirmCommandsDialog(
  BuildContext context, {
  required String title,
  required String message,
  required List<ServiceConfig> services,
  required String confirmLabel,
  String? headline,
  String? note,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => Dialog(
        child: DialogBody(title, maxWidth: 560, [
          if (headline != null && headline.isNotEmpty) Text(headline, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          Text(message, style: const TextStyle(fontSize: 14, color: C.text2, height: 1.6)),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: C.headBg, border: Border.all(color: C.border), borderRadius: BorderRadius.circular(8)),
            child: SelectableText(summarizeCommandsDetailed(services), style: mono.copyWith(fontSize: 12.5, color: C.text, height: 1.6)),
          ),
          if (note != null) Text(note, style: const TextStyle(fontSize: 13, color: C.muted)),
          Row(mainAxisAlignment: MainAxisAlignment.end, spacing: 8, children: [
            OutlinedButton(autofocus: true, onPressed: () => closeDialog(c, false), child: const Text('취소')),
            FilledButton(onPressed: () => closeDialog(c, true), child: Text(confirmLabel)),
          ]),
        ]),
      ),
    ) ??
    false;

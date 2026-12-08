import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import 'command_summary.dart';

/// 명령을 확인받을 때 함께 보여 주는 popoling.yaml 의 마지막 커밋(기획서 §8).
String configCommitNote(FileCommit c) {
  // `%cI` 처럼 시간대가 붙은 값은 DateTime.parse 가 UTC 로 바꾸므로 이 컴퓨터 시간대로 되돌린다.
  final t = c.committedAt.toLocal();
  final at = '${t.month}/${t.day} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  return 'popoling.yaml 을 마지막으로 바꾼 커밋: ${c.shortHash} · ${c.subject} · ${c.author} · $at\n커밋하지 않은 변경은 반영되지 않아요. 위 명령은 지금 폴더에 있는 내용이에요.';
}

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
          // 명령이 많으면 목록만 줄어들어 스크롤되고, 아래 버튼은 그대로 보인다(#279)
          Flexible(
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: C.headBg, border: Border.all(color: C.border), borderRadius: BorderRadius.circular(8)),
              child: SingleChildScrollView(
                child: SelectableText(summarizeCommandsDetailed(services), style: mono.copyWith(fontSize: 12.5, color: C.text, height: 1.6)),
              ),
            ),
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

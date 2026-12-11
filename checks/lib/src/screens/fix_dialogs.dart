import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:popoling_core/ui.dart';

import '../fix/fix_recipe.dart';

/// [설치하기]·[버전 바꾸기] 확인 창(#88, FR-07, 기획서 확인 창 표 "도구 설치·버전 바꾸기 확인").
/// 실행할 명령을 먼저 보여 주고, 기본(Enter)은 [취소]. [취소]하면 아무 명령도 실행하지 않는다(AT-29).
Future<bool> confirmFix(BuildContext context, RunFix fix) async {
  final label = fix.version.isEmpty ? fix.tool : '${fix.tool} ${fix.version}';
  final title = fix.install ? '$label을(를) 설치할까요?' : '${fix.tool} 버전을 ${fix.version}(으)로 바꿀까요?';
  return await showDialog<bool>(
        context: context,
        builder: (c) => Dialog(
          child: DialogBody(title, maxWidth: 520, [
            const Text('실행할 명령', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: C.text2)),
            _CommandBox([for (final cmd in fix.commands) commandLine(cmd)]),
            Text(
              [
                fix.install
                    ? '이 컴퓨터 전체에 설치돼요. 다른 프로젝트도 이 $label을(를) 쓰게 될 수 있어요.'
                    : '이 컴퓨터의 다른 프로젝트도 ${fix.tool} ${fix.version}을(를) 쓰게 돼요.',
                ?fix.adminNote,
                '끝나면 환경을 다시 점검해요.',
              ].join(' '),
              style: const TextStyle(fontSize: 14, color: C.text2, height: 1.6),
            ),
            Row(mainAxisAlignment: MainAxisAlignment.end, spacing: 8, children: [
              OutlinedButton(autofocus: true, onPressed: () => closeDialog(c, false), child: const Text('취소')),
              FilledButton(onPressed: () => closeDialog(c, true), child: Text(fix.install ? '설치하기' : '바꾸기')),
            ]),
          ]),
        ),
      ) ??
      false;
}

/// 앱이 실행하지 않는 경우의 안내 창: 설치 명령 [복사]·안내 주소. [다시 점검]을 누르면 true.
Future<bool> showFixGuide(BuildContext context, GuideFix guide) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => Dialog(
        child: DialogBody(guide.title, maxWidth: 520, [
          Text(guide.body, style: const TextStyle(fontSize: 14, color: C.text2, height: 1.6)),
          if (guide.lines.isNotEmpty) _CommandBox([for (final cmd in guide.lines) commandLine(cmd)], copy: true),
          if (guide.url case final url?)
            Row(spacing: 8, children: [
              const Text('설치 안내', style: TextStyle(fontSize: 13, color: C.text2)),
              Expanded(child: SelectableText(url, style: mono.copyWith(fontSize: 12))),
              TextButton(onPressed: () => _copy(c, url), child: const Text('주소 복사')),
            ]),
          Row(mainAxisAlignment: MainAxisAlignment.end, spacing: 8, children: [
            OutlinedButton(autofocus: true, onPressed: () => closeDialog(c, false), child: const Text('닫기')),
            FilledButton(onPressed: () => closeDialog(c, true), child: const Text('다시 점검')),
          ]),
        ]),
      ),
    ) ??
    false;

Future<void> _copy(BuildContext context, String text) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('복사했어요')));
}

/// 명령 줄 상자. [copy] 면 오른쪽에 [복사].
class _CommandBox extends StatelessWidget {
  const _CommandBox(this.lines, {this.copy = false});
  final List<String> lines;
  final bool copy;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
        decoration: BoxDecoration(color: C.surface, border: Border.all(color: C.border), borderRadius: BorderRadius.circular(8)),
        child: Row(spacing: 8, children: [
          Expanded(child: SelectableText(lines.join('\n'), style: mono.copyWith(fontSize: 13, height: 1.6))),
          if (copy) TextButton(onPressed: () => _copy(context, lines.join('\n')), child: const Text('복사')),
        ]),
      );
}

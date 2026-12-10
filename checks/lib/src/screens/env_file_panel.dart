import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/ui.dart';

import '../env/env_file.dart';

/// 환경 점검 탭 ".env 파일" 칸(FR-07, #88 일부). 값은 보여 주지 않고 있는지만 보여 준다.
/// 없고 예시 파일이 있으면 [예시 파일 복사해서 만들기]. 복사는 확인 창을 거치고, 끝나면 [onChanged] 로 다시 점검한다.
class EnvFilePanel extends StatefulWidget {
  const EnvFilePanel({super.key, required this.folder, required this.files, this.ops = const EnvFileOps(), this.onChanged});

  /// 프로젝트 폴더.
  final String folder;
  final List<EnvFileStatus> files;
  final EnvFileOps ops;
  final Future<void> Function()? onChanged;

  @override
  State<EnvFilePanel> createState() => _EnvFilePanelState();
}

class _EnvFilePanelState extends State<EnvFilePanel> {
  final _copying = <String>{};

  void _say(String message) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(message)));

  Future<void> _copy(EnvFileStatus f) async {
    final example = f.example!;
    if (!await _confirm(example, f.path)) return;
    if (!mounted) return;
    setState(() => _copying.add(f.path));
    final r = await widget.ops.copy(widget.folder, example: example, target: f.path);
    if (!mounted) return;
    setState(() => _copying.remove(f.path));
    _say(switch (r) {
      EnvCopied() => '${f.path} 를 만들었어요. 안에 있는 값을 실제 값으로 바꿔 주세요.',
      EnvAlreadyExists() => '${f.path} 가 이미 있어서 그대로 뒀어요.',
      EnvOutside() => '프로젝트 폴더 밖이라 만들지 않았어요.',
      EnvCopyFailed(:final message) => '${f.path} 를 만들지 못했어요: $message',
    });
    await widget.onChanged?.call();
  }

  Future<bool> _confirm(String example, String target) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => Dialog(
          child: DialogBody('예시 파일로 $target 를 만들까요?', [
            Text(
              '$example 를 그대로 복사해 $target 를 만들어요. 값은 채우지 않으니, 만든 뒤 파일을 열어 실제 값(비밀번호·키 등)으로 바꿔 주세요. '
              '이미 $target 가 있으면 덮어쓰지 않아요.',
              style: const TextStyle(fontSize: 14, color: C.text2, height: 1.6),
            ),
            Row(mainAxisAlignment: MainAxisAlignment.end, spacing: 8, children: [
              OutlinedButton(autofocus: true, onPressed: () => closeDialog(c, false), child: const Text('취소')),
              FilledButton(onPressed: () => closeDialog(c, true), child: const Text('복사해서 만들기')),
            ]),
          ]),
        ),
      ) ??
      false;

  @override
  Widget build(BuildContext context) {
    final missing = widget.files.where((f) => !f.exists).length;
    return Panel(
      title: '.env 파일',
      subtitle: '실행에 필요한 비밀값 파일이 있는지 봐요. 안의 값은 보여 주지 않아요',
      titleAction: missing > 0 ? StatusChip('없음 $missing', C.bad) : const StatusChip('모두 있어요', C.ok),
      child: SimpleTable(
        minWidth: 600,
        columns: const ['상태', '파일', '쓰는 항목', '동작'],
        rows: [
          for (final f in widget.files)
            [
              f.exists ? const StatusChip('있어요', C.ok) : const StatusChip('없어요', C.bad),
              Text(f.path, style: mono),
              Text(f.services.join(', ')),
              _action(f),
            ],
        ],
      ),
    );
  }

  Widget _action(EnvFileStatus f) {
    if (f.exists) return const SizedBox();
    if (f.outside) return const Text('프로젝트 폴더 밖이라 만들 수 없어요', style: TextStyle(fontSize: 12.5, color: C.muted));
    final example = f.example;
    if (example == null) {
      return Text('예시 파일도 없어요. ${f.path} 를 직접 만들어 주세요', style: const TextStyle(fontSize: 12.5, color: C.muted));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
      Btn('예시 파일 복사해서 만들기',
          key: ValueKey('copy-${f.path}'), small: true, onPressed: _copying.contains(f.path) ? null : () => _copy(f)),
      Text('$example 에서 복사', style: const TextStyle(fontSize: 12, color: C.muted)),
    ]);
  }
}

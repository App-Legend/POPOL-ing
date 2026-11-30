import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:popoling_core/models.dart';
import 'package:popoling_core/ui.dart';

import '../env/version.dart';

/// 마지막 성공 때와 달라진 것 한 줄(목업 v2 5번): 쉬운 이름, 바뀐 값, 추천 조치 [그대로 쓰기]·[되돌리기].
///
/// 둘 다 앱이 대신 실행하지 않는다. 그대로 쓰기는 아무것도 바꾸지 않고, 되돌리기는 붙여 넣을 명령만 보여 준다.
/// (도구를 앱이 바꾸는 [버전 바꾸기]는 #88 몫이다.)

/// `EnvChange.name` 을 화면 이름으로. `SystemEnvDiff` 의 이름 규칙: 도구 이름, `image:<이미지>`, `commit`.
String changeLabel(String name) {
  if (name == 'commit') return 'Git 커밋';
  if (name.startsWith('image:')) return 'Docker 이미지 ${name.substring(6)}';
  if (name == 'docker') return 'Docker 버전';
  return '$name 버전';
}

/// 되돌리는 방법: 설명 한 줄과 붙여 넣을 명령(없을 수 있다).
typedef RevertGuide = ({String text, List<String> commands});

/// [change] 를 마지막 성공 때로 되돌리는 방법. 그때 없던 것이면 null.
RevertGuide? revertGuide(EnvChange change) {
  final before = change.before;
  if (before == null) return null;
  final name = change.name;
  if (name == 'commit') {
    final after = change.after;
    return (
      text: '먼저 무엇이 바뀌었는지 보고, 되돌리려면 두 번째 줄을 붙여 넣으세요. '
          '지금 브랜치에서 잠시 빠져나가니, 돌아올 때는 git switch <브랜치 이름> 을 쓰세요. 커밋하지 않은 변경이 있으면 먼저 저장해 두세요.',
      commands: [if (after != null) 'git log --oneline $before..$after', 'git switch --detach $before'],
    );
  }
  if (name.startsWith('image:')) {
    final image = name.substring(6);
    return (
      text: 'compose 파일(docker-compose.yml)에서 $image 이미지 태그를 $before 로 바꾼 뒤 다시 실행하세요. 아래 명령은 그 이미지를 미리 받아 둬요.',
      commands: ['docker pull $image:$before'],
    );
  }
  if (name == 'node') {
    return (
      text: '터미널을 열고 아래 두 줄을 차례로 붙여 넣으세요. 버전 관리 도구(nvm, Windows 는 nvm-windows)가 있어야 해요. 이 컴퓨터의 다른 프로젝트도 이 버전을 쓰게 돼요.',
      commands: ['nvm install $before', 'nvm use $before'],
    );
  }
  return (
    text: '$name 을(를) $before 로 다시 설치해야 해요. 이 컴퓨터의 다른 프로젝트에도 영향이 가니 설치 전에 확인해 주세요.',
    commands: const [],
  );
}

/// 지금 값을 그대로 써도 되는가: 도구이고 지금 버전이 popoling.yaml 의 필요 버전에 맞을 때만 추천한다.
bool keepRecommended(EnvChange change, List<Requirement> requires) {
  final after = change.after;
  if (after == null) return false;
  for (final r in requires) {
    if (r case CliRequirement(:final cli, :final version) when cli == change.name) {
      return version == null || (versionAllows(version, after) ?? false);
    }
  }
  return false;
}

class EnvChangeTile extends StatefulWidget {
  const EnvChangeTile({super.key, required this.change, this.requires = const []});

  final EnvChange change;
  final List<Requirement> requires;

  @override
  State<EnvChangeTile> createState() => _EnvChangeTileState();
}

enum _Open { none, keep, revert }

class _EnvChangeTileState extends State<EnvChangeTile> {
  var _open = _Open.none;

  void _toggle(_Open which) => setState(() => _open = _open == which ? _Open.none : which);

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('복사했어요')));
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.change;
    final guide = revertGuide(c);
    final keep = keepRecommended(c, widget.requires);
    final now = c.after ?? '없음';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(border: Border.all(color: C.border), borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 10, runSpacing: 6, children: [
          Text(changeLabel(c.name), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          Text('${c.before ?? '없음'} → $now', style: mono.copyWith(fontSize: 13)),
          if (c.before == null) const Text('마지막 성공 때는 없었어요', style: TextStyle(fontSize: 12.5, color: C.muted)),
          if (c.after == null) const Text('지금은 없어요', style: TextStyle(fontSize: 12.5, color: C.muted)),
        ]),
        Wrap(spacing: 8, runSpacing: 6, children: [
          if (c.after != null)
            Btn(keep ? '$now 그대로 쓰기 · 추천' : '$now 그대로 쓰기',
                key: ValueKey('keep-${c.name}'), small: true, primary: keep && _open != _Open.keep, onPressed: () => _toggle(_Open.keep)),
          if (guide != null)
            Btn('${c.before}로 되돌리기', key: ValueKey('revert-${c.name}'), small: true, onPressed: () => _toggle(_Open.revert)),
        ]),
        if (_open == _Open.keep)
          Text('아무것도 바꾸지 않아요. 다음에 실행이 성공하면 $now 이(가) 새 기준이 돼요.',
              style: const TextStyle(fontSize: 13, color: C.text2, height: 1.5)),
        if (_open == _Open.revert && guide != null) ...[
          Text(guide.text, style: const TextStyle(fontSize: 13, color: C.text2, height: 1.5)),
          for (final cmd in guide.commands)
            Container(
              padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
              decoration: BoxDecoration(color: C.bg, borderRadius: BorderRadius.circular(6), border: Border.all(color: C.border)),
              child: Row(children: [
                Expanded(child: SelectableText(cmd, style: mono.copyWith(fontSize: 13))),
                Btn('복사', small: true, ghost: true, onPressed: () => _copy(cmd)),
              ]),
            ),
        ],
      ]),
    );
  }
}

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:popoling_core/models.dart';
import 'package:popoling_core/ui.dart';

import '../env/version.dart';

/// 마지막 성공 때와 달라진 것(목업 v2 5번): 쉬운 이름, 바뀐 값, 추천 조치 [그대로 쓰기]·[되돌리고 싶다면].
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

/// 맨 위 알림에 늘어놓는 짧은 이름(목업 v2: "node · db 이미지 · Git 커밋").
String changeShortLabel(String name) {
  if (name == 'commit') return 'Git 커밋';
  if (name.startsWith('image:')) return '${name.substring(6)} 이미지';
  if (name == 'docker') return 'Docker';
  return name;
}

/// popoling.yaml 의 버전 조건을 읽기 쉬운 말로: `>=20` → `20 이상`. 모르는 모양은 그대로 둔다.
String versionLabel(String spec) => spec.trim().split(RegExp(r'\s+')).map((t) {
      for (final (op, word) in const [('>=', '이상'), ('<=', '이하'), ('>', '초과'), ('<', '미만')]) {
        if (t.startsWith(op) && t.length > op.length) return '${t.substring(op.length)} $word';
      }
      return t;
    }).join(' ');

/// popoling.yaml 에 적힌 [name] 도구의 필요 버전. 없으면 null.
String? requiredVersion(String name, List<Requirement> requires) {
  for (final r in requires) {
    if (r case CliRequirement(:final cli, :final version) when cli == name) return version;
  }
  return null;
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

/// 표의 메모 칸 한 줄.
String changeMemo(EnvChange c, List<Requirement> requires) {
  final before = c.before;
  if (before == null) return '마지막 성공 때는 없었어요.';
  if (c.after == null) return '지금은 없어요.';
  if (c.name == 'commit') return '마지막 성공 뒤로 코드가 바뀌었어요.';
  if (c.name.startsWith('image:')) return 'docker-compose.yml 에서 image: ${c.name.substring(6)}:$before 로 되돌릴 수 있어요.';
  final need = requiredVersion(c.name, requires);
  if (keepRecommended(c, requires)) {
    return need == null ? '필요한 버전이 적혀 있지 않아요. 그대로 써도 돼요.' : '필요한 버전(${versionLabel(need)})은 맞아요. 그대로 써도 돼요.';
  }
  if (need != null) return '필요한 버전(${versionLabel(need)})과 맞지 않아요. 되돌려 보세요.';
  return '실행이 실패하면 되돌려 보세요.';
}

/// 마지막 성공 때와 달라진 것 표(목업 v2 5번): 항목·지금·마지막 성공 때·메모·바꾸는 방법.
/// 줄마다 [자세히]를 누르면 표 아래로 '그대로 쓰기'와 '되돌리고 싶다면'을 펼친다.
/// 펼친 줄이 표 폭 전체를 써야 해서 공용 SimpleTable 대신 같은 모양으로 그린다.
class EnvChangeTable extends StatefulWidget {
  const EnvChangeTable({super.key, required this.changes, this.requires = const []});

  final List<EnvChange> changes;
  final List<Requirement> requires;

  @override
  State<EnvChangeTable> createState() => _EnvChangeTableState();
}

class _EnvChangeTableState extends State<EnvChangeTable> {
  final _open = <String>{};

  static const _flex = [3, 3, 3, 6, 3];

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('복사했어요')));
  }

  Widget _row(List<Widget> cells, {double v = 14}) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (var i = 0; i < cells.length; i++)
          Expanded(
            flex: _flex[i],
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: v),
              child: i == cells.length - 1 ? Align(alignment: Alignment.centerRight, child: cells[i]) : cells[i],
            ),
          ),
      ]);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: box.maxWidth < 760 ? 760 : box.maxWidth,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Container(
                decoration: const BoxDecoration(color: C.headBg, border: Border(bottom: BorderSide(color: C.border))),
                child: DefaultTextStyle.merge(
                  style: const TextStyle(fontSize: 13, color: C.muted, fontWeight: FontWeight.w500),
                  child: _row(const [Text('항목'), Text('지금'), Text('마지막 성공 때'), Text('메모'), Text('바꾸는 방법')], v: 12),
                ),
              ),
              for (final c in widget.changes) _changeRow(c),
            ]),
          ),
        ),
      );

  Widget _changeRow(EnvChange c) {
    final open = _open.contains(c.name);
    return Container(
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.divider))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        DefaultTextStyle.merge(
          style: const TextStyle(fontSize: 14),
          child: _row([
            Text(changeLabel(c.name), style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(c.after ?? '없음', style: mono.copyWith(fontSize: 13, fontWeight: FontWeight.w600)),
            Text(c.before ?? '없음', style: mono.copyWith(fontSize: 13, color: C.muted)),
            Text(changeMemo(c, widget.requires), style: const TextStyle(fontSize: 13, color: C.text2)),
            TextButton(
              key: ValueKey('detail-${c.name}'),
              onPressed: () => setState(() => open ? _open.remove(c.name) : _open.add(c.name)),
              style: TextButton.styleFrom(foregroundColor: C.primary, padding: const EdgeInsets.symmetric(horizontal: 4), minimumSize: const Size(0, 28)),
              child: Row(mainAxisSize: MainAxisSize.min, spacing: 2, children: [
                Text(open ? '안내 접기' : '자세히', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                Icon(open ? Icons.expand_less : Icons.expand_more, size: 18),
              ]),
            ),
          ]),
        ),
        if (open) Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 18), child: _detail(c)),
      ]),
    );
  }

  /// 펼친 안내: ✓ 그대로 쓰기(추천이면 칩) → ↩ 되돌리고 싶다면(붙여 넣을 명령).
  Widget _detail(EnvChange c) {
    final now = c.after;
    final guide = revertGuide(c);
    final keep = keepRecommended(c, widget.requires);
    final need = requiredVersion(c.name, widget.requires);
    const body = TextStyle(fontSize: 13, color: C.text2, height: 1.5);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [
      if (now != null)
        Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(color: C.bg, borderRadius: BorderRadius.circular(10)),
            child: const Icon(Icons.check, size: 18, color: C.text),
          ),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 6, children: [
              Row(spacing: 8, children: [
                Text('$now 그대로 쓰기', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                if (keep) const StatusChip('추천', C.idle, dot: false),
              ]),
              Text(
                keep && need != null
                    ? '필요한 버전(${versionLabel(need)})에 맞아서 아무것도 바꾸지 않아도 돼요. 다음에 실행이 성공하면 $now 이(가) 새 기준이 돼요.'
                    : '아무것도 바꾸지 않아요. 다음에 실행이 성공하면 $now 이(가) 새 기준이 돼요.',
                style: body,
              ),
            ]),
          ),
        ]),
      if (guide != null)
        Container(
          padding: EdgeInsets.only(top: now != null ? 12 : 0),
          decoration: now != null ? const BoxDecoration(border: Border(top: BorderSide(color: C.divider))) : null,
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: [
            const SizedBox(width: 36, child: Icon(Icons.undo, size: 18, color: C.text2)),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [
                Text.rich(TextSpan(children: [
                  TextSpan(text: '${c.before}로 되돌리고 싶다면', style: const TextStyle(fontWeight: FontWeight.w700, color: C.text)),
                  TextSpan(text: ' · ${guide.text}'),
                ]), style: body),
                for (final cmd in guide.commands)
                  Container(
                    padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
                    decoration: BoxDecoration(color: C.bg, borderRadius: BorderRadius.circular(6), border: Border.all(color: C.border)),
                    child: Row(children: [
                      Expanded(child: SelectableText(cmd, style: mono.copyWith(fontSize: 13))),
                      Btn('복사', small: true, ghost: true, onPressed: () => _copy(cmd)),
                    ]),
                  ),
              ]),
            ),
          ]),
        ),
    ]);
  }
}

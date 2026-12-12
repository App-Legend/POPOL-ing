import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import '../code_project.dart';

/// 프로젝트 추가 화면의 "이 PC에서 프로젝트로 보이는 폴더 N건" 목록(FR-22).
class CandidateList extends StatefulWidget {
  const CandidateList({super.key, required this.found, this.home, required this.onRegister, this.busy = false});

  /// 찾는 대로 오는 후보. 화면을 닫거나 [멈추기] 를 누르면 구독을 끊는다.
  final Stream<DiscoveredProject> found;

  /// 경로를 `~` 로 줄여 보일 홈 폴더.
  final String? home;
  final void Function(List<DiscoveredProject> selected) onRegister;

  /// 등록하는 동안 버튼을 막는다.
  final bool busy;

  @override
  State<CandidateList> createState() => _CandidateListState();
}

class _CandidateListState extends State<CandidateList> {
  final _items = <DiscoveredProject>[];
  final _selected = <String>{};
  late final StreamSubscription<DiscoveredProject> _sub;
  var _searching = true;

  /// Git 기록만 있고 코드가 없는 후보. 폴더를 읽으므로 받을 때 한 번만 본다(build 마다 읽으면 체크박스를 누를 때마다 멈칫한다).
  final _gitOnly = <String>{};

  @override
  void initState() {
    super.initState();
    _sub = widget.found.listen(
      (d) {
        final gitOnly = d.markers.length == 1 && d.markers.single == '.git' && codeFolderKind(d.folderPath) == CodeFolder.gitOnly;
        setState(() {
          _items.add(d);
          if (gitOnly) _gitOnly.add(d.folderPath);
        });
      },
      onError: (Object _) {}, // 못 읽는 폴더는 찾기가 건너뛴다. 여기까지 오면 무시하고 계속
      onDone: () => setState(() => _searching = false),
    );
  }

  void _stop() {
    _sub.cancel();
    setState(() => _searching = false);
  }

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }

  String _short(String path) {
    final home = widget.home;
    return home != null && path.startsWith(home) ? '~${path.substring(home.length)}' : path;
  }

  @override
  Widget build(BuildContext context) {
    final picked = [for (final d in _items) if (_selected.contains(d.folderPath)) d];
    return Panel(
      title: '이 PC에서 프로젝트로 보이는 폴더 ${_items.length}건',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
        const Text('바탕화면·문서 폴더를 살펴봐요 (macOS가 권한을 물을 수 있어요)', style: TextStyle(fontSize: 13, color: C.muted)),
        if (_searching)
          Row(spacing: 12, children: [
            Text('찾는 중… ${_items.length}건', style: const TextStyle(fontSize: 13.5, color: C.text2)),
            Btn('멈추기', small: true, onPressed: _stop),
          ]),
        for (final d in _items)
          Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Checkbox(
              value: d.registeredId != null || _selected.contains(d.folderPath),
              onChanged: d.registeredId != null || widget.busy
                  ? null
                  : (v) => setState(() => v == true ? _selected.add(d.folderPath) : _selected.remove(d.folderPath)),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 100, maxWidth: 180),
              child: Text(d.name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 160),
              child: Text(_short(d.folderPath), overflow: TextOverflow.ellipsis, style: mono.copyWith(fontSize: 13, color: C.text2)),
            ),
            if (d.registeredId != null) const StatusChip('이미 등록됨', C.idle, dot: false),
            // 표시 파일이 .git 하나뿐이면 코드가 있는지 한 번 더 본다(코드 파일만 있는 폴더도 .git 하나로 잡힌다)
            if (_gitOnly.contains(d.folderPath)) const StatusChip('실행 파일 없음', C.warn, dot: false),
          ]),
        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          Btn('선택한 ${picked.length}개 등록', primary: true, onPressed: picked.isEmpty || widget.busy ? null : () => widget.onRegister(picked)),
        ]),
      ]),
    );
  }
}

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/ui.dart';

/// 프로젝트 폴더의 폴더·파일을 접고 펴는 트리로 보여 준다(보기만). 운동장과 같은 어두운 띠다. 파일 내용은 읽지 않는다(`.env` 도 이름만 보인다).
///
/// 폴더는 펼칠 때 그 한 단계만 읽고, 바로 링크는 따라가지 않는다(프로젝트 폴더 밖을 읽지 않으려고).
class FileTreePanel extends StatelessWidget {
  const FileTreePanel({super.key, required this.root, required this.onCollapse, required this.onShowField, this.width = 300});

  /// 프로젝트 폴더.
  final String root;
  /// 띠를 접는다(운동장과 같은 [>] 버튼).
  final VoidCallback onCollapse;

  /// 운동장으로 바꾼다.
  final VoidCallback onShowField;
  final double width;

  @override
  Widget build(BuildContext context) => Container(
        key: const ValueKey('file-tree'),
        width: width,
        color: _bg,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            height: 44,
            padding: const EdgeInsets.only(left: 16, right: 6),
            decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: _line))),
            child: Row(children: [
              const Expanded(
                child: Text.rich(TextSpan(children: [
                  TextSpan(text: '파일 ', style: TextStyle(fontWeight: FontWeight.w600)),
                  TextSpan(text: '· 보기만', style: TextStyle(color: C.navMuted)),
                ]), style: TextStyle(fontSize: 13, color: _text)),
              ),
              IconButton(key: const ValueKey('show-field'), tooltip: '운동장 보기', onPressed: onShowField, icon: const Icon(Icons.stadium_outlined, size: 20, color: C.navMuted)),
              IconButton(key: const ValueKey('file-tree-collapse'), tooltip: '파일 접기', onPressed: onCollapse, icon: const Icon(Icons.chevron_right, size: 18, color: C.navMuted)),
            ]),
          ),
          Expanded(child: SingleChildScrollView(padding: const EdgeInsets.symmetric(vertical: 8), child: _Dir(path: root, depth: 0, initiallyOpen: true))),
        ]),
      );
}

const _bg = Color(0xFF1C1E24); // 운동장 패널과 같은 색
const _line = Color(0xFF2E323C);
const _text = Color(0xFFE6E8EC);

/// 한 폴더의 안쪽 목록(이름순, 폴더가 먼저). 너무 많으면 앞의 [_maxEntries]개만 보인다.
const _maxEntries = 300;

class _Entry {
  const _Entry(this.name, this.path, {required this.isDir, required this.isLink});
  final String name;
  final String path;
  final bool isDir;
  final bool isLink;
}

Future<(List<_Entry>, int)> _list(String path) async {
  final all = <_Entry>[];
  await for (final e in Directory(path).list(followLinks: false)) {
    final name = e.uri.pathSegments.lastWhere((s) => s.isNotEmpty, orElse: () => e.path);
    all.add(_Entry(name, e.path, isDir: e is Directory, isLink: e is Link));
  }
  all.sort((a, b) => a.isDir != b.isDir ? (a.isDir ? -1 : 1) : a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return (all.take(_maxEntries).toList(), all.length > _maxEntries ? all.length - _maxEntries : 0);
}

class _Dir extends StatefulWidget {
  const _Dir({super.key, required this.path, required this.depth, this.name, this.initiallyOpen = false});
  final String path;
  final int depth;
  final String? name; // null 이면 맨 위(제목 줄 없이 안쪽만)
  final bool initiallyOpen;

  @override
  State<_Dir> createState() => _DirState();
}

class _DirState extends State<_Dir> {
  late bool _open = widget.initiallyOpen;
  Future<(List<_Entry>, int)>? _items;

  @override
  void initState() {
    super.initState();
    if (_open) _items = _list(widget.path);
  }

  @override
  Widget build(BuildContext context) {
    final pad = 12.0 + widget.depth * 16;
    final body = _open
        ? FutureBuilder<(List<_Entry>, int)>(
            future: _items,
            builder: (context, snap) {
              if (snap.hasError) return _line(pad + 16, Icons.error_outline, '읽지 못함', color: const Color(0xFFFF8A80));
              final data = snap.data;
              if (data == null) return _line(pad + 16, Icons.hourglass_empty, '읽는 중…', color: C.navMuted);
              final (items, more) = data;
              if (items.isEmpty) return _line(pad + 16, Icons.remove, '비어 있음', color: C.navMuted);
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final e in items)
                  if (e.isDir && !e.isLink) _Dir(key: ValueKey(e.path), path: e.path, depth: widget.depth + 1, name: e.name) else _line(pad + 16 + 4, e.isLink ? Icons.link : Icons.insert_drive_file_outlined, e.name),
                if (more > 0) _line(pad + 16, Icons.more_horiz, '외 $more개', color: C.navMuted),
              ]);
            },
          )
        : const SizedBox.shrink();
    if (widget.name == null) return body;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      InkWell(
        onTap: () => setState(() {
          _open = !_open;
          if (_open) _items ??= _list(widget.path);
        }),
        child: Padding(
          padding: EdgeInsets.fromLTRB(pad - 4, 4, 8, 4),
          child: Row(children: [
            Icon(_open ? Icons.expand_more : Icons.chevron_right, size: 16, color: C.navMuted),
            const SizedBox(width: 2),
            Icon(_open ? Icons.folder_open_outlined : Icons.folder_outlined, size: 16, color: C.navMuted),
            const SizedBox(width: 6),
            Expanded(child: Text(widget.name!, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _text))),
          ]),
        ),
      ),
      body,
    ]);
  }

  Widget _line(double left, IconData icon, String text, {Color? color}) => Padding(
        padding: EdgeInsets.fromLTRB(left, 4, 8, 4),
        child: Row(children: [
          Icon(icon, size: 15, color: color ?? C.navMuted),
          const SizedBox(width: 6),
          Expanded(child: Text(text, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: color ?? _text))),
        ]),
      );
}

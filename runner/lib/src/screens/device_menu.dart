import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/ui.dart';

import '../process/flutter_devices.dart';

/// 프로젝트의 모바일 앱이 띄울 수 있는 곳과 지금 고른 것. 모바일 앱이 없으면 null.
typedef DeviceList = ({List<MobileTarget> targets, MobileTarget? selected});

/// 실행 버튼 옆의 기기 드롭다운. 모바일 앱이 없는 프로젝트에서는 아무것도 그리지 않는다.
class DeviceMenu extends StatefulWidget {
  const DeviceMenu({super.key, required this.applies, required this.load, required this.onSelect, this.compact = false});

  /// 좁은 머리에서는 옆 버튼과 같은 높이로 줄인다.
  final bool compact;

  /// 모바일 앱이 있는가. 목록을 읽는 동안에도 칸을 보여 주려고 먼저 묻는다.
  final Future<bool> Function() applies;
  final Future<DeviceList?> Function() load;
  final void Function(MobileTarget target) onSelect;

  @override
  State<DeviceMenu> createState() => _DeviceMenuState();
}

class _DeviceMenuState extends State<DeviceMenu> {
  DeviceList? _list;
  var _loading = false;
  var _mobile = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() => _loading = true);
    DeviceList? list;
    try {
      final mobile = await widget.applies();
      if (!mounted) return;
      setState(() => _mobile = mobile);
      list = await widget.load();
    } on Exception {
      list = null;
    }
    if (mounted) {
      setState(() {
        _list = list;
        _loading = false;
      });
    }
  }

  static String _kind(MobileTarget t) => t.off ? '꺼진 에뮬레이터' : t.emulator ? '켜진 에뮬레이터' : '연결된 휴대폰';

  @override
  Widget build(BuildContext context) {
    if (!_mobile) return const SizedBox.shrink();
    final list = _list ?? (targets: const <MobileTarget>[], selected: null);
    return PopupMenuButton<MobileTarget?>(
      tooltip: '실행할 기기',
      onSelected: (t) {
        if (t == null) return;
        widget.onSelect(t);
        setState(() => _list = (targets: list.targets, selected: t));
      },
      itemBuilder: (_) => [
        for (final t in list.targets) PopupMenuItem(value: t, child: Text('${t.name} · ${_kind(t)}')),
        // 목록은 열 때의 것이다. 휴대폰을 새로 꽂았으면 다시 읽는다
        PopupMenuItem(onTap: _load, child: const Text('목록 새로고침')),
      ],
      child: Container(
        height: widget.compact ? 36 : 46,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(border: Border.all(color: C.border), borderRadius: BorderRadius.circular(8)),
        child: Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
          const Icon(Icons.smartphone, size: 18),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: widget.compact ? 100 : 160),
            child: Text(_loading ? '기기 확인 중' : list.selected?.name ?? '기기 없음', overflow: TextOverflow.ellipsis),
          ),
          const Icon(Icons.arrow_drop_down, size: 20),
        ]),
      ),
    );
  }
}

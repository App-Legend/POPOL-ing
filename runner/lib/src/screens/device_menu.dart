import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/ui.dart';

import '../process/flutter_devices.dart';

/// 프로젝트의 모바일 앱이 띄울 수 있는 곳과 지금 고른 것. 모바일 앱이 없으면 null.
typedef DeviceList = ({List<MobileTarget> targets, MobileTarget? selected});

/// 기기 목록 상태. 접은 머리와 펼친 머리에 드롭다운이 따로 그려져서, 화면이 하나만 들고 있어야
/// 접고 펼 때마다 `flutter devices` 를 다시 부르지 않는다.
class DeviceMenuModel extends ChangeNotifier {
  DeviceMenuModel({required this.applies, required this.fetch, required this.onSelect});

  /// 모바일 앱이 있는가. 목록을 읽는 동안에도 칸을 보여 주려고 먼저 묻는다.
  final Future<bool> Function() applies;
  final Future<DeviceList?> Function() fetch;
  final void Function(MobileTarget target) onSelect;

  DeviceList? list;
  var loading = false;
  var mobile = false;
  var _disposed = false;
  var _again = false;

  /// 읽는 중에 다시 부르면 끝난 뒤 한 번 더 읽는다. 등록 직후처럼 설정이 늦게 생겨도 놓치지 않으려고.
  Future<void> load() async {
    if (loading) {
      _again = true;
      return;
    }
    loading = true;
    _changed();
    try {
      mobile = await applies();
      _changed();
      list = mobile ? await fetch() : null;
    } on Exception {
      list = null;
    }
    loading = false;
    _changed();
    if (_again && !_disposed) {
      _again = false;
      await load();
    }
  }

  void select(MobileTarget target) {
    onSelect(target);
    list = (targets: list?.targets ?? [target], selected: target);
    _changed();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// 실행 버튼 옆의 기기 드롭다운. 모바일 앱이 없는 프로젝트에서는 아무것도 그리지 않는다.
class DeviceMenu extends StatelessWidget {
  const DeviceMenu({super.key, required this.model, this.compact = false, this.iconOnly = false});

  final DeviceMenuModel model;

  /// 접은 머리의 작은 버튼 줄이면 true.
  final bool compact;

  /// 좁은 머리에서는 이름 없이 아이콘만 둔다(이름은 툴팁).
  final bool iconOnly;

  static String _kind(MobileTarget t) => t.platform == 'desktop' ? '이 컴퓨터' : t.platform == 'web' ? '브라우저' : t.off ? '꺼진 에뮬레이터' : t.emulator ? '켜진 에뮬레이터' : '연결된 휴대폰';

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: model, builder: (context, _) => _menu(context));

  Widget _menu(BuildContext context) {
    if (!model.mobile) return const SizedBox.shrink();
    final targets = model.list?.targets ?? const <MobileTarget>[];
    final selected = model.list?.selected;
    final label = model.loading ? '기기 확인 중' : selected?.name ?? '기기 없음';
    final height = compact ? 36.0 : 40.0; // 옆 실행 버튼과 같은 높이
    return MenuAnchor(
      alignmentOffset: const Offset(0, 4),
      style: MenuStyle(
        backgroundColor: const WidgetStatePropertyAll(C.surface),
        side: const WidgetStatePropertyAll(BorderSide(color: C.border)),
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 6)),
      ),
      menuChildren: [
        for (final t in targets)
          MenuItemButton(
            onPressed: () => model.select(t),
            leadingIcon: Icon(Icons.check, size: 16, color: t == selected ? C.primary : Colors.transparent),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(t.name, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: C.text)),
              Text(_kind(t), style: const TextStyle(fontSize: 12, color: C.muted)),
            ]),
          ),
        // 목록은 화면을 열 때의 것이다. 휴대폰을 새로 꽂았으면 다시 읽는다
        MenuItemButton(
          onPressed: model.load,
          leadingIcon: const Icon(Icons.refresh, size: 16, color: C.muted),
          child: const Text('목록 새로고침', style: TextStyle(fontSize: 13, color: C.text2)),
        ),
      ],
      builder: (context, menu, _) => Tooltip(
        message: '실행할 기기: $label',
        child: OutlinedButton(
          onPressed: () => menu.isOpen ? menu.close() : menu.open(),
          style: OutlinedButton.styleFrom(
            minimumSize: Size(0, height),
            maximumSize: Size(double.infinity, height),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            backgroundColor: C.surface,
            foregroundColor: C.text,
            side: const BorderSide(color: C.borderStrong),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            textStyle: const TextStyle(fontFamily: bodyFont, fontSize: 14, fontWeight: FontWeight.w600),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
            const Icon(Icons.smartphone, size: 18),
            if (!iconOnly)
              ConstrainedBox(constraints: const BoxConstraints(maxWidth: 150), child: Text(label, overflow: TextOverflow.ellipsis)),
            const Icon(Icons.expand_more, size: 18, color: C.muted),
          ]),
        ),
      ),
    );
  }
}

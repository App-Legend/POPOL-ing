import 'package:material_ui/material_ui.dart';

import '../process/flutter_devices.dart';

/// 모바일 앱을 어디에 띄울지 고른다. [취소]면 null.
Future<MobileTarget?> pickDevice(BuildContext context, List<MobileTarget> targets) => showDialog<MobileTarget>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('실행할 기기'),
        children: [
          for (final t in targets)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, t),
              child: Text('${t.name} · ${t.off ? '꺼진 에뮬레이터' : t.emulator ? '켜진 에뮬레이터' : '연결된 휴대폰'}'),
            ),
          SimpleDialogOption(onPressed: () => Navigator.pop(context), child: const Text('취소')),
        ],
      ),
    );

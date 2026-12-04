import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/models.dart';
import 'package:popoling_core/ui.dart';

import '../port_owner/port_owner_lookup.dart';

/// 포트 표 한 줄의 동작(FR-06·AT-03·AT-17). 내 항목은 [중지]/[시작], 외부 프로그램은 PID 를 알 때만 확인 후 [종료하고 시작].
/// 밖에서 켠 Docker 는 버튼 없이 직접 끄라고 안내한다.
sealed class PortAction {
  const PortAction();
}

/// 이 프로젝트 항목이 쓰고 있거나 켜져 있다: [중지]
final class StopMine extends PortAction {
  const StopMine(this.item);
  final ItemRef item;
}

/// 비어 있고 이 프로젝트 항목이 꺼져 있다: [시작]
final class StartMine extends PortAction {
  const StartMine(this.item);
  final ItemRef item;
}

/// 내 다른 프로젝트 항목이 쓰고 있다: [그 프로젝트로 이동]·[그 항목 중지하고 이 항목 시작]
final class OtherProject extends PortAction {
  const OtherProject({required this.owner, required this.mine});
  final ItemRef owner;
  final ItemRef mine;
}

/// 포폴링이 띄우지 않은 외부 프로그램이 쓰고 있고 PID 를 안다: [종료하고 시작](FR-06 v1.6)
final class EndExternal extends PortAction {
  const EndExternal({required this.usage, required this.mine});
  final PortInUse usage;
  final ItemRef mine;
}

/// 밖에서 켠 Docker 가 쓰고 있다. 포폴링이 끄지 않으니 "직접 꺼 주세요"
final class EndYourself extends PortAction {
  const EndYourself(this.mine);
  final ItemRef mine;
}

/// 포폴링이 띄우지 않은 Docker 가 듣는 포트인가. [compose] 는 이 줄이 Docker 항목인지.
///
/// Docker 항목의 컨테이너가 포트를 열었으면 [owner] 로 알아보므로, 주인이 없으면 켜져 있어 보여도([mineUp]) 밖의 것이다.
/// 프로세스 항목이 켜져 있으면 그 명령이 Docker 로 연 것일 수 있어 밖의 것으로 보지 않는다.
bool isOutsideDocker({required PortUsage? usage, required ItemRef? owner, required bool compose, required bool mineUp}) =>
    usage is PortInUse && owner == null && isDockerProxy(usage.processName) && (compose || !mineUp);

/// 포트 한 줄의 동작. 버튼이 없으면 null(PID 를 모르는 외부 프로그램, 확인하지 못함 등).
///
/// [usage] 가 null 이면 확인하지 못한 것이다. [owner] 는 포폴링이 띄운 항목이면 그 항목.
/// [mineUp] 은 이 줄의 이 프로젝트 항목이 켜져 있는가.
PortAction? portActionFor({
  required String projectId,
  required String service,
  required PortUsage? usage,
  required ItemRef? owner,
  required bool mineUp,
  bool compose = false,
}) {
  final mine = ItemRef(projectId: projectId, serviceId: service);
  return switch (usage) {
    PortInUse() when owner != null && owner.projectId == projectId => StopMine(owner),
    PortInUse() when owner != null => OtherProject(owner: owner, mine: mine),
    PortInUse() when isOutsideDocker(usage: usage, owner: owner, compose: compose, mineUp: mineUp) => EndYourself(mine),
    // 이 항목이 켜져 있는데 주인을 모르면, 방금 띄운 내 프로그램을 아직 내 것으로 못 본 것일 수 있다
    // (시작 직후, 앱을 다시 켜고 실행 기록을 되찾기 전). 남의 것으로 알고 끄지 않게 [중지]만 준다.
    PortInUse() when mineUp => StopMine(mine),
    // PID 를 모르면 끄는 버튼을 두지 않는다(이름만 보여 준다).
    final PortInUse u when u.pid != null => EndExternal(usage: u, mine: mine),
    PortFree() when !mineUp => StartMine(mine),
    // 켜져 있지만 아직 포트를 잡기 전(시작 직후 등): 버튼이 사라지지 않게 [중지]를 그대로 준다.
    PortFree() => StopMine(mine),
    _ => null,
  };
}

/// [other] 를 멈추고 [mine] 을 시작할지 묻는다. 기본(Enter)은 [취소].
Future<bool> confirmStopAndStart(BuildContext context, {required ItemRef other, required ItemRef mine}) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => Dialog(
        child: DialogBody('$other 을(를) 중지하고 ${mine.serviceId} 을(를) 시작할까요?', [
          Text(
            '지금 보고 있는 프로젝트가 아니라 ${other.projectId} 의 ${other.serviceId} 항목이 포트를 쓰고 있어요. '
            '포폴링이 시작한 항목이라 중지할 수 있어요. ${other.projectId} 의 다른 항목은 그대로 둬요. '
            '중지한 뒤 이 프로젝트의 ${mine.serviceId} 을(를) 시작해요.',
            style: const TextStyle(fontSize: 14, color: C.text2, height: 1.6),
          ),
          Row(mainAxisAlignment: MainAxisAlignment.end, spacing: 8, children: [
            OutlinedButton(autofocus: true, onPressed: () => closeDialog(c, false), child: const Text('취소')),
            FilledButton(onPressed: () => closeDialog(c, true), child: Text('중지하고 ${mine.serviceId} 시작')),
          ]),
        ]),
      ),
    ) ??
    false;

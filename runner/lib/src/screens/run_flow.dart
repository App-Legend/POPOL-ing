import 'package:flutter/widgets.dart';
import 'package:popoling_core/contracts.dart';

import 'command_change_dialog.dart';

/// 프로젝트 화면과 개발 홈 카드의 [전체 실행]이 같이 쓰는 앞단: 바뀐 명령 확인 → 실행 → 확인 뒤 다시 실행.
/// 화면마다 따로 두면 한쪽만 확인 창을 건너뛰어 같은 버튼이 다르게 동작한다.
class RunnerRunFlow implements RunFlow {
  /// 데모 모드처럼 등록이 나중에 바뀔 수 있어 매번 읽는다.
  RunnerRunFlow({required this.runner, required this.projects, this.fileHistory});

  final Orchestrator Function() runner;
  final ProjectRepository Function() projects;
  final FileHistory? Function()? fileHistory;

  /// 프로젝트마다 마지막으로 명령을 확인받은 상태의 설정. 최신 코드를 받아 명령이 바뀌면 바뀐 줄을 보여 주는 데 쓴다(#103).
  final _confirmed = <String, ProjectConfig?>{};

  /// 명령이 확인된 상태의 프로젝트를 기억한다. 확인이 필요한 상태(바뀐 뒤)는 기억하지 않는다.
  void remember(Project p) {
    if (!p.configIssues.any((i) => i.isUnconfirmedCommands)) _confirmed[p.id] = p.config;
  }

  /// 같은 프로젝트를 잊는다(목록에서 뺄 때). 다시 등록하면 처음부터 확인받는다.
  void forget(String projectId) => _confirmed.remove(projectId);

  /// [onStart]: [취소]하지 않아 실행을 시작할 때 부른다(실행은 모든 항목 결과가 정해져야 끝난다, #289).
  @override
  Future<RunSummary?> runAll(BuildContext context, String projectId, {VoidCallback? onStart}) async {
    if (await _askCommands(context, projectId) == false) return null;
    onStart?.call();
    var s = await runner().runAll(projectId);
    // 실행 전에 받은 코드에서 명령이 바뀌어 아무것도 띄우지 않았으면, 묻고 확인하면 다시 실행한다(#103)
    if (s.items.every((r) => r.outcome == ItemOutcome.skipped) && context.mounted && await _askCommands(context, projectId) == true) {
      s = await runner().runAll(projectId);
    }
    return s;
  }

  /// 실행할 명령을 아직 확인받지 않았으면 확인 창으로 묻고, 확인하면 기록한다.
  /// 확인하면 true, [취소]면 false, 물을 것이 없으면 null.
  /// 명령 확인을 기록할 수 없는 저장소(데모 모드의 가짜)면 묻지 않는다(실행기가 설정 문제로 알린다).
  Future<bool?> _askCommands(BuildContext context, String projectId) async {
    final repo = projects();
    final sync = switch (repo) {
      final ConfigFileSync s => s,
      _ => null,
    };
    if (sync == null) return null;
    final now = await repo.getProject(projectId);
    remember(now);
    if (!now.configIssues.any((i) => i.isUnconfirmedCommands)) return null;
    if (now.configIssues.any((i) => !i.isUnconfirmedCommands)) return null; // 진짜 설정 오류는 실행기가 알린다
    final commit = await fileHistory?.call()?.lastCommit(projectId, 'popoling.yaml').catchError((Object _) => null);
    if (!context.mounted || !await confirmChangedCommands(context, before: _confirmed[projectId], now: now, commit: commit)) return false;
    await sync.confirmCommands(now); // 그사이 명령이 또 바뀌었으면 예외가 나고 부른 쪽이 알린다
    _confirmed[projectId] = now.config;
    return true;
  }
}

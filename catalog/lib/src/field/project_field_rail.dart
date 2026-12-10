import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/contracts.dart';

import '../catalog_view.dart';
import '../home_layout.dart';
import '../run_info.dart';
import 'field_lineup.dart';
import 'field_panel.dart';

/// 프로젝트 화면 오른쪽 띠의 운동장. 홈과 같은 그림이고, 처음엔 접혀 있다.
class ProjectFieldRail extends StatefulWidget {
  const ProjectFieldRail({super.key, required this.projects, required this.runs, this.layout, this.extraActions = const [], this.open = false});

  final ProjectRepository projects;
  final RunInfoSource runs;
  final HomeLayoutStore? layout;
  final List<Widget> extraActions;

  /// 펼친 채 보일지. 아니면 접힌 채 시작한다.
  final bool open;

  @override
  State<ProjectFieldRail> createState() => _ProjectFieldRailState();
}

class _ProjectFieldRailState extends State<ProjectFieldRail> {
  List<Project> _projects = const [];
  Map<String, RunInfo> _runs = const {};
  double? _width;
  late final StreamSubscription<List<Project>> _projectSub;
  late final StreamSubscription<Map<String, RunInfo>> _runSub;

  @override
  void initState() {
    super.initState();
    widget.layout?.fieldWidth().then((w) {
      if (mounted && w != null) setState(() => _width = w);
    });
    // 못 받으면 빈 운동장 그대로 둔다(프로젝트 화면 자체는 막지 않는다)
    _projectSub = widget.projects.watchProjects().listen((p) => setState(() => _projects = p), onError: (Object _) {});
    _runSub = widget.runs.watchRunInfo().listen((r) => setState(() => _runs = r), onError: (Object _) {});
  }

  @override
  void dispose() {
    _projectSub.cancel();
    _runSub.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FieldPanel(
        lineup: fieldLineup([for (final p in _projects) CatalogEntry(p, _runs[p.id] ?? RunInfo.none)], DateTime.now()),
        narrow: !widget.open,
        extraActions: widget.extraActions,
        onOpen: (id) {
          // 지금 보는 프로젝트면 쌓지 않고 새로 연다. 그러면 실패한 항목의 로그·원인이 먼저 보인다(`실패 · 원인 보기`)
          if (ModalRoute.of(context)?.settings.arguments == id) {
            Navigator.pushReplacementNamed(context, '/dashboard', arguments: id);
          } else {
            Navigator.pushNamed(context, '/dashboard', arguments: id);
          }
        },
        width: _width ?? FieldPanel.defaultWidth,
        onWidthChanged: (w) {
          _width = w;
          widget.layout?.setFieldWidth(w);
        },
      );
}

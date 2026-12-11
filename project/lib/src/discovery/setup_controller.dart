import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:popoling_core/contracts.dart';

import '../file_project_repository.dart';
import 'git_exclude.dart';
import 'git_remote.dart';

/// 프로젝트 하나의 등록 분석 상태(FR-23).
sealed class SetupState {
  const SetupState();
}

final class Analyzing extends SetupState {
  const Analyzing(this.step);
  final AnalysisStep step;
}

/// 실행 방법을 찾았고 확인을 기다린다.
final class NeedsConfirm extends SetupState {
  const NeedsConfirm(this.analysis);
  final ProjectAnalysis analysis;
}

/// 구조는 파악했지만 실행 방법을 못 찾았다.
final class NotFound extends SetupState {
  const NotFound(this.analysis);
  final ProjectAnalysis analysis;
}

/// 실행 항목이 이미 있다.
final class Configured extends SetupState {
  const Configured();
}

final class Failed extends SetupState {
  const Failed(this.message);
  final String message;
}

/// 프로젝트별 분석 진행과 확인 후 저장을 맡는다. 앱 하나에 하나.
class SetupController extends ChangeNotifier {
  SetupController({required this.analyzer, required this.store, required this.projects});

  final ProjectAnalyzer analyzer;
  final ProjectAnalysisStore store;
  final ProjectRepository projects;

  final _states = <String, SetupState>{};
  final _running = <String>{};

  /// 마지막 분석. 저장한 뒤 실행 항목을 다 지우면 이걸로 다시 확인을 받는다.
  final _analyses = <String, ProjectAnalysis>{};

  /// [confirm] 직후 화면이 아직 들고 있는 옛 Project(실행 항목 없음). 그 Project 에만 [Configured] 를 준다.
  final _confirmedFrom = <String, Project>{};

  static const saveFailed = '실행 방법을 저장하지 못했어요. 다시 시도해 주세요.';

  /// 지금 상태. 실행 항목이 있으면 [Configured]. 아직 아무것도 모르면 null — [ensure] 를 부른다.
  SetupState? stateOf(Project p) {
    if (p.config?.services.isNotEmpty ?? false) return const Configured();
    final s = _states[p.id];
    if (s is! Configured) return s;
    if (identical(p, _confirmedFrom[p.id])) return s;
    // 저장한 뒤 실행 항목을 모두 지웠다. 빈 카드가 되지 않게 마지막 분석으로 다시 확인을 받는다
    return switch (_analyses[p.id]) { final a? => _fromAnalysis(a), null => null };
  }

  void _set(String id, SetupState s) {
    _states[id] = s;
    notifyListeners();
  }

  SetupState _fromAnalysis(ProjectAnalysis a) => a.services.isEmpty ? NotFound(a) : NeedsConfirm(a);

  /// 규칙으로 다시 분석해도 AI 가 찾아 준 결과(요약·API 목록)는 사라지지 않는다(#240 리뷰).
  ///
  /// 규칙 분석은 AI 가 못 찾은 것만 채우므로, AI 결과가 있으면 그걸 덮어쓰지 않고 남겨 둔다.
  ProjectAnalysis _withAi(ProjectAnalysis rules, ProjectAnalysis? previous) {
    if (previous == null || !previous.sources.contains(AnalysisSource.ai)) return rules;
    final apiSeen = {for (final r in rules.apis) '${r.method} ${r.path}'};
    return ProjectAnalysis(
      summary: rules.summary ?? previous.summary,
      stack: {for (final s in [...rules.stack, ...previous.stack]) s}.toList(),
      platforms: rules.platforms.isEmpty ? previous.platforms : rules.platforms,
      parts: rules.parts.isEmpty ? previous.parts : rules.parts,
      databases: rules.databases.isEmpty ? previous.databases : rules.databases,
      externals: rules.externals.isEmpty ? previous.externals : rules.externals,
      apis: [...rules.apis, for (final r in previous.apis) if (apiSeen.add('${r.method} ${r.path}')) r],
      services: rules.services.isEmpty ? previous.services : rules.services,
      skipped: rules.services.isEmpty ? previous.skipped : rules.skipped,
      requires: rules.requires.isEmpty ? previous.requires : rules.requires,
      pipelines: rules.pipelines, // 워크플로는 규칙만 찾는다(AI 가 채우지 않음)
      sources: {...rules.sources, ...previous.sources},
      analyzedAt: rules.analyzedAt,
    );
  }

  /// 저장된 분석이 있으면 그걸로 상태를 정하고, 없으면 분석한다. 실행 항목이 있어도 구조는 파악해 둔다.
  Future<void> ensure(Project p) async {
    if (_states.containsKey(p.id) || _running.contains(p.id)) return;
    final saved = await store.get(p.id);
    if (saved == null) return analyze(p);
    _analyses[p.id] = saved;
    _set(p.id, _fromAnalysis(saved)); // 실행 항목이 있으면 stateOf 가 Configured 로 본다
  }

  /// 규칙으로 다시 분석한다. 같은 프로젝트를 동시에 두 번 돌리지 않는다.
  Future<void> analyze(Project p) async {
    if (!_running.add(p.id)) return;
    final configured = (p.config?.services.isNotEmpty ?? false);
    try {
      if (!configured) _set(p.id, const Analyzing(AnalysisStep.stack));
      final a = await analyzer.analyze(p.folderPath, onStep: configured ? null : (s) => _set(p.id, Analyzing(s)));
      final merged = _withAi(a, _analyses[p.id] ?? await store.get(p.id));
      await store.save(p.id, merged);
      _analyses[p.id] = merged;
      _set(p.id, _fromAnalysis(merged));
    } on Object catch (e) {
      _set(p.id, Failed('분석하지 못했어요: ${e is PopolingException ? e.message : e}'));
    } finally {
      _running.remove(p.id);
    }
  }

  /// AI 결과(AI-01)를 저장하고 상태를 바꾼다.
  Future<void> merge(Project p, ProjectAnalysis a) async {
    await store.save(p.id, a);
    _analyses[p.id] = a;
    _set(p.id, _fromAnalysis(a));
  }

  /// 확인한 실행 방법을 `popoling.yaml` 에 저장한다. 새로 만들었으면 `.git/info/exclude` 에 넣는다.
  Future<void> confirm(Project p) async {
    final a = switch (_states[p.id]) { NeedsConfirm(:final analysis) => analysis, _ => await store.get(p.id) };
    if (a == null || a.services.isEmpty) return;
    try {
      // 저장소는 없는 폴더를 만들어서라도 쓰므로, 지워졌으면 여기서 멈춘다
      if (!await Directory(p.folderPath).exists()) throw const PopolingException(saveFailed);
      final file = File('${p.folderPath}${Platform.pathSeparator}${FileProjectRepository.configFileName}');
      final created = !await file.exists();
      final current = await projects.getProject(p.id);
      final config = current.config ?? const ProjectConfig();
      final About about;
      if (config.about.summary == null && config.about.stack.isEmpty) {
        // 저장소 링크 기본값은 Git 원격 주소에서(FR-15, AT-15). 이미 적어 둔 링크는 두고 repo 만 채운다.
        final repo = config.about.links['repo'] == null ? await gitRemoteUrl(p.folderPath) : null;
        about = About(
          summary: a.summary,
          stack: a.stack,
          links: repo == null ? config.about.links : {...config.about.links, 'repo': repo},
          memo: config.about.memo,
        );
      } else {
        about = config.about;
      }
      await projects.updateProject(current.copyWith(config: config.copyWith(about: about, services: a.services, requires: config.requires.isEmpty ? a.requires : null)));
      if (created) {
        try {
          await addGitExclude(p.folderPath, FileProjectRepository.configFileName);
        } on Object {
          // popoling.yaml 은 이미 저장됐다. 여기서 실패로 돌리면 다시 시도해도 exclude 는 영영 안 들어간다
        }
      }
      _confirmedFrom[p.id] = p;
      _set(p.id, const Configured());
    } on Object {
      _set(p.id, const Failed(saveFailed));
    }
  }
}

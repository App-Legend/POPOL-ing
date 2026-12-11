import 'package:popoling_core/contracts.dart';

import 'rules/api_rule.dart';
import 'rules/database_rule.dart';
import 'rules/external_rule.dart';
import 'rules/folder_reader.dart';
import 'rules/parts_rule.dart';
import 'rules/pipeline_rule.dart';
import 'rules/services_rule.dart';

/// 규칙으로 구조와 실행 방법을 파악한다(FR-23). 읽기만 하고 명령은 실행하지 않는다.
class RuleProjectAnalyzer implements ProjectAnalyzer {
  RuleProjectAnalyzer(this.validator, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final ConfigValidator validator;
  final DateTime Function() _clock;

  static final _issuePath = RegExp(r'^services\[(\d+)\]');

  /// 검증에 걸린 항목을 빼고, 남은 항목이 그 항목을 기다리던 의존(`dependsOn`)도 함께 정리한다.
  /// 정리한 뒤 다시 검증에 걸리는 항목이 없을 때까지 되풀이한다. 뺀 항목은 이름과 짧은 이유로 돌려준다.
  (List<ServiceConfig>, List<SkippedService>) _validated(List<ServiceConfig> services) {
    var kept = [...services];
    final skipped = <SkippedService>[];
    for (var round = 0; round <= services.length; round++) {
      final reasons = <int, String>{};
      for (final issue in validator.validate(ProjectConfig(services: kept))) {
        if (_issuePath.firstMatch(issue.path) case final m?) reasons.putIfAbsent(int.parse(m.group(1)!), () => _reason(issue.path));
      }
      if (reasons.isEmpty) break;
      final gone = {for (final i in reasons.keys) kept[i].id};
      skipped.addAll([for (final i in reasons.keys.toList()..sort()) SkippedService(id: kept[i].id, reason: reasons[i]!)]);
      kept = [for (final (i, s) in kept.indexed) if (!reasons.containsKey(i)) _withoutDeps(s, gone)];
    }
    return (kept, skipped);
  }

  /// 검증 위치로 짧은 이유를 정한다. `.id` 는 이름 겹침, `.dependsOn[n]` 은 없는 항목, `.dependsOn` 은 순환.
  static String _reason(String path) {
    if (path.endsWith('.id')) return '이름이 같은 항목이 있음';
    if (RegExp(r'\.dependsOn\[\d+\]$').hasMatch(path)) return '먼저 실행할 항목이 없음';
    if (path.endsWith('.dependsOn')) return '서로 기다리는 순환';
    return '설정이 맞지 않음';
  }

  /// [gone] 에 든 항목을 기다리는 의존만 뺀 항목. 바뀔 것이 없으면 그대로 돌려준다.
  static ServiceConfig _withoutDeps(ServiceConfig s, Set<String> gone) {
    final deps = [for (final d in s.dependsOn) if (!gone.contains(d)) d];
    if (deps.length == s.dependsOn.length) return s;
    final map = {...s.toMap()};
    if (deps.isEmpty) {
      map.remove('dependsOn');
    } else {
      map['dependsOn'] = deps;
    }
    return ProjectConfig.fromMap({'version': ProjectConfig.supportedVersion, 'services': [map]}).services.single;
  }

  @override
  Future<ProjectAnalysis> analyze(String folderPath, {void Function(AnalysisStep step)? onStep}) async {
    final r = FolderReader(folderPath);
    onStep?.call(AnalysisStep.stack);
    final parts = await findParts(r);
    final summary = await findSummary(r);
    final platforms = await findPlatforms(r, parts);
    onStep?.call(AnalysisStep.structure);
    final databases = await findDatabases(r, parts);
    final externals = await findExternals(r, parts);
    final apis = await findApis(r, parts);
    final pipelines = await findPipelines(r, parts);
    onStep?.call(AnalysisStep.services);
    final services = await findServices(r, parts);
    // 검증에 걸린 항목은 빼고 나머지만 초안으로 둔다. 뺀 항목과 이유는 남겨 화면이 알린다(#315)
    final (kept, skipped) = _validated(services);
    onStep?.call(AnalysisStep.done);
    return ProjectAnalysis(
      summary: summary,
      stack: {for (final p in parts) ...p.stack, for (final d in databases) if (d.name != unknownDatabase) d.name, for (final e in externals) e.name}.toList(),
      platforms: platforms,
      parts: parts,
      databases: databases,
      externals: externals,
      apis: apis,
      services: kept,
      skipped: skipped,
      requires: requirementsFor(kept),
      pipelines: pipelines,
      sources: const {AnalysisSource.rules},
      analyzedAt: _clock(),
    );
  }
}

import 'package:popoling_core/contracts.dart';

import 'rules/api_rule.dart';
import 'rules/database_rule.dart';
import 'rules/external_rule.dart';
import 'rules/folder_reader.dart';
import 'rules/parts_rule.dart';
import 'rules/services_rule.dart';

/// 규칙으로 구조와 실행 방법을 파악한다(FR-23). 읽기만 하고 명령은 실행하지 않는다.
class RuleProjectAnalyzer implements ProjectAnalyzer {
  RuleProjectAnalyzer(this.validator, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final ConfigValidator validator;
  final DateTime Function() _clock;

  static final _issuePath = RegExp(r'^services\[(\d+)\]');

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
    onStep?.call(AnalysisStep.services);
    final services = await findServices(r, parts);
    // 검증에 걸린 항목은 빼고 나머지만 초안으로 둔다
    final bad = {
      for (final issue in validator.validate(ProjectConfig(services: services)))
        if (_issuePath.firstMatch(issue.path) case final m?) int.parse(m.group(1)!),
    };
    onStep?.call(AnalysisStep.done);
    final kept = [for (final (i, s) in services.indexed) if (!bad.contains(i)) s];
    return ProjectAnalysis(
      summary: summary,
      stack: {for (final p in parts) ...p.stack, for (final d in databases) if (d.name != unknownDatabase) d.name, for (final e in externals) e.name}.toList(),
      platforms: platforms,
      parts: parts,
      databases: databases,
      externals: externals,
      apis: apis,
      services: kept,
      requires: requirementsFor(kept),
      sources: const {AnalysisSource.rules},
      analyzedAt: _clock(),
    );
  }
}

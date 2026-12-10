import 'dart:async';

import '../contracts/project_analysis_store.dart';
import '../models/project_analysis.dart';

/// [ProjectAnalysisStore] 의 가짜. 메모리에만 둔다.
class FakeProjectAnalysisStore implements ProjectAnalysisStore {
  final Map<String, ProjectAnalysis> saved = {};
  final _changes = StreamController<String>.broadcast();

  @override
  Future<ProjectAnalysis?> get(String projectId) async => saved[projectId];

  @override
  Future<void> save(String projectId, ProjectAnalysis analysis) async {
    saved[projectId] = analysis;
    _changes.add(projectId);
  }

  @override
  Stream<String> get changes => _changes.stream;
}

import '../contracts/check_suggester.dart';
import '../models/check_config.dart';
import '../models/check_suggestion.dart';
import '../models/probe.dart';
import '../models/project.dart';
import '../models/service_config.dart';

/// [CheckSuggester] 의 가짜. [suggestions] 에 넣은 실행 항목만 채우고, 확인 결과는 [probe] 를 그대로 돌려준다.
class FakeCheckSuggester implements CheckSuggester {
  FakeCheckSuggester({Map<String, CheckSuggestion> suggestions = const {}, this.probe}) : suggestions = {...suggestions};

  /// 실행 항목 id → 제안. 테스트 중에 바꿔도 된다.
  final Map<String, CheckSuggestion> suggestions;

  /// [tryOnce] 의 답. null 이면 보내지 않은 것으로 본다.
  ProbeResult? probe;

  @override
  Future<CheckSuggestion> suggest(Project project, ServiceConfig service) async =>
      suggestions[service.id] ?? CheckSuggestion(name: '${service.id} 헬스');

  @override
  Future<ProbeResult?> tryOnce(CheckConfig check) async => probe;
}

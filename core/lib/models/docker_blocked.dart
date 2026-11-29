import 'service_config.dart';

/// Docker 가 꺼져 있을 때 실행 흐름 카드에 보여 줄 항목별 한 줄(기획서 §6 전체 실행, AT-08).
///
/// - Compose 항목: `시작할 수 없음 · Docker 데몬 미실행`
/// - Compose 항목에 (건너서라도) 기대는 항목: `db 항목을 먼저 시작해야 해요`
/// - Docker 와 상관없는 항목은 결과에 없다.
///
/// 항목 상태는 바꾸지 않는다(아무것도 시작하지 않았으니 `중지` 그대로). 이 문구는 상태 옆에 덧붙이는 설명이다.
/// 키는 항목 ID 다.
Map<String, String> dockerBlockedNotes(List<ServiceConfig> services) {
  final byId = {for (final s in services) s.id: s};
  final notes = <String, String>{};
  for (final s in services) {
    if (s is ComposeService) {
      notes[s.id] = '시작할 수 없음 · Docker 데몬 미실행';
      continue;
    }
    final needed = _composeBefore(s, byId);
    if (needed.isEmpty) continue;
    final names = [for (final c in services) if (needed.contains(c.id)) c.id];
    notes[s.id] = '${names.join('·')} 항목을 먼저 시작해야 해요';
  }
  return notes;
}

/// [service] 가 dependsOn 을 따라가며 기대는 Compose 항목 ID. 순환·없는 이름은 건너뛴다.
Set<String> _composeBefore(ServiceConfig service, Map<String, ServiceConfig> byId) {
  final found = <String>{};
  final seen = <String>{service.id};
  final queue = [...service.dependsOn];
  while (queue.isNotEmpty) {
    final id = queue.removeLast();
    if (!seen.add(id)) continue;
    final dep = byId[id];
    if (dep == null) continue;
    if (dep is ComposeService) {
      found.add(dep.id);
    } else {
      queue.addAll(dep.dependsOn);
    }
  }
  return found;
}

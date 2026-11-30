import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/models.dart';
import 'package:popoling_project/src/discovery/file_analysis_store.dart';

void main() {
  late Directory dir;
  late File file;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('popoling_store');
    file = File('${dir.path}/project-analysis.json');
  });
  tearDown(() => dir.delete(recursive: true));

  ProjectAnalysis a(String summary) => ProjectAnalysis(summary: summary, stack: const ['React'], analyzedAt: DateTime(2026, 11, 30));

  test('저장하고 새 인스턴스로 읽으면 같다', () async {
    await FileAnalysisStore(() async => file).save('p1', a('하나'));
    expect((await FileAnalysisStore(() async => file).get('p1'))!.summary, '하나');
  });

  test('다른 프로젝트 것은 남는다', () async {
    final store = FileAnalysisStore(() async => file);
    await store.save('p1', a('하나'));
    await store.save('p2', a('둘'));
    expect((await store.get('p1'))!.summary, '하나');
    expect((await store.get('p2'))!.summary, '둘');
  });

  test('없는 프로젝트·없는 파일이면 null', () async {
    expect(await FileAnalysisStore(() async => file).get('nope'), isNull);
  });

  test('save 하면 changes 로 ID 를 알린다', () async {
    final store = FileAnalysisStore(() async => file);
    final next = store.changes.first;
    await store.save('p1', a('하나'));
    expect(await next, 'p1');
  });

  test('깨진 JSON 이면 null 을 주고 .bak 으로 옮긴 뒤 다시 저장할 수 있다', () async {
    await file.writeAsString('{ broken');
    final store = FileAnalysisStore(() async => file);
    expect(await store.get('p1'), isNull);
    expect(await File('${file.path}.bak').readAsString(), '{ broken');
    await store.save('p1', a('하나'));
    expect((await FileAnalysisStore(() async => file).get('p1'))!.summary, '하나');
  });

  test('여러 프로젝트를 동시에 저장해도 모두 남는다', () async {
    final store = FileAnalysisStore(() async => file);
    await Future.wait([for (var i = 0; i < 5; i++) store.save('p$i', a('$i'))]);
    final fresh = FileAnalysisStore(() async => file);
    for (var i = 0; i < 5; i++) {
      expect((await fresh.get('p$i'))?.summary, '$i');
    }
  });
}

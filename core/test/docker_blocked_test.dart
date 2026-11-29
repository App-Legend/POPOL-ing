import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/models.dart';

void main() {
  const db = ComposeService(id: 'db', file: './docker-compose.yml', services: ['mysql']);
  const cache = ComposeService(id: 'cache', file: './docker-compose.yml', services: ['redis']);
  const api = ProcessService(id: 'api', command: ['npm', 'start'], dependsOn: ['db']);
  const web = ProcessService(id: 'web', command: ['npm', 'run', 'dev'], dependsOn: ['api']);
  const worker = ProcessService(id: 'worker', command: ['node', 'w.js'], dependsOn: ['db', 'cache']);
  const docs = ProcessService(id: 'docs', command: ['npm', 'run', 'docs']);
  const storage = RemoteService(id: 'storage', ready: HttpReady(url: 'https://storage.example.com/health'));

  test('Compose 항목은 "시작할 수 없음 · Docker 데몬 미실행"', () {
    final notes = dockerBlockedNotes(const [db, api]);
    expect(notes['db'], '시작할 수 없음 · Docker 데몬 미실행');
  });

  test('Compose 항목에 기대는 항목은 그 항목을 먼저 시작해야 한다고 알린다 (건너서 기대도)', () {
    final notes = dockerBlockedNotes(const [db, api, web]);
    expect(notes['api'], 'db 항목을 먼저 시작해야 해요');
    expect(notes['web'], 'db 항목을 먼저 시작해야 해요');
  });

  test('여러 Compose 항목에 기대면 항목 순서대로 함께 적는다', () {
    final notes = dockerBlockedNotes(const [db, cache, worker]);
    expect(notes['worker'], 'db·cache 항목을 먼저 시작해야 해요');
  });

  test('Docker 와 상관없는 항목은 문구가 없다', () {
    final notes = dockerBlockedNotes(const [db, api, docs, storage]);
    expect(notes.containsKey('docs'), isFalse);
    expect(notes.containsKey('storage'), isFalse);
  });

  test('Compose 항목이 없으면 빈 결과', () {
    expect(dockerBlockedNotes(const [docs, storage]), isEmpty);
  });

  test('서로 기대는 잘못된 설정이나 없는 항목 이름에도 멈추지 않는다', () {
    const a = ProcessService(id: 'a', command: ['x'], dependsOn: ['b', 'db']);
    const b = ProcessService(id: 'b', command: ['x'], dependsOn: ['a', 'nope']);
    final notes = dockerBlockedNotes(const [db, a, b]);
    expect(notes['a'], 'db 항목을 먼저 시작해야 해요');
    expect(notes['b'], 'db 항목을 먼저 시작해야 해요');
  });
}

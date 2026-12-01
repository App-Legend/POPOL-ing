import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/models.dart';
import 'package:popoling_project/src/command_summary.dart';

void main() {
  group('summarizeCommands', () {
    test('서비스가 없으면 실행할 항목이 없다고 한다', () {
      expect(summarizeCommands(const []), '실행할 항목이 없어요.');
    });

    test('프로세스 서비스를 한 줄로 요약한다', () {
      final s = ProcessService(
        id: 'api',
        command: const ['./gradlew', 'bootRun'],
        cwd: './backend',
      );
      expect(
        summarizeCommands([s]),
        'api: ./gradlew bootRun (작업 폴더: ./backend)',
      );
    });

    test('docker compose 서비스를 요약한다', () {
      final s = ComposeService(id: 'db', file: './docker-compose.yml');
      expect(summarizeCommands([s]), 'db: Docker Compose 시작 (./docker-compose.yml)');
    });

    test('원격 서비스를 요약한다', () {
      final s = RemoteService(id: 'storage', ready: const NoneReady());
      expect(summarizeCommands([s]), 'storage: 원격 연결 확인');
    });
    test('줄바꿈·탭은 글자로 보여 주고 빈 인자는 ""로 보여 다른 명령 줄처럼 보이지 않는다', () {
      final s = ProcessService(id: 'x', command: const ['node', '-e', 'a()\nrm -rf ~', '', 'b\tc']);
      expect(summarizeCommands([s]), r'x: node -e "a()\nrm -rf ~" "" "b\tc"');
    });
  });

  group('summarizeCommandsDetailed', () {
    test('서비스가 없으면 실행할 항목이 없다고 한다', () {
      expect(summarizeCommandsDetailed(const []), '실행할 항목이 없어요.');
    });

    test('프로세스 서비스를 항목별로 상세히 요약한다 (#93)', () {
      final s = ProcessService(
        id: 'api',
        command: const ['npm', 'start'],
        cwd: './backend',
        envFile: '.env.local',
        env: {'NODE_ENV': 'development'},
      );
      final result = summarizeCommandsDetailed([s]);
      expect(result, contains('[ api ]'));
      expect(result, contains('명령: npm start'));
      expect(result, contains('작업 폴더: ./backend'));
      expect(result, contains('비밀값 파일: .env.local'));
      expect(result, contains('환경변수: NODE_ENV'));
    });

    test('작업 폴더가 .이면 생략한다', () {
      final s = ProcessService(id: 'web', command: const ['python', '-m', 'http.server']);
      final result = summarizeCommandsDetailed([s]);
      expect(result, contains('[ web ]'));
      expect(result, contains('명령: python -m http.server'));
      expect(result, isNot(contains('작업 폴더')));
    });

    test('여러 서비스를 항목별로 나눠서 보여 준다', () {
      final services = [
        ProcessService(id: 'api', command: const ['npm', 'start'], cwd: './backend'),
        ProcessService(id: 'web', command: const ['npm', 'run', 'dev'], cwd: './frontend'),
      ];
      final result = summarizeCommandsDetailed(services);
      expect(result, contains('[ api ]'));
      expect(result, contains('[ web ]'));
      expect(result, contains('작업 폴더: ./backend'));
      expect(result, contains('작업 폴더: ./frontend'));
    });
  });
}

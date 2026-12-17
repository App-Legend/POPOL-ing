import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:popoling_core/shell_path.dart';

import 'posix_process_launcher.dart';
import 'windows_job.dart';
import 'windows_process_launcher.dart';

/// 실행 항목 프로세스를 띄우는 부품. OS별 구현이 프로세스 트리를 통째로 멈출 수 있게 띄운다.
///
/// 명령은 중계(`popoling-relay`)가 띄운다. 중계가 출력을 받아 로그 파일에 쓰므로 앱이 꺼져도 명령은 계속 돈다.
/// `runner/` 안에서만 쓴다. 다른 기능은 `Orchestrator` 계약으로 실행을 맡긴다.
abstract interface class ProcessLauncher {
  /// 이 OS 의 구현. OS 를 고르는 곳은 여기 한 곳이다. [relay] 는 중계 실행 파일 경로.
  static ProcessLauncher forPlatform({required String relay}) =>
      Platform.isWindows ? WindowsProcessLauncher(relay: relay) : PosixProcessLauncher(relay: relay);

  /// [command] 를 셸 해석 없이 실행한다. [command] 의 첫 칸은 PATH 에서 찾는다. 출력은 [log] 에도 남는다.
  ///
  /// 명령이 없거나 바로 실패해도 예외가 아니라, 종료 코드와 stderr 로 알린다(없는 명령·중계 없음은 127).
  /// [command] 가 비어 있으면 [ArgumentError], [workingDirectory] 가 없으면 [ProcessException].
  Future<RunningProcess> start(
    List<String> command, {
    required String workingDirectory,
    Map<String, String> environment = const {},
    required LogTarget log,
  });

  /// 앱을 다시 켜기 전에 띄운 기록([pid]·[startedAt]·[jobName])에 다시 붙는다.
  /// 그 프로세스가 내가 띄운 중계라고 증명될 때만 [Attached] 다. 예외를 던지지 않는다.
  Future<AttachResult> attach({required int pid, required DateTime startedAt, String? jobName});

  /// [workingDirectory] 에서 [command] 가 이미 돌고 있으면(터미널에서 켠 것 등) 그 PID. 못 찾거나 확인할 수 없으면 null.
  /// 포트가 없는 항목이 두 번 뜨지 않게 시작 전에 본다. 예외를 던지지 않는다.
  Future<int?> findRunning(List<String> command, {required String workingDirectory});

  /// [findRunning] 으로 찾은 [pid] 의 사용량(FR-21). macOS 는 그 PID 가 든 프로세스 그룹(터미널이 명령마다 만든 묶음),
  /// Windows 는 그 PID 와 자식·손자의 합이다(`flutter run` 의 실제 앱이 자식이라). 못 읽으면 null. 예외를 던지지 않는다.
  Future<GroupUsage?> usageOf(int pid);

  /// [pid] 프로세스가 이 포폴링 자신이거나 이 포폴링을 켠 프로세스(부모·조상)인가. 그걸 끄면 포폴링도 같이 꺼진다.
  /// 이 저장소를 `flutter run` 으로 켠 포폴링에 이 저장소를 등록하면 생긴다. 알 수 없으면 false. 예외를 던지지 않는다.
  Future<bool> containsSelf(int pid);

  /// [findRunning] 으로 찾은 [pid] 하나에 정상 종료([force] 면 강제 종료) 신호를 보낸다. 예외를 던지지 않는다.
  /// 사용자가 확인 창에서 동의한 뒤 `RunnerOrchestrator.endOutside` 만 부른다. 그룹이 아니라 PID 하나인 이유: 실행 방식에 따라 터미널 셸이 같은 그룹일 수 있다.
  Future<void> endOutside(int pid, {required bool force});
}

/// 명령줄 [args] 가 [command] 를 띄운 것으로 보인다: 첫 칸의 이름이 들어 있고, 나머지 인자가 모두 순서대로 있다.
/// 정확히 같을 수는 없다. `flutter run` 은 `dart … flutter_tools.snapshot run -d mac` 으로 보인다.
bool looksLike(String args, List<String> command) {
  if (command.isEmpty || !args.contains(command.first.split(RegExp(r'[/\\]')).last)) return false;
  var i = 1;
  for (final t in args.trim().split(RegExp(r'\s+')).skip(1)) {
    if (i < command.length && t == command[i]) i++;
  }
  return i == command.length;
}

/// 프로세스 묶음(그룹·Job) 하나의 사용량. [cpu] 는 지금까지 쓴 CPU 시간 합, [memory] 는 지금 메모리(바이트).
typedef GroupUsage = ({Duration cpu, int memory});

/// 이 컴퓨터의 실제 메모리(바이트). 읽지 못하면 null.
Future<int?> totalMemory() async => Platform.isWindows ? windowsTotalMemory() : posixTotalMemory();

/// 도구(git 과 그 도우미 등)를 찾을 환경 변수. macOS 에서 아이콘으로 켠 앱은 PATH 가 짧다.
Future<Map<String, String>> toolEnvironment() async => Platform.isWindows ? const {} : {'PATH': await loginShellPath()};

/// 출력을 남길 로그 파일과 거기서 가릴 `.env` 값.
class LogTarget {
  const LogTarget(this.file, {this.secrets = const [], this.maxBytes = 10 * 1024 * 1024, this.keep = 3});

  final File file;
  final List<String> secrets;
  final int maxBytes;
  final int keep;
}

/// [ProcessLauncher.attach] 결과.
sealed class AttachResult {
  const AttachResult();
}

/// 내가 띄운 것이 증명됐다. [process] 로 멈추고 포트 주인을 판단한다.
final class Attached extends AttachResult {
  const Attached(this.process);

  final RunningProcess process;
}

/// 살아 있지만 내가 띄운 것이라고 증명할 수 없다. 멈추지 않는다.
final class Unverified extends AttachResult {
  const Unverified();
}

/// 이미 끝났다.
final class Gone extends AttachResult {
  const Gone();
}

/// 띄운 프로세스 하나(와 그 자식들).
abstract interface class RunningProcess {
  /// 띄운 프로세스의 PID.
  int get pid;

  /// 멈출 때 신호를 보낼 프로세스 그룹. 자식·손자도 이 그룹에 든다.
  int get pgid;

  DateTime get startedAt;

  /// Windows: 이 프로세스를 묶은 이름 붙은 Job. 앱을 다시 켠 뒤 이 이름으로 다시 붙는다. macOS 는 null.
  String? get jobName;

  /// stdout·stderr 를 줄 단위로, 나온 순서대로. 프로세스가 출력을 닫으면 끝난다. 한 번만 구독할 수 있다.
  Stream<OutputLine> get output;

  /// 띄운 프로세스의 종료 코드. 자식·손자는 그 뒤에도 남아 있을 수 있다([groupAlive]).
  /// 다시 붙은 프로세스는 종료 코드를 모르니 끝나면 -1 이다(로그 끝 줄에 있다).
  Future<int> get exitCode;

  /// 그룹에 프로세스가 하나라도 남아 있다.
  Future<bool> get groupAlive;

  /// [pid] 가 지금 이 그룹(Windows 는 Job)에 든 프로세스다. 포트 주인이 내 항목인지 판단할 때 쓴다.
  /// 확인할 수 없으면 false 다(내 것이라고 하지 않는다).
  Future<bool> contains(int pid);

  /// 그룹(Windows 는 Job) 전체의 사용량(FR-21). 이미 끝났거나 읽지 못하면 null.
  Future<GroupUsage?> usage();

  /// 그룹 전체에 종료 신호를 보내고 [timeout] 동안 기다린다. 그래도 남아 있으면 강제 종료한다.
  /// 이미 끝났으면 아무것도 하지 않는다.
  Future<StopResult> stop(Duration timeout);
}

/// 출력 한 줄.
class OutputLine {
  const OutputLine(this.text, {required this.isError, required this.at});

  final String text;

  /// stderr 에서 나온 줄.
  final bool isError;

  final DateTime at;
}

/// 멈춘 결과.
class StopResult {
  const StopResult({required this.forced});

  /// 종료 신호로 멈추지 않아 강제 종료했다(전체 종료 결과에 표시).
  final bool forced;
}

/// [process] 의 stdout·stderr 를 줄 단위로, 나온 순서대로. 둘 다 닫히면 끝난다.
/// 바로 읽기 시작해 둔다. 안 읽으면 출력 버퍼가 차서 프로세스가 멈춘다.
Stream<OutputLine> outputLines(Process process) {
  final out = StreamController<OutputLine>();
  var open = 2;
  void pipe(Stream<List<int>> bytes, {required bool isError}) {
    bytes
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen((line) => out.add(OutputLine(line, isError: isError, at: DateTime.now())), onDone: () {
      if (--open == 0) out.close();
    });
  }

  pipe(process.stdout, isError: false);
  pipe(process.stderr, isError: true);
  return out.stream;
}

/// 띄우지 않은 명령. 띄운 것처럼 안내 한 줄과 종료 코드를 알린다.
class RefusedProcess implements RunningProcess {
  RefusedProcess(String message, int code)
      : output = Stream.value(OutputLine(message, isError: true, at: DateTime.now())),
        exitCode = Future.value(code);

  @override
  int get pid => 0;

  @override
  int get pgid => 0;

  @override
  final DateTime startedAt = DateTime.now();

  @override
  String? get jobName => null;

  @override
  final Stream<OutputLine> output;

  @override
  final Future<int> exitCode;

  @override
  Future<bool> get groupAlive async => false;

  @override
  Future<bool> contains(int pid) async => false;

  @override
  Future<GroupUsage?> usage() async => null;

  @override
  Future<StopResult> stop(Duration timeout) async => const StopResult(forced: false);
}

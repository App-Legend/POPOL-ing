import 'dart:ffi';
import 'dart:io' show pid;

import 'package:ffi/ffi.dart';

/// Windows Job Object 하나. 프로세스를 넣으면 그 뒤에 생기는 자식·손자도 같은 Job 에 들어가,
/// 부모가 먼저 끝나도 Job 째 멈출 수 있다(macOS 의 프로세스 그룹 역할).
///
/// 핸들로만 다루므로 PID 가 재사용돼도 남의 프로세스를 멈추지 않는다. 다 쓰면 [close] 한다.
class WindowsJob {
  /// 새 Job. [name] 을 주면 이름 붙은 Job 이라, 핸들을 쥔 프로세스가 있는 동안 [open] 으로 다시 열 수 있다.
  WindowsJob({String? name})
      : _job = using((arena) => _createJobObject(nullptr, name == null ? nullptr : name.toNativeUtf16(allocator: arena))) {
    if (_job == nullptr) throw StateError('Windows Job Object 를 만들 수 없어요.');
  }

  WindowsJob._(this._job);

  /// 이름 붙은 Job 을 다시 연다. 없으면(핸들을 쥔 프로세스가 모두 끝났으면) null.
  static WindowsJob? open(String name) {
    final job = using((arena) => _openJobObject(_jobObjectQuery | _jobObjectTerminate, 0, name.toNativeUtf16(allocator: arena)));
    return job == nullptr ? null : WindowsJob._(job);
  }

  final Pointer<Void> _job;
  var _closed = false;

  /// 이 앱이 띄운 [childPid] 프로세스를 이 Job 에 넣는다. 이미 끝났거나, 열 수 없거나,
  /// 그 PID 가 벌써 남의 프로세스에 재사용됐으면(부모가 이 앱이 아니면) 넣지 않고 false.
  bool assign(int childPid) {
    final process = _openProcess(_processSetQuota | _processTerminate | _processQueryLimitedInformation, 0, childPid);
    if (process == nullptr) return false;
    try {
      // 핸들을 연 동안은 PID 가 재사용되지 않으니, 연 뒤에 부모를 확인하면 충분하다.
      return _parentPid(process) == pid && _assignProcessToJobObject(_job, process) != 0;
    } finally {
      _closeHandle(process);
    }
  }

  /// [processId] 프로세스가 지금 이 Job 에 들어 있다. 열 수 없거나 물어보지 못했으면 false.
  bool contains(int processId) {
    if (_closed) return false;
    final process = _openProcess(_processQueryLimitedInformation, 0, processId);
    if (process == nullptr) return false;
    final result = calloc<Int32>();
    try {
      return _isProcessInJob(process, _job, result) != 0 && result.value != 0;
    } finally {
      calloc.free(result);
      _closeHandle(process);
    }
  }

  /// Job 안의 프로세스를 모두 강제 종료한다. 실패하면 false.
  bool terminate() => !_closed && _terminateJobObject(_job, 1) != 0;

  /// Job 안에 살아 있는 프로세스 수. 닫았으면 0, 물어보지 못했으면 null.
  int? get activeProcesses {
    if (_closed) return 0;
    final info = calloc<Uint8>(_accountingInfoSize);
    try {
      if (_queryInformationJobObject(_job, _jobObjectBasicAccountingInformation, info.cast(), _accountingInfoSize, nullptr) == 0) {
        return null;
      }
      // JOBOBJECT_BASIC_ACCOUNTING_INFORMATION: LARGE_INTEGER 4개(32바이트) 뒤 DWORD
      // TotalPageFaultCount, TotalProcesses, ActiveProcesses, TotalTerminatedProcesses.
      return info.cast<Uint32>()[10];
    } finally {
      calloc.free(info);
    }
  }

  /// Job 의 누적 CPU 시간(끝난 프로세스 포함)과 지금 든 프로세스의 메모리(작업 집합) 합(FR-21). 닫았거나 물어보지 못했으면 null.
  ({Duration cpu, int memory})? get usage {
    if (_closed) return null;
    return using((arena) {
      final info = arena<Uint8>(_accountingInfoSize);
      if (_queryInformationJobObject(_job, _jobObjectBasicAccountingInformation, info.cast(), _accountingInfoSize, nullptr) == 0) {
        return null;
      }
      // TotalUserTime·TotalKernelTime(100ns 단위)이 맨 앞 LARGE_INTEGER 두 개다.
      final times = info.cast<Int64>();
      final cpu = Duration(microseconds: (times[0] + times[1]) ~/ 10);
      // JOBOBJECT_BASIC_PROCESS_ID_LIST: DWORD 두 개 뒤 ULONG_PTR 목록. 칸이 모자라 실패해도 들어간 만큼은 채워지고,
      // 아예 실패하면 0 으로 비워 둔 개수 그대로라 메모리 0 이 된다.
      final list = arena<Uint8>(_pidListSize);
      _queryInformationJobObject(_job, _jobObjectBasicProcessIdList, list.cast(), _pidListSize, nullptr);
      final count = list.cast<Uint32>()[1];
      final pids = (list + 8).cast<Uint64>();
      final counters = arena<Uint8>(_memoryCountersSize);
      var memory = 0;
      for (var i = 0; i < count; i++) {
        final process = _openProcess(_processQueryLimitedInformation, 0, pids[i]);
        if (process == nullptr) continue; // 그 사이 끝났다
        try {
          // PROCESS_MEMORY_COUNTERS(64비트): DWORD 두 개, PeakWorkingSetSize, WorkingSetSize(오프셋 16).
          if (_getProcessMemoryInfo(process, counters.cast(), _memoryCountersSize) != 0) memory += (counters + 16).cast<Uint64>().value;
        } finally {
          _closeHandle(process);
        }
      }
      return (cpu: cpu, memory: memory);
    });
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _closeHandle(_job);
  }
}

/// [processId] 프로세스가 아직 끝나지 않았다. 열 수 없으면 false.
bool windowsProcessAlive(int processId) {
  final process = _openProcess(_processQueryLimitedInformation, 0, processId);
  if (process == nullptr) return false;
  final code = calloc<Uint32>();
  try {
    return _getExitCodeProcess(process, code) != 0 && code.value == _stillActive;
  } finally {
    calloc.free(code);
    _closeHandle(process);
  }
}

/// 이 컴퓨터의 실제 메모리(바이트). 물어보지 못했으면 null.
int? windowsTotalMemory() => using((arena) {
      // MEMORYSTATUSEX: dwLength(4), dwMemoryLoad(4), ullTotalPhys(오프셋 8). 64바이트.
      final status = arena<Uint8>(64);
      status.cast<Uint32>().value = 64;
      return _globalMemoryStatusEx(status.cast()) == 0 ? null : (status + 8).cast<Uint64>().value;
    });

/// 이 컴퓨터에서 도는 프로세스의 PID 들. 물어보지 못했으면 빈 목록.
List<int> windowsProcessIds() => using((arena) {
      const max = 4096;
      final ids = arena<Uint32>(max);
      final bytes = arena<Uint32>();
      if (_enumProcesses(ids, max * 4, bytes) == 0) return const <int>[];
      return [for (var i = 0; i < bytes.value ~/ 4; i++) if (ids[i] != 0) ids[i]];
    });

/// [processId] 의 명령줄과 작업 폴더(프로세스 안의 PEB 에서 읽는다). 열 수 없거나(관리자·다른 사용자),
/// 32비트 프로세스거나, 읽지 못하면 null. 터미널에서 켠 항목을 작업 폴더로 가려낼 때 쓴다.
({String commandLine, String cwd})? windowsProcessInfo(int processId) {
  final process = _openProcess(_processQueryInformation | _processVmRead, 0, processId);
  if (process == nullptr) return null;
  try {
    return using((arena) {
      // 32비트(WOW64) 프로세스는 64비트 쪽 PEB 의 작업 폴더가 맞지 않을 수 있어 건너뛴다.
      final wow = arena<Uint64>();
      if (_ntQueryInformationProcess(process, _processWow64Information, wow.cast(), 8, nullptr) != 0 || wow.value != 0) return null;
      // PROCESS_BASIC_INFORMATION(64비트): PebBaseAddress 가 오프셋 8.
      final basic = arena<Uint8>(48);
      if (_ntQueryInformationProcess(process, 0, basic.cast(), 48, nullptr) != 0) return null;
      final buf = arena<Uint8>(16);
      int? read64(int address) => _readProcessMemory(process, Pointer.fromAddress(address), buf.cast(), 8, nullptr) == 0 ? null : buf.cast<Uint64>().value;
      String? readString(int address) {
        // UNICODE_STRING(64비트): Length(바이트, USHORT) 오프셋 0, Buffer 오프셋 8.
        if (_readProcessMemory(process, Pointer.fromAddress(address), buf.cast(), 16, nullptr) == 0) return null;
        final length = buf.cast<Uint16>().value;
        final text = arena<Uint16>(length ~/ 2 + 1);
        if (_readProcessMemory(process, Pointer.fromAddress((buf + 8).cast<Uint64>().value), text.cast(), length, nullptr) == 0) return null;
        return String.fromCharCodes(text.asTypedList(length ~/ 2));
      }

      // PEB(64비트) 오프셋 0x20 ProcessParameters → RTL_USER_PROCESS_PARAMETERS 의 CurrentDirectory.DosPath(0x38)·CommandLine(0x70).
      final params = read64((basic + 8).cast<Uint64>().value + 0x20);
      if (params == null) return null;
      final cwd = readString(params + 0x38), commandLine = readString(params + 0x70);
      return cwd == null || commandLine == null ? null : (commandLine: commandLine, cwd: cwd);
    });
  } finally {
    _closeHandle(process);
  }
}

/// [processId] 프로세스 하나의 누적 CPU 시간과 메모리(작업 집합). 열 수 없으면 null.
({Duration cpu, int memory})? windowsProcessUsage(int processId) {
  final process = _openProcess(_processQueryLimitedInformation, 0, processId);
  if (process == nullptr) return null;
  try {
    return using((arena) {
      // FILETIME(100ns) 네 개: 만든 시각, 끝난 시각, 커널, 사용자.
      final times = arena<Uint64>(4);
      if (_getProcessTimes(process, times.cast(), (times + 1).cast(), (times + 2).cast(), (times + 3).cast()) == 0) return null;
      final counters = arena<Uint8>(_memoryCountersSize);
      if (_getProcessMemoryInfo(process, counters.cast(), _memoryCountersSize) == 0) return null;
      return (cpu: Duration(microseconds: (times[2] + times[3]) ~/ 10), memory: (counters + 16).cast<Uint64>().value);
    });
  } finally {
    _closeHandle(process);
  }
}

/// [processId] 의 부모 PID 와 만들어진 시각(FILETIME). 열 수 없거나 물어보지 못했으면 null.
({int parent, int created})? _basics(int processId) {
  final process = _openProcess(_processQueryLimitedInformation, 0, processId);
  if (process == nullptr) return null;
  try {
    final parent = _parentPid(process);
    if (parent == null) return null;
    return using((arena) {
      final times = arena<Uint64>(4);
      if (_getProcessTimes(process, times.cast(), (times + 1).cast(), (times + 2).cast(), (times + 3).cast()) == 0) return null;
      return (parent: parent, created: times[0]);
    });
  } finally {
    _closeHandle(process);
  }
}

/// [rootId] 와 그 아래 자식·손자 프로세스의 PID(첫 칸이 [rootId]). 부모 번호는 다른 프로세스에 재사용될 수 있어서,
/// 자식이 부모보다 늦게 만들어진 것만 따라간다. 읽을 수 없는 프로세스는 빠진다.
List<int> windowsProcessTree(int rootId) {
  final all = <int, ({int parent, int created})>{};
  for (final id in windowsProcessIds()) {
    if (_basics(id) case final b?) all[id] = b;
  }
  final tree = [rootId];
  final seen = {rootId};
  for (var i = 0; i < tree.length; i++) {
    final parentCreated = all[tree[i]]?.created ?? 0;
    for (final MapEntry(key: id, value: b) in all.entries) {
      if (seen.contains(id) || b.parent != tree[i] || b.created < parentCreated) continue;
      seen.add(id);
      tree.add(id);
    }
  }
  return tree;
}

/// [processId] 와 그 아래 자식·손자 프로세스의 누적 CPU 시간·메모리 합. `flutter run` 처럼 실제 일하는 앱이 아래에 있는 프로세스를 재려고 한다.
/// 뿌리를 열 수 없으면 null. 자식이 끝나면 합이 줄 수 있다.
({Duration cpu, int memory})? windowsProcessTreeUsage(int processId) {
  final root = windowsProcessUsage(processId);
  if (root == null) return null;
  var cpu = root.cpu, memory = root.memory;
  for (final id in windowsProcessTree(processId).skip(1)) {
    if (windowsProcessUsage(id) case final u?) {
      cpu += u.cpu;
      memory += u.memory;
    }
  }
  return (cpu: cpu, memory: memory);
}

/// [target] 프로세스가 이 앱 자신이거나 이 앱을 (자식·손자로) 켠 프로세스인가. 이 앱에서 위로 부모를 따라가 본다.
bool windowsProcessContainsSelf(int target) {
  var id = pid;
  var childCreated = _basics(id)?.created;
  for (var i = 0; i < 64; i++) {
    if (id == target) return true;
    final b = _basics(id);
    if (b == null || b.parent == 0) return false;
    final parent = _basics(b.parent);
    // 부모가 자식보다 늦게 만들어졌으면 번호가 재사용된 것이다
    if (parent == null || (childCreated != null && parent.created > childCreated)) return false;
    id = b.parent;
    childCreated = parent.created;
  }
  return false;
}

/// [process] 의 부모 PID. 물어보지 못했으면 null.
int? _parentPid(Pointer<Void> process) {
  // PROCESS_BASIC_INFORMATION(64비트): ... UniqueProcessId(오프셋 32), InheritedFromUniqueProcessId(40). 48바이트.
  final info = calloc<Uint8>(48);
  try {
    if (_ntQueryInformationProcess(process, 0, info.cast(), 48, nullptr) != 0) return null;
    return info.cast<Uint64>()[5];
  } finally {
    calloc.free(info);
  }
}

const _processTerminate = 0x0001;
const _processSetQuota = 0x0100;
const _processQueryLimitedInformation = 0x1000;
const _processQueryInformation = 0x0400;
const _processVmRead = 0x0010;
const _processWow64Information = 26;
const _jobObjectQuery = 0x0004;
const _jobObjectTerminate = 0x0008;
const _stillActive = 259;
const _jobObjectBasicAccountingInformation = 1;
const _accountingInfoSize = 48;
const _jobObjectBasicProcessIdList = 3;
const _pidListSize = 8 + 1024 * 8;
const _memoryCountersSize = 72;

final _kernel32 = DynamicLibrary.open('kernel32.dll');

final _createJobObject = _kernel32.lookupFunction<Pointer<Void> Function(Pointer<Void>, Pointer<Utf16>),
    Pointer<Void> Function(Pointer<Void>, Pointer<Utf16>)>('CreateJobObjectW');
final _openJobObject = _kernel32.lookupFunction<Pointer<Void> Function(Uint32, Int32, Pointer<Utf16>),
    Pointer<Void> Function(int, int, Pointer<Utf16>)>('OpenJobObjectW');
final _getExitCodeProcess = _kernel32.lookupFunction<Int32 Function(Pointer<Void>, Pointer<Uint32>),
    int Function(Pointer<Void>, Pointer<Uint32>)>('GetExitCodeProcess');
final _openProcess = _kernel32
    .lookupFunction<Pointer<Void> Function(Uint32, Int32, Uint32), Pointer<Void> Function(int, int, int)>('OpenProcess');
final _assignProcessToJobObject = _kernel32.lookupFunction<Int32 Function(Pointer<Void>, Pointer<Void>),
    int Function(Pointer<Void>, Pointer<Void>)>('AssignProcessToJobObject');
final _isProcessInJob = _kernel32.lookupFunction<Int32 Function(Pointer<Void>, Pointer<Void>, Pointer<Int32>),
    int Function(Pointer<Void>, Pointer<Void>, Pointer<Int32>)>('IsProcessInJob');
final _terminateJobObject = _kernel32
    .lookupFunction<Int32 Function(Pointer<Void>, Uint32), int Function(Pointer<Void>, int)>('TerminateJobObject');
final _queryInformationJobObject = _kernel32.lookupFunction<
    Int32 Function(Pointer<Void>, Int32, Pointer<Void>, Uint32, Pointer<Uint32>),
    int Function(Pointer<Void>, int, Pointer<Void>, int, Pointer<Uint32>)>('QueryInformationJobObject');
final _ntQueryInformationProcess = DynamicLibrary.open('ntdll.dll').lookupFunction<
    Int32 Function(Pointer<Void>, Int32, Pointer<Void>, Uint32, Pointer<Uint32>),
    int Function(Pointer<Void>, int, Pointer<Void>, int, Pointer<Uint32>)>('NtQueryInformationProcess');
final _getProcessMemoryInfo = _kernel32.lookupFunction<Int32 Function(Pointer<Void>, Pointer<Void>, Uint32),
    int Function(Pointer<Void>, Pointer<Void>, int)>('K32GetProcessMemoryInfo');
final _enumProcesses = _kernel32.lookupFunction<Int32 Function(Pointer<Uint32>, Uint32, Pointer<Uint32>),
    int Function(Pointer<Uint32>, int, Pointer<Uint32>)>('K32EnumProcesses');
final _readProcessMemory = _kernel32.lookupFunction<Int32 Function(Pointer<Void>, Pointer<Void>, Pointer<Void>, IntPtr, Pointer<IntPtr>),
    int Function(Pointer<Void>, Pointer<Void>, Pointer<Void>, int, Pointer<IntPtr>)>('ReadProcessMemory');
final _getProcessTimes = _kernel32.lookupFunction<
    Int32 Function(Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Void>),
    int Function(Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Void>)>('GetProcessTimes');
final _globalMemoryStatusEx =
    _kernel32.lookupFunction<Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>('GlobalMemoryStatusEx');
final _closeHandle =
    _kernel32.lookupFunction<Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>('CloseHandle');

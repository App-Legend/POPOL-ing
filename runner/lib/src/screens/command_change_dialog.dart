import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

/// 항목 하나의 실행 내용을 한 줄로: 명령·포트·폴더·.env 파일·환경변수 이름·Compose 파일. 환경변수 값은 쓰지 않는다.
/// 원격 항목은 실행하는 명령이 없어 null.
String? commandLine(ServiceConfig s) => switch (s) {
      ProcessService(:final command, :final cwd, :final envFile, :final env, :final ports) => [
          shownCommand(command), // 인자 속 줄바꿈이 다른 줄처럼 보이지 않게
          if (ports.isNotEmpty) '포트 ${ports.join(', ')}',
          if (cwd != '.') '폴더 $cwd',
          ?envFile,
          if (env.isNotEmpty) '환경변수 ${env.keys.join(', ')}', // 값은 비밀일 수 있어 이름만
        ].join(' · '),
      ComposeService(:final file, :final services) => ['docker compose -f $file up', ...services].join(' '),
      RemoteService() => null,
    };

/// 바뀐 항목 하나. [before] 가 null 이면 새로 생긴 항목, [after] 가 null 이면 빠진 항목.
typedef CommandChange = ({String id, String? before, String? after});

/// [before] 설정과 [after] 설정의 실행 내용이 다른 항목들. [before] 를 모르면 [after] 의 모든 항목.
List<CommandChange> commandChanges(ProjectConfig? before, ProjectConfig? after) {
  final old = {for (final s in before?.services ?? const <ServiceConfig>[]) s.id: commandLine(s)};
  final now = {for (final s in after?.services ?? const <ServiceConfig>[]) s.id: commandLine(s)};
  if (before == null) return [for (final MapEntry(:key, :value) in now.entries) if (value != null) (id: key, before: null, after: value)];
  return [
    for (final MapEntry(:key, :value) in now.entries)
      if (value != old[key]) (id: key, before: old[key], after: value),
    for (final MapEntry(:key, :value) in old.entries)
      if (!now.containsKey(key) && value != null) (id: key, before: value, after: null),
  ];
}

/// 최신 코드를 받아 실행 명령이 바뀌었을 때 실행 전에 묻는다(#103, 기획서 §9 확인 창).
/// [before] 는 마지막으로 확인한 설정(모르면 null), [commit] 은 popoling.yaml 을 마지막으로 바꾼 커밋.
/// [확인하고 실행]이면 true. 기본(Enter)은 [취소]다.
Future<bool> confirmChangedCommands(BuildContext context, {required ProjectConfig? before, required Project now, FileCommit? commit}) async {
  final changes = commandChanges(before, now.config);
  const muted = TextStyle(fontSize: 13, color: C.muted);
  final line = mono.copyWith(fontSize: 13);
  return await showDialog<bool>(
        context: context,
        builder: (c) => Dialog(
          child: DialogBody(
            before == null ? '실행할 명령을 확인해 주세요' : '최신 코드에서 실행 명령이 바뀌었어요',
            maxWidth: 560,
            [
              Text(
                before == null
                    ? '아래 명령을 이 컴퓨터에서 실행해요. 내용을 보고 실행할지 정해 주세요.'
                    : '받은 코드의 popoling.yaml 에서 실행할 명령이 바뀌었어요. 모르는 명령이 실행되지 않게 먼저 확인해 주세요.',
                style: const TextStyle(fontSize: 14, color: C.text2, height: 1.6),
              ),
              if (commit != null)
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: C.headBg, border: Border.all(color: C.border), borderRadius: BorderRadius.circular(8)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
                    const Text('popoling.yaml 을 마지막으로 바꾼 커밋', style: muted),
                    Text('${commit.shortHash} · ${commit.subject}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                    Text('${commit.author} · ${_date(commit.committedAt)}', style: muted),
                  ]),
                ),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 280),
                child: SingleChildScrollView(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 10, children: [
                    if (changes.isEmpty) const Text('바뀐 실행 명령을 찾지 못했어요. 설정 탭에서 전체 내용을 볼 수 있어요.', style: muted),
                    for (final ch in changes)
                      Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
                        Text(
                          before == null || (ch.before != null && ch.after != null)
                              ? ch.id
                              : ch.before == null
                                  ? '${ch.id} · 새 항목'
                                  : '${ch.id} · 빠진 항목',
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                        ),
                        if (ch.before != null && ch.after != null) Text('이전: ${ch.before}', style: line.copyWith(color: C.muted, decoration: TextDecoration.lineThrough)),
                        if (ch.after != null) Text(ch.before != null ? '지금: ${ch.after}' : ch.after!, style: line),
                        if (ch.after == null) Text(ch.before!, style: line.copyWith(color: C.muted)),
                      ]),
                  ]),
                ),
              ),
              const Text('확인하면 명령이 다시 바뀌기 전까지 묻지 않아요. [취소]하면 이번 실행만 하지 않고, 받은 코드는 그대로 둬요.', style: muted),
              Row(mainAxisAlignment: MainAxisAlignment.end, spacing: 8, children: [
                // 기본(Enter) 포커스는 [취소]. 모르는 명령을 실수로 실행하지 않게 한다.
                OutlinedButton(autofocus: true, onPressed: () => closeDialog(c, false), child: const Text('취소')),
                FilledButton(onPressed: () => closeDialog(c, true), child: const Text('확인하고 실행')),
              ]),
            ],
          ),
        ),
      ) ??
      false;
}

String _date(DateTime t) => '${t.month}/${t.day} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

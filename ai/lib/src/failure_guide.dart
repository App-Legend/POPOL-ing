import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import 'redact.dart';

/// 실패 안내 카드의 조치(기획서 §8). 지금 계약으로 바로 할 수 있는 것만 버튼으로 둔다.
///
/// 설치하기·예시 파일 복사(C, FR-07)·더 기다리기·로그 저장(A)은 계약이 생기면 더한다.
/// 그 전에는 "이렇게 해 보세요"에 글로 안내한다(눌러도 아무 일 없는 버튼을 두지 않으려고).
enum GuideAction {
  /// 포트를 쓰는 내 다른 항목을 멈추고 이 항목을 시작한다. 확인 창을 거친다.
  stopOwnerAndStart,

  /// 포트를 쓰는 외부 프로그램을 끄고 이 항목을 시작한다. 확인 창을 거친다(PID 를 알 때만).
  endOwnerAndStart,

  /// 포트를 쓰는 내 다른 항목의 프로젝트 화면으로 간다.
  openOwner,

  /// 이 항목만 다시 시작한다.
  start,

  /// 이 항목만 끈다.
  stop,

  /// 같은 프로젝트 화면의 환경 점검 탭(`env`)을 연다. 도구 설치·예시 파일 복사는 그 탭(C)에 있다.
  openEnvTab,

  /// Docker 항목의 이미지를 다시 만든 뒤 시작한다(`up -d --build`, #180). 다시 만들 곳([FailureGuideCard.rebuild])이 있을 때만.
  rebuild,
}

/// 실패 안내 한 장: 무슨 일 / 근거 / 이렇게 해 보세요 / 조치 버튼.
class FailureGuide {
  const FailureGuide({required this.what, required this.evidence, required this.tryThis, this.actions = const []});

  final String what;

  /// 필요한 도구·포트 주인·로그 줄 같은 근거. 비밀값은 가린 뒤다.
  final List<String> evidence;
  final String tryThis;

  /// 조치와 버튼 이름. 버튼 이름은 기획서 §8 그대로.
  final List<(GuideAction, String)> actions;
}

/// 실행기가 알려 준 원인([ItemResult.cause], 있어야 한다)으로 실패 안내를 만든다.
/// AI 없이 규칙으로만 만든다(API 키가 없어도 보인다).
FailureGuide failureGuide(ItemResult result) {
  final cause = result.cause!;
  final id = result.item.serviceId;
  // 계약상 이미 가린 줄이지만, 화면에 평문으로 남지 않게 한 번 더 가린다.
  final logs = [for (final line in cause.evidence) redactSecrets(line).text];
  String code(int? exitCode) => exitCode == null ? '' : ' (종료 코드 $exitCode)';
  return switch (cause) {
    // #278: flutter run 은 기기가 여럿이면 어느 것으로 켤지 몰라 끝난다. 명령에 -d 와 기기 이름이 있어야 한다.
    CommandFailed() when logs.any(_moreThanOneDevice.hasMatch) => FailureGuide(
        what: '실행할 기기가 여러 개라 $id 항목을 어느 기기로 켤지 몰라서 끝났어요.',
        evidence: logs,
        tryThis: '설정 탭에서 명령 뒤에 -d 와 기기 이름(예: ${_deviceIds(logs)})을 한 칸씩 띄워 더한 뒤 [다시 켜기]를 눌러 주세요.',
        actions: const [(GuideAction.start, '다시 켜기')],
      ),
    // 명령이 아니라 시작 단계(예: Docker 포트 충돌)에서 실패해 이유 문장만 있을 때는 그 문장을 그대로 보인다. "명령이 끝났어요"는 틀린 진단이다.
    CommandFailed(exitCode: null) when logs.isEmpty && result.reason != null => FailureGuide(
        what: '$id · ${result.reason}',
        evidence: const [],
        tryThis: '위 안내대로 고친 뒤 [다시 켜기]를 눌러 주세요.',
        actions: const [(GuideAction.start, '다시 켜기')],
      ),
    CommandFailed(:final exitCode) => FailureGuide(
        what: '$id 명령이 준비되기 전에 끝났어요${code(exitCode)}.',
        evidence: logs,
        tryThis: '로그 마지막 줄에서 원인을 보고, 설정 탭에서 명령과 폴더가 맞는지 확인해 주세요. 고친 뒤 [다시 켜기]를 눌러 주세요.',
        actions: const [(GuideAction.start, '다시 켜기')],
      ),
    ToolMissing(:final tool) => FailureGuide(
        what: '$tool 명령을 찾지 못해 $id 항목을 시작하지 못했어요.',
        evidence: ['필요한 도구: $tool', ...logs],
        tryThis: '필요한 도구($tool)를 설치해 주세요. 이미 설치했다면 터미널에서 $tool 명령이 실행되는지 확인해 주세요. 필요한 버전은 환경 점검 탭에서 볼 수 있어요.',
        actions: const [(GuideAction.openEnvTab, '환경 점검 탭 열기')],
      ),
    EnvFileMissing(:final path) => FailureGuide(
        what: '$path 파일이 없어 $id 항목을 시작하지 못했어요.',
        evidence: ['필요한 파일: $path', ...logs],
        tryThis: '환경 점검 탭의 [예시 파일 복사해서 만들기]로 예시 파일(.env.example 등)을 복사해 $path 를 만들고, 값은 팀원에게 따로 받아 채워 주세요.',
        actions: const [(GuideAction.openEnvTab, '환경 점검 탭 열기')],
      ),
    PortBusy(:final usage, owner: final mine?) => FailureGuide(
        what: '${usage.port} 포트를 ${mine.projectId} / ${mine.serviceId} 항목이 쓰고 있어서 $id 항목을 시작하지 않았어요.',
        evidence: ['포트 주인: ${mine.projectId} / ${mine.serviceId} (포폴링이 띄운 항목)', ...logs],
        tryThis: '그 항목을 멈추고 $id 항목을 시작하거나, 그 프로젝트로 가서 직접 정리해 주세요.',
        actions: [
          (GuideAction.stopOwnerAndStart, '${mine.projectId} / ${mine.serviceId} 중지하고 $id 시작'),
          (GuideAction.openOwner, '${mine.projectId}으로 이동'),
        ],
      ),
    PortBusy(:final usage) => FailureGuide(
        what: '${usage.port} 포트를 다른 프로그램이 쓰고 있어서 $id 항목을 시작하지 않았어요.',
        evidence: [
          '포트 주인: ${[usage.processName ?? '알 수 없는 프로그램', if (usage.pid != null) '(PID ${usage.pid})'].join(' ')}, 포폴링이 띄우지 않은 프로그램',
          ...logs,
        ],
        // 포폴링이 띄우지 않은 프로그램은 사용자가 확인 창에서 동의할 때만 끈다(FR-06). PID 를 모르면 끌 수 없다.
        tryThis: usage.pid == null
            ? '포폴링이 띄운 프로그램이 아니고 누군지 알 수 없어 끌 수 없어요. 그 프로그램을 직접 끄거나 popoling.yaml 에서 포트를 바꾼 뒤 [다시 시도]를 눌러 주세요.'
            : '포폴링이 띄운 프로그램이 아니에요. 확인 창을 거쳐 그 프로그램을 끄고 시작하거나, 직접 끄거나 popoling.yaml 에서 포트를 바꾼 뒤 [다시 시도]를 눌러 주세요.',
        actions: [
          if (usage.pid != null) (GuideAction.endOwnerAndStart, '${portOwnerName(usage)} 종료하고 $id 시작'),
          (GuideAction.start, '다시 시도'),
        ],
      ),
    ReadyTimeout(:final timeout) => FailureGuide(
        what: '$id 항목이 ${timeout.inSeconds}초 안에 준비되지 않았어요. 프로그램은 아직 켜져 있어요.',
        evidence: logs,
        tryThis: '로그를 보고 아직 시작 중인지 확인해 주세요. 원래 오래 걸린다면 설정 탭 실행 항목의 고급 설정에서 준비 대기 시간을 늘려 주세요.',
        actions: const [(GuideAction.stop, '끄기')],
      ),
    Crashed(:final exitCode) => FailureGuide(
        what: '$id 항목이 실행 중에 멈췄어요${code(exitCode)}.',
        evidence: logs,
        tryThis: '로그 마지막 줄에서 원인을 확인한 뒤 다시 켜 주세요.',
        actions: const [(GuideAction.start, '다시 켜기')],
      ),
    // 기획서 v1.8 §8(#180). Docker 항목은 도구가 이미지 안에 있어 로컬 도구 설치 안내를 하지 않는다.
    // [로그 보기]는 두지 않는다. 빌드가 깨지면 컨테이너가 없어 로그 칸이 비고, 오류 줄은 근거에 이미 보여서.
    ImageBuildFailed() => FailureGuide(
        what: '$id 이미지를 만들지 못했어요.',
        evidence: logs.isEmpty ? const [] : ['빌드 로그 오류 줄:', ...logs],
        tryThis: logs.isEmpty
            ? '빌드 오류 줄을 찾지 못했어요. Dockerfile 과 코드를 확인해 고친 뒤 [다시 빌드하고 시작]을 눌러 주세요. 로그 칸에 남은 줄이 있으면 함께 봐 주세요.'
            : '오류 줄을 보고 Dockerfile 이나 코드를 고친 뒤 [다시 빌드하고 시작]을 눌러 주세요. 이미지를 새로 만들어 시작해요.',
        actions: const [(GuideAction.rebuild, '다시 빌드하고 시작')],
      ),
    ImagePullFailed() => FailureGuide(
        what: '$id 이미지를 받지 못했어요.',
        evidence: logs,
        tryThis: '인터넷 연결이나 이미지 이름을 확인해 주세요. 이미지 이름은 docker-compose.yml 의 image: 줄에 있어요. 확인한 뒤 [다시 시작]을 눌러 주세요.',
        actions: const [(GuideAction.start, '다시 시작')],
      ),
  };
}

/// `flutter run` 이 연결된 기기가 여러 개라 끝났을 때 찍는 줄(#278).
final _moreThanOneDevice = RegExp('More than one device connected');

/// 근거의 `flutter devices` 목록 줄(`이름 • 기기 이름 • 종류 • 설명`)에서 기기 이름을 많아야 셋. 없으면 흔한 예.
String _deviceIds(List<String> lines) {
  final ids = [
    for (final line in lines)
      if (RegExp(r'^.+?\s•\s(\S+)\s+•').firstMatch(line) case final m?) m.group(1)!,
  ];
  return ids.isEmpty ? 'chrome, windows' : ids.take(3).join(', ');
}

/// 실패 안내 카드(#89, 기획서 §8). 로그 탭의 "○○이 실패한 이유" 칸에서 AI 원인 분석보다 먼저 보인다.
class FailureGuideCard extends StatefulWidget {
  const FailureGuideCard({super.key, required this.item, required this.runner, this.ports, this.rebuild});

  /// 실패한 항목. [ItemResult.cause] 가 없으면 [ItemResult.reason] 한 줄만 보인다.
  final ItemResult item;
  final Orchestrator runner;

  /// 외부 프로그램을 끄는 곳. 없으면 [종료하고 시작] 버튼을 숨긴다.
  final PortProbe? ports;

  /// Docker 항목의 이미지를 다시 만든 뒤 시작한다(실행기의 [다시 빌드하고 시작], #180). 없으면 그 버튼을 숨긴다.
  final Future<ItemResult> Function(ItemRef item)? rebuild;

  @override
  State<FailureGuideCard> createState() => _FailureGuideCardState();
}

class _FailureGuideCardState extends State<FailureGuideCard> {
  GuideAction? _busy;

  Future<void> _run(GuideAction action) async {
    final item = widget.item.item;
    final owner = switch (widget.item.cause) {
      PortBusy(:final owner?) => owner,
      _ => null,
    };
    if (action == GuideAction.openEnvTab) {
      ProjectTabOpener.maybeOf(context)?.open('env');
      return;
    }
    if (action == GuideAction.openOwner) {
      await Navigator.pushNamed(context, '/dashboard', arguments: owner!.projectId);
      return;
    }
    // 다른 프로젝트 항목은 확인 창(기본 [취소])을 거친다. 포트 번호만으로 멈추지 않고 실행기가 알려 준 내 항목만 멈춘다.
    if (action == GuideAction.stopOwnerAndStart && !await confirmStopOther(context, project: owner!.projectId, service: owner.serviceId)) return;
    // 외부 프로그램은 확인 창(기본 [취소])을 거쳐 끄고, 포트가 비었을 때만 시작한다.
    if (action == GuideAction.endOwnerAndStart) {
      final usage = (widget.item.cause! as PortBusy).usage;
      if (!mounted || !await endPortOwner(context, widget.ports!, usage)) return;
    }
    if (!mounted) return;
    setState(() => _busy = action);
    final messenger = ScaffoldMessenger.maybeOf(context);
    String? problem;
    try {
      final result = switch (action) {
        GuideAction.stopOwnerAndStart => await widget.runner.stop(owner!).then((r) => r.outcome == ItemOutcome.ok ? widget.runner.start(item) : Future.value(r)),
        GuideAction.start || GuideAction.endOwnerAndStart => await widget.runner.start(item),
        GuideAction.stop => await widget.runner.stop(item),
        GuideAction.rebuild => await widget.rebuild!(item),
        GuideAction.openOwner || GuideAction.openEnvTab => throw StateError('위에서 처리'),
      };
      if (result.outcome != ItemOutcome.ok) problem = result.reason ?? '${result.item.serviceId} 항목을 처리하지 못했어요.';
    } on PopolingException catch (e) {
      problem = e.message;
    } catch (_) {
      problem = '처리하지 못했어요.';
    }
    if (!mounted) return;
    setState(() => _busy = null);
    if (problem != null) messenger?.showSnackBar(SnackBar(content: Text(problem)));
  }

  @override
  Widget build(BuildContext context) {
    const label = TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: C.text2);
    const body = TextStyle(fontSize: 14, height: 1.6, color: C.text);
    final cause = widget.item.cause;
    if (cause == null) {
      final reason = widget.item.reason;
      return reason == null ? const SizedBox.shrink() : Text(reason, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: C.text));
    }
    final guide = failureGuide(widget.item);
    // 끌 곳(ports)이나 탭을 열 곳이 없으면 그 버튼은 두지 않는다.
    final canOpenTab = ProjectTabOpener.maybeOf(context) != null;
    final actions = [
      for (final a in guide.actions)
        if ((a.$1 != GuideAction.endOwnerAndStart || widget.ports != null) &&
            (a.$1 != GuideAction.openEnvTab || canOpenTab) &&
            (a.$1 != GuideAction.rebuild || widget.rebuild != null))
          a,
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [
      Text(guide.what, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: C.text)),
      if (guide.evidence.isNotEmpty) ...[
        const Text('근거', style: label),
        for (final line in guide.evidence) Text(line, style: mono.copyWith(fontSize: 12, color: C.text2)),
      ],
      const Text('이렇게 해 보세요', style: label),
      Text(guide.tryThis, style: body),
      if (actions.isNotEmpty)
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (i, (action, text)) in actions.indexed)
            Btn(
              _busy == action ? '처리하는 중…' : text,
              primary: i == 0,
              onPressed: _busy != null ? null : () => _run(action),
            ),
        ]),
    ]);
  }
}

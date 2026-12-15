import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import 'api_key_dialog.dart';
import 'api_key_store.dart';
import 'messages.dart';

/// 화면에 보여 줄 키. 끝 4자리만 남긴다. 8자 이하로 짧으면 4자리도 많이 드러나서 모두 가린다.
String maskedApiKey(String key) => key.length <= 8 ? '••••••••' : '••••••••${key.substring(key.length - 4)}';

enum _KeyStatus { loading, missing, present, unreadable }

/// 연결 다시 확인(새로고침)의 진행. 키를 새로 읽거나 바꾸면 [unknown] 으로 돌아간다.
enum _Connection { unknown, checking, connected, failed }

/// API 키 상태 한 줄: 상태 칩, 모델·가린 키(끝 4자리), [연결 다시 확인], [키 입력]·[키 바꾸기].
///
/// 키 전체는 화면 상태에 두지 않고 가린 글만 둔다. [연결 다시 확인]은 저장된 키를 다시 읽고,
/// [checkKey] 가 있으면 그 키로 Google 에 연결되는지 본다(내용은 보내지 않는다, #302).
class ApiKeyStatus extends StatefulWidget {
  const ApiKeyStatus({super.key, required this.keys, required this.client, this.checkKey, this.onChanged, this.alignEnd = false});

  final ApiKeyStore keys;
  final LlmClient client;
  final ApiKeyCheck? checkKey;

  /// 키를 저장하거나 지웠을 때. 같은 화면의 다른 부분이 키 상태를 다시 읽게 한다.
  final VoidCallback? onChanged;

  /// 주어진 폭을 다 쓰고 오른쪽 끝에 붙인다(AI 검사 화면 머리). 줄이 바뀌어도 [키 바꾸기]는 오른쪽 끝에 있다.
  final bool alignEnd;

  @override
  State<ApiKeyStatus> createState() => _ApiKeyStatusState();
}

class _ApiKeyStatusState extends State<ApiKeyStatus> {
  _KeyStatus _status = _KeyStatus.loading;
  String? _masked;
  _Connection _connection = _Connection.unknown;
  LlmFailure? _failure;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _KeyStatus status;
    String? masked;
    try {
      final key = await widget.keys.read();
      status = key == null ? _KeyStatus.missing : _KeyStatus.present;
      masked = key == null ? null : maskedApiKey(key);
    } catch (_) {
      status = _KeyStatus.unreadable; // OS 보안 저장소를 못 읽음(잠김 등)
    }
    if (mounted) {
      setState(() {
        _status = status;
        _masked = masked;
        _connection = _Connection.unknown;
        _failure = null;
      });
    }
  }

  /// [연결 다시 확인]: 저장소에서 키를 다시 읽고, 키가 있고 확인 함수가 있으면 연결되는지 본다.
  Future<void> _refresh() async {
    await _load();
    final check = widget.checkKey;
    if (!mounted || check == null || _status != _KeyStatus.present) return;
    setState(() => _connection = _Connection.checking);
    LlmFailure? failure;
    try {
      final key = await widget.keys.read();
      if (key == null) {
        if (mounted) await _load();
        return;
      }
      await check(key);
    } on LlmException catch (e) {
      failure = e.failure;
    } catch (_) {
      failure = LlmFailure.network; // 확인 중 알 수 없는 문제. 연결이 안 된 것으로 알린다
    }
    if (!mounted) return;
    setState(() {
      _connection = failure == null ? _Connection.connected : _Connection.failed;
      _failure = failure;
    });
  }

  Future<void> _openDialog() async {
    final messenger = ScaffoldMessenger.of(context);
    ApiKeyChange? change;
    try {
      change = await showApiKeyDialog(context, widget.keys, check: widget.checkKey);
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('보안 저장소를 쓰지 못해 키 입력 창을 열지 못했어요.')));
      return;
    }
    if (change == null) return;
    await _load();
    widget.onChanged?.call();
    messenger.showSnackBar(SnackBar(
      content: Text(switch (change) {
        ApiKeyChange.saved => 'API 키를 저장했어요.',
        ApiKeyChange.deleted => 'API 키를 지웠어요. AI 분석을 하려면 다시 넣어 주세요.',
      }),
    ));
  }

  /// 휴지통: 확인을 한 번 받고 키를 지운다. 취소하면 아무것도 바꾸지 않는다.
  Future<void> _confirmDelete() async {
    final messenger = ScaffoldMessenger.of(context);
    final ok = await showDialog<bool>(
          context: context,
          builder: (c) => Dialog(
            child: DialogBody('저장된 API 키를 지울까요?', [
              const Text('이 컴퓨터의 보안 저장소에서 키를 지워요. 키를 다시 넣기 전까지 AI 분석을 쓸 수 없어요.', style: TextStyle(fontSize: 14, color: C.text2, height: 1.6)),
              Row(mainAxisAlignment: MainAxisAlignment.end, spacing: 8, children: [
                // 기본(Enter) 포커스는 [취소]. 키를 실수로 지우지 않게 한다.
                OutlinedButton(autofocus: true, onPressed: () => closeDialog(c, false), child: const Text('취소')),
                FilledButton(onPressed: () => closeDialog(c, true), child: const Text('키 지우기')),
              ]),
            ]),
          ),
        ) ??
        false;
    if (!ok || !mounted) return;
    try {
      await widget.keys.delete();
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('키를 지우지 못했어요. 이 컴퓨터의 보안 저장소를 쓸 수 없어요.')));
      return;
    }
    await _load();
    widget.onChanged?.call();
    messenger.showSnackBar(const SnackBar(content: Text('API 키를 지웠어요. AI 분석을 하려면 다시 넣어 주세요.')));
  }

  @override
  Widget build(BuildContext context) {
    final model = '키 $_masked';
    final (label, tone, description) = switch ((_status, _connection)) {
      (_KeyStatus.loading, _) => ('키 확인 중', C.idle, ''),
      (_KeyStatus.present, _Connection.checking) => ('연결 확인 중', C.idle, model),
      (_KeyStatus.present, _Connection.connected) => ('API 키 연결됨', C.ok, model),
      (_KeyStatus.present, _Connection.failed) => ('API 키 연결 안 됨', C.bad, llmErrorText(_failure ?? LlmFailure.network).title),
      (_KeyStatus.present, _) => ('API 키 입력됨', C.ok, model),
      (_KeyStatus.missing, _) => ('API 키 필요', C.idle, ''),
      (_KeyStatus.unreadable, _) => ('키를 읽지 못함', C.bad, '이 컴퓨터의 보안 저장소에서 API 키를 읽지 못했어요.'),
    };
    final hasKey = _status == _KeyStatus.present;
    final busy = _status == _KeyStatus.loading || _connection == _Connection.checking;
    final wrap = Wrap(
      alignment: widget.alignEnd ? WrapAlignment.end : WrapAlignment.start,
      spacing: 10,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        StatusChip(label, tone),
        if (description.isNotEmpty)
          Text(description, style: hasKey && _connection != _Connection.failed ? mono.copyWith(fontSize: 13, color: C.text2) : const TextStyle(fontSize: 13, color: C.text2)),
        SizedBox(
          width: 28,
          height: 28,
          child: IconButton(padding: EdgeInsets.zero, tooltip: '연결 다시 확인', onPressed: busy ? null : _refresh, icon: const Icon(Icons.refresh, size: 18, color: C.muted)),
        ),
        if (hasKey)
          SizedBox(
            width: 28,
            height: 28,
            child: IconButton(padding: EdgeInsets.zero, tooltip: '키 지우기', onPressed: busy ? null : _confirmDelete, icon: const Icon(Icons.delete_outline, size: 18, color: C.muted)),
          ),
        Btn(hasKey ? '키 바꾸기' : '키 입력', small: true, primary: !hasKey, onPressed: _status == _KeyStatus.loading ? null : _openDialog),
      ],
    );
    return widget.alignEnd ? SizedBox(width: double.infinity, child: wrap) : wrap;
  }
}

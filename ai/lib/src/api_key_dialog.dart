import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/models.dart';
import 'package:popoling_core/ui.dart';

import 'api_key_store.dart';
import 'messages.dart';

/// 키 입력 창에서 한 일.
enum ApiKeyChange { saved, deleted }

/// 키로 연결되는지 확인한다. 되면 끝나고, 안 되면 [LlmException]. 예: `GeminiLlmClient.checkKey`.
typedef ApiKeyCheck = Future<void> Function(String key);

/// 키를 만드는 Google AI Studio 페이지.
final apiKeyPage = Uri.parse('https://aistudio.google.com/apikey');

/// 브라우저로 주소를 연다. `app/` 이 `register` 로 넣어 준다. null 이면 [키 발급 사이트 열기] 대신 주소만 보인다.
Future<void> Function(Uri url)? openApiKeyPage;

/// API 키 입력 창. 취소하면 null. [resume] 이면 버튼이 [나중에]·[저장하고 계속]이다(기획서 §9).
Future<ApiKeyChange?> showApiKeyDialog(BuildContext context, ApiKeyStore store, {ApiKeyCheck? check, bool resume = false}) async {
  final hasKey = await store.read() != null;
  if (!context.mounted) {
    return null;
  }
  return showDialog<ApiKeyChange>(
    context: context,
    builder: (_) => Dialog(child: ApiKeyDialog(store: store, hasKey: hasKey, check: check, resume: resume && !hasKey)),
  );
}

/// API 키 입력 창. 입력한 키는 가려서 보이고, 이 컴퓨터의 보안 저장소에만 둔다.
class ApiKeyDialog extends StatefulWidget {
  const ApiKeyDialog({super.key, required this.store, required this.hasKey, this.check, this.resume = false});

  final ApiKeyStore store;

  /// 이미 저장된 키가 있는지. 있으면 제목이 [키 바꾸기]가 된다.
  final bool hasKey;

  /// [연결 확인]에 쓴다. null 이면 버튼이 없다.
  final ApiKeyCheck? check;

  /// 저장하면 하려던 분석을 이어서 한다. 버튼이 [나중에]·[저장하고 계속]이 된다.
  final bool resume;

  @override
  State<ApiKeyDialog> createState() => _ApiKeyDialogState();
}

/// [연결 확인] 결과 한 줄.
sealed class _CheckResult {}

class _Connected implements _CheckResult {}

class _NotConnected implements _CheckResult {
  _NotConnected(this.failure);

  final LlmFailure failure;
}

class _ApiKeyDialogState extends State<ApiKeyDialog> {
  final _field = TextEditingController();
  String? _error;
  bool _busy = false;
  bool _checking = false;
  _CheckResult? _check;

  Future<void> _connect(ApiKeyCheck check) async {
    final typed = _field.text.trim();
    if (typed.isEmpty) {
      setState(() {
        _check = null;
        _error = 'API 키를 넣어 주세요.';
      });
      return;
    }
    setState(() {
      _error = null;
      _check = null;
      _checking = true;
    });
    _CheckResult? result;
    try {
      await check(typed);
      result = _Connected();
    } on LlmException catch (e) {
      result = _NotConnected(e.failure);
    } catch (_) {
      result = _NotConnected(LlmFailure.network);
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _checking = false;
      // 확인하는 사이에 키를 고쳤으면 고치기 전 키의 결과라 보여 주지 않는다.
      if (_field.text.trim() == typed) {
        _check = result;
        _error = result == null ? 'API 키를 넣어 주세요.' : null;
      }
    });
  }

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final key = _field.text.trim();
    if (key.isEmpty) {
      setState(() => _error = 'API 키를 넣어 주세요.');
      return;
    }
    await _change(() => widget.store.write(key), ApiKeyChange.saved, '키를 저장하지 못했어요. 이 컴퓨터의 보안 저장소를 쓸 수 없어요.');
  }

  /// 저장소를 바꾸고 창을 닫는다. 실패하면 창에 [failure] 를 보이고 다시 누를 수 있게 둔다.
  Future<void> _change(Future<void> Function() action, ApiKeyChange done, String failure) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = failure;
        });
      }
      return;
    }
    if (mounted) {
      closeDialog(context, done);
    }
  }

  @override
  Widget build(BuildContext context) {
    const note = TextStyle(fontSize: 12.5, color: C.muted, height: 1.5);
    final check = widget.check;
    return DialogBody(widget.hasKey ? 'Gemini API 키 바꾸기' : 'AI 기능을 쓰려면 Gemini API 키가 필요해요', maxWidth: 480, [
      const Text(
        '키가 없어도 실행·종료·헬스체크는 그대로 쓸 수 있어요. 키는 Google AI Studio에서 무료로 만들 수 있어요.',
        style: TextStyle(fontSize: 14, color: C.text2, height: 1.6),
      ),
      if (openApiKeyPage case final open?)
        Row(spacing: 10, children: [
          const Expanded(child: Text('Google 계정으로 로그인해 새 API 키를 만든 뒤 복사해 오세요.', style: note)),
          Btn('키 발급 사이트 열기', key: const Key('open-key-page'), small: true, icon: Icons.open_in_new, onPressed: () => open(apiKeyPage)),
        ])
      else
        Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
          const Text('키 만드는 방법: 아래 주소를 브라우저에 붙여 넣고 Google 계정으로 로그인한 뒤, 새 API 키를 만들어 복사해 오세요.', style: note),
          SelectableText('$apiKeyPage', style: mono.copyWith(fontSize: 12.5, color: C.text2)),
        ]),
      TextField(
        key: const Key('api-key-field'),
        controller: _field,
        obscureText: true,
        autofocus: true,
        enableSuggestions: false,
        autocorrect: false,
        style: mono.copyWith(fontSize: 13),
        onSubmitted: (_) => _save(),
        onChanged: (_) {
          if (_check != null || _error != null) {
            setState(() {
              _check = null;
              _error = null;
            });
          }
        },
        decoration: InputDecoration(
          labelText: 'API 키',
          hintText: widget.hasKey ? '새 키를 넣으면 바꿔요' : 'Google AI Studio에서 만든 키를 붙여 넣어 주세요',
          errorText: _error,
          isDense: true,
          border: const OutlineInputBorder(),
        ),
      ),
      if (_check case final result?) _checkLine(result),
      const Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 6, children: [
        Icon(Icons.lock_outline, size: 15, color: C.muted),
        Expanded(child: Text('이 컴퓨터의 보안 저장소에만 저장하고, 화면과 로그에는 끝 4자리만 보여줘요. popoling.yaml에는 쓰지 않아요.', style: note)),
      ]),
      if (check != null) const Text('[연결 확인]은 이 키로 Google에 연결되는지만 봐요. 다른 내용은 보내지 않아요.', style: note),
      const Text('무료 등급 키는 사용량 제한이 있고, 보낸 내용이 Google 서비스 개선에 쓰일 수 있어요. 팀원도 각자 자기 키를 넣어 주세요.', style: note),
      Row(spacing: 8, children: [
        const Spacer(),
        if (check != null)
          _checking ? const Btn('확인하는 중…', onPressed: null) : Btn('연결 확인', onPressed: _busy ? null : () => _connect(check)),
        Btn(widget.resume ? '나중에' : '취소', onPressed: _busy ? null : () => closeDialog(context)),
        Btn(widget.resume ? '저장하고 계속' : '저장', primary: true, onPressed: _busy ? null : _save),
      ]),
    ]);
  }

  /// [연결 확인] 결과. 실패하면 오류 안내 4종의 제목과 설명을 그대로 쓴다.
  Widget _checkLine(_CheckResult result) {
    final (icon, color, title, body) = switch (result) {
      _Connected() => (Icons.check_circle_outline, C.ok.$2, null, '연결됐어요. [저장]을 누르면 이 키를 써요.'),
      _NotConnected(:final failure) => (Icons.error_outline, C.bad.$2, llmErrorText(failure).title, llmErrorText(failure).body),
    };
    const style = TextStyle(fontSize: 13, height: 1.5, color: C.text2);
    return Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 6, children: [
      Icon(icon, size: 16, color: color),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
          if (title != null) Text(title, style: style.copyWith(fontWeight: FontWeight.w700, color: C.text)),
          Text(body, style: style),
        ]),
      ),
    ]);
  }
}

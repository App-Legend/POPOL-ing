import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/models.dart';
import 'package:popoling_core/ui.dart';

/// 헬스체크 [검사할 주소 추가] 창(FR-10, #95). 고른 값을 [CheckConfig] 로 돌려준다. 저장은 부르는 쪽이 한다.
///
/// [fillName] 을 주면 그 이름의 '설정 필요' 검사에 주소를 채운다(이름은 바꿀 수 없다).
/// [takenNames] 는 이미 있는 검사 이름이다. 같은 이름으로 새로 추가할 수 없다.
Future<CheckConfig?> showAddCheckDialog(BuildContext context, {String? fillName, Set<String> takenNames = const {}}) =>
    showDialog<CheckConfig>(
      context: context,
      builder: (_) => Dialog(child: AddCheckForm(fillName: fillName, takenNames: takenNames)),
    );

class AddCheckForm extends StatefulWidget {
  const AddCheckForm({super.key, this.fillName, this.takenNames = const {}});

  final String? fillName;
  final Set<String> takenNames;

  @override
  State<AddCheckForm> createState() => _AddCheckFormState();
}

class _AddCheckFormState extends State<AddCheckForm> {
  late final _name = TextEditingController(text: widget.fillName ?? '');
  final _url = TextEditingController();
  final _port = TextEditingController();
  final _host = TextEditingController();
  final _status = TextEditingController();
  var _byUrl = true;
  String? _error;

  @override
  void dispose() {
    for (final c in [_name, _url, _port, _host, _status]) {
      c.dispose();
    }
    super.dispose();
  }

  /// 입력이 맞으면 [CheckConfig], 틀리면 [_error] 에 이유를 쓰고 null.
  CheckConfig? _validate() {
    final name = _name.text.trim();
    if (name.isEmpty) return _fail('검사 이름을 적어 주세요.');
    if (widget.fillName == null && widget.takenNames.contains(name)) return _fail('같은 이름의 검사가 이미 있어요.');
    if (_byUrl) {
      final url = _url.text.trim();
      final uri = Uri.tryParse(url);
      if (uri == null || !(uri.isScheme('http') || uri.isScheme('https')) || uri.host.isEmpty) {
        return _fail('주소는 http:// 나 https:// 로 시작해야 해요. 예: http://localhost:8080/health');
      }
      final statusText = _status.text.trim();
      int? status;
      if (statusText.isNotEmpty) {
        status = int.tryParse(statusText);
        if (status == null || status < 100 || status > 599) return _fail('기대 응답 코드는 100~599 사이 숫자예요. 비워 두면 200~399 를 통과로 봐요.');
      }
      return CheckConfig(name: name, url: url, expectStatus: status);
    }
    final port = int.tryParse(_port.text.trim());
    if (port == null || port < 1 || port > 65535) return _fail('포트는 1~65535 사이 숫자예요. 예: 3306');
    final host = _host.text.trim();
    return CheckConfig(name: name, port: port, host: host.isEmpty ? null : host);
  }

  CheckConfig? _fail(String message) {
    setState(() => _error = message);
    return null;
  }

  void _save() {
    final check = _validate();
    if (check != null) closeDialog(context, check);
  }

  Widget _input(String label, TextEditingController c, {String? hint, Key? key, bool enabled = true}) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          TextField(
            key: key,
            controller: c,
            enabled: enabled,
            style: const TextStyle(fontSize: 14),
            decoration: InputDecoration(isDense: true, border: const OutlineInputBorder(), hintText: hint),
            onSubmitted: (_) => _save(),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) => DialogBody(widget.fillName == null ? '검사할 주소 추가' : '${widget.fillName} 에 주소 넣기', [
        const Text('적은 주소는 이 프로젝트의 popoling.yaml checks 에 저장돼요. [다시 검사]를 누르면 이 주소가 응답하는지 확인해요.',
            style: TextStyle(fontSize: 13.5, color: C.muted, height: 1.5)),
        _input('검사 이름', _name, hint: '예: API 헬스', key: const ValueKey('check-name'), enabled: widget.fillName == null),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: true, label: Text('주소(HTTP)')),
            ButtonSegment(value: false, label: Text('포트만')),
          ],
          selected: {_byUrl},
          onSelectionChanged: (s) => setState(() {
            _byUrl = s.first;
            _error = null;
          }),
        ),
        if (_byUrl) ...[
          _input('주소', _url, hint: 'http://localhost:8080/health', key: const ValueKey('check-url')),
          _input('기대 응답 코드 (선택)', _status, hint: '비워 두면 200~399 를 통과로 봐요', key: const ValueKey('check-status')),
        ] else ...[
          _input('포트', _port, hint: '3306', key: const ValueKey('check-port')),
          _input('호스트 (선택)', _host, hint: '비워 두면 이 컴퓨터(localhost)', key: const ValueKey('check-host')),
        ],
        if (_error != null) Text(_error!, style: TextStyle(fontSize: 13.5, color: C.bad.$2)),
        Row(mainAxisAlignment: MainAxisAlignment.end, spacing: 8, children: [
          Btn('취소', onPressed: () => closeDialog(context)),
          Btn('저장', primary: true, onPressed: _save),
        ]),
      ]);
}

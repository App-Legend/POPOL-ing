import 'package:material_ui/material_ui.dart';
import '../contracts/check_suggester.dart';
import '../models/check_config.dart';
import '../models/check_suggestion.dart';
import '../models/probe.dart';
import '../models/project.dart';
import '../models/service_config.dart';
import 'choice_row.dart';
import 'theme.dart';
import 'widgets.dart';

/// 검사 추가 창 둘(입력 창, 감지 목록)의 너비. 높이는 내용만큼이다.
const checkDialogWidth = 520.0;

/// 헬스체크 [검사할 주소 추가] 창(FR-10, #95). 고른 값을 [CheckConfig] 로 돌려준다. 저장은 부르는 쪽이 한다.
///
/// [fillName] 을 주면 그 이름의 '설정 필요' 검사에 주소를 채운다(이름은 바꿀 수 없다).
/// [suggestedName] 은 새 검사 이름칸에 미리 적어 둘 이름이다(고칠 수 있다).
/// [takenNames] 는 이미 있는 검사 이름이다. 같은 이름으로 새로 추가할 수 없다.
/// [suggester]·[project]·[services] 를 주면 실행 항목을 골라 칸을 자동으로 채운다(#308).
Future<CheckConfig?> showAddCheckDialog(
  BuildContext context, {
  String? fillName,
  String? suggestedName,
  Set<String> takenNames = const {},
  Project? project,
  List<ServiceConfig> services = const [],
  CheckSuggester? suggester,
}) =>
    showDialog<CheckConfig>(
      context: context,
      builder: (_) => Dialog(
        child: AddCheckForm(
          fillName: fillName,
          suggestedName: suggestedName,
          takenNames: takenNames,
          project: project,
          services: services,
          suggester: suggester,
        ),
      ),
    );

class AddCheckForm extends StatefulWidget {
  const AddCheckForm({super.key, this.fillName, this.suggestedName, this.takenNames = const {}, this.project, this.services = const [], this.suggester});

  final Project? project;
  final List<ServiceConfig> services;
  final CheckSuggester? suggester;

  final String? fillName;
  final String? suggestedName;
  final Set<String> takenNames;

  @override
  State<AddCheckForm> createState() => _AddCheckFormState();
}

class _AddCheckFormState extends State<AddCheckForm> {
  late final _name = TextEditingController(text: widget.fillName ?? widget.suggestedName ?? '');
  final _url = TextEditingController();
  final _port = TextEditingController();
  final _host = TextEditingController();
  final _status = TextEditingController();
  var _byUrl = true;
  String? _error;

  /// 고른 실행 항목. 아직 안 골랐으면 null.
  String? _service;

  /// 자동으로 채운 뒤 손대지 않은 칸.
  final _filled = <TextEditingController>{};
  CheckSuggestion? _suggestion;
  var _option = 0;
  var _finding = false;
  var _probing = false;
  ProbeResult? _probe;

  /// 항목이나 값을 바꿀 때마다 올린다. 그 전에 보낸 요청의 늦은 답은 버린다.
  var _seq = 0;

  bool get _auto => widget.suggester != null && widget.project != null && widget.services.isNotEmpty;

  /// 값이 바뀌었으니 지난 확인 결과는 맞지 않는다.
  void _stale() {
    _seq++;
    _finding = false;
    _probing = false;
    _probe = null;
    _error = null;
  }

  Future<void> _pick(ServiceConfig service) async {
    setState(() {
      _stale();
      _service = service.id;
      _suggestion = null;
      _finding = true;
      // 앞 항목의 값이 남아 보이지 않게 비운다.
      _filled.clear();
      _name.text = widget.fillName ?? '';
      for (final c in [_url, _port, _host, _status]) {
        c.clear();
      }
    });
    final seq = _seq;
    CheckSuggestion found;
    try {
      found = await widget.suggester!.suggest(widget.project!, service);
    } catch (_) {
      found = CheckSuggestion(name: '${service.id} 헬스', note: '자동으로 채우지 못했어요.');
    }
    if (!mounted || seq != _seq) return;
    setState(() {
      _finding = false;
      _suggestion = found;
      if (widget.fillName == null) {
        _name.text = _freeName(found.name);
        _filled.add(_name);
      }
    });
    _apply(0);
  }

  String _freeName(String name) {
    var free = name;
    for (var n = 2; widget.takenNames.contains(free); n++) {
      free = '$name $n';
    }
    return free;
  }

  /// 제안한 후보 [index] 를 칸에 넣고 한 번 확인해 본다.
  Future<void> _apply(int index) async {
    final options = _suggestion!.options;
    final check = options.isEmpty ? null : options[index];
    setState(() {
      _stale();
      _option = index;
      _byUrl = check == null ? !_suggestion!.portOnly : check.port == null;
      _url.text = check?.url ?? '';
      _port.text = check?.port?.toString() ?? '';
      _host.text = check?.host ?? '';
      _status.text = check?.expectStatus?.toString() ?? '';
      _filled.removeAll([_url, _port]);
      if (check != null) _filled.add(_byUrl ? _url : _port);
      _probing = check != null;
    });
    if (check == null) return;
    final seq = _seq;
    ProbeResult? result;
    try {
      result = await widget.suggester!.tryOnce(check);
    } catch (_) {} // 확인을 못 해도 저장은 할 수 있다
    if (!mounted || seq != _seq) return;
    setState(() {
      _probing = false;
      _probe = result;
    });
  }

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

  /// 주소가 이 컴퓨터 밖이면 그 서버 이름. 아직 주소 모양이 아니거나 이 컴퓨터면 null.
  static String? _remoteHost(String text) {
    final uri = Uri.tryParse(text.trim());
    if (uri == null || !(uri.isScheme('http') || uri.isScheme('https')) || uri.host.isEmpty) return null;
    final h = uri.host;
    return h == 'localhost' || h == '127.0.0.1' || h == '::1' || h == '0.0.0.0' ? null : h;
  }

  static const _hint = TextStyle(fontSize: 12, color: C.muted, height: 1.5);
  static const _labelStyle = TextStyle(fontSize: 13, fontWeight: FontWeight.w600);

  static OutlineInputBorder _border(Color color) => OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: color));

  static InputDecoration _decoration([String? hint]) => InputDecoration(
        isDense: true,
        filled: true,
        fillColor: C.surface,
        hintText: hint,
        hintStyle: const TextStyle(fontSize: 14, color: C.muted),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        border: _border(C.borderStrong),
        enabledBorder: _border(C.borderStrong),
        disabledBorder: _border(C.border),
        focusedBorder: _border(C.primary),
      );

  Widget _labeled(String label, Widget child, {bool filled = false, Widget? info, List<Widget> below = const []}) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          Row(spacing: 8, children: [
            Text(label, style: _labelStyle),
            ?info,
            if (filled) Text('자동으로 채웠어요', style: TextStyle(fontSize: 12, color: C.remote.$2)),
          ]),
          child,
          ...below,
        ],
      );

  Widget _input(String label, TextEditingController c, {String? hint, Key? key, bool enabled = true, bool code = false, Widget? info, List<Widget> below = const []}) =>
      _labeled(
        label,
        TextField(
          key: key,
          controller: c,
          enabled: enabled,
          style: code ? mono.copyWith(fontSize: 13) : const TextStyle(fontSize: 14),
          decoration: _decoration(hint),
          onChanged: (_) => setState(() {
            _filled.remove(c);
            // 이름만 고치면 확인 결과는 그대로 맞다. 단, 찾는 중에 고쳤으면 늦은 제안이 덮어쓰지 않게 버린다.
            if (c != _name || _finding) _stale();
          }),
          onSubmitted: (_) => _save(),
        ),
        filled: _filled.contains(c),
        info: info,
        below: below,
      );

  /// 누르면 바로 아래에 목록이 열리는 선택 상자. 목록 줄은 감지 목록과 같은 모양([ChoiceRow])이다.
  Widget _select<T>({required Key key, required T? value, required List<T> items, required String Function(T) label, required TextStyle style, required ValueChanged<T> onPick}) =>
      LayoutBuilder(builder: (context, box) {
        return MenuAnchor(
          crossAxisUnconstrained: false,
          alignmentOffset: const Offset(0, 4),
          style: MenuStyle(
            backgroundColor: const WidgetStatePropertyAll(C.surface),
            surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
            padding: const WidgetStatePropertyAll(EdgeInsets.zero),
            minimumSize: WidgetStatePropertyAll(Size(box.maxWidth, 0)),
            maximumSize: WidgetStatePropertyAll(Size(box.maxWidth, 280)),
            shape: WidgetStatePropertyAll(RoundedRectangleBorder(side: const BorderSide(color: C.border), borderRadius: BorderRadius.circular(10))),
          ),
          menuChildren: [
            for (final (i, item) in items.indexed) ...[
              if (i > 0) const Divider(height: 1, color: C.divider),
              Builder(
                builder: (context) => SizedBox(
                  width: box.maxWidth,
                  child: ChoiceRow(
                    selected: item == value,
                    onTap: () {
                      MenuController.maybeOf(context)?.close();
                      onPick(item);
                    },
                    child: Text(label(item), style: style),
                  ),
                ),
              ),
            ],
          ],
          builder: (context, menu, _) => InkWell(
            key: key,
            borderRadius: BorderRadius.circular(8),
            onTap: () => menu.isOpen ? menu.close() : menu.open(),
            child: InputDecorator(
              decoration: _decoration(),
              child: Row(spacing: 8, children: [
                Expanded(
                  child: Text(value == null ? '' : label(value), overflow: TextOverflow.ellipsis, style: style),
                ),
                const Icon(Icons.arrow_drop_down, size: 20, color: C.muted),
              ]),
            ),
          ),
        );
      });

  /// 실행 항목 선택. 고르면 아래 칸을 채운다.
  Widget _servicePicker() => _labeled(
        '실행 항목',
        _select<String>(
          key: const ValueKey('check-service'),
          value: _service,
          items: [for (final s in widget.services) s.id],
          label: (id) => id,
          style: const TextStyle(fontSize: 14, color: C.text),
          onPick: (id) => _pick(widget.services.firstWhere((s) => s.id == id)),
        ),
        below: [if (_finding) const Text('찾는 중…', style: _hint)],
      );

  /// 한 번 확인한 결과. 상태는 점과 글자로 함께 보인다.
  Widget? _probeLine() {
    if (_probing) return const Text('확인 중…', style: _hint);
    final probe = _probe;
    if (probe == null) return null;
    final code = probe.statusCode;
    final text = probe.ok
        ? (code == null ? '연결됐어요' : '응답했어요 ($code)')
        : switch (code) {
            null => '연결이 안 돼요. 서비스가 꺼져 있는 것 같아요',
            404 => '404 응답이에요. 경로가 다른 것 같아요',
            _ => '응답은 왔지만 $code 이에요',
          };
    final color = probe.ok ? C.ok.$2 : C.warn.$2;
    return Row(spacing: 7, children: [
      Icon(Icons.circle, size: 8, color: color),
      Flexible(child: Text(text, style: TextStyle(fontSize: 13, color: color))),
    ]);
  }

  /// 값 칸(주소 또는 포트) 아래: 후보 목록, 다 못 채운 이유, 확인 결과.
  List<Widget> _belowValue() => [
        if (_suggestion case final found? when found.options.length > 1)
          _select<int>(
            key: const ValueKey('check-options'),
            value: _option,
            items: [for (var i = 0; i < found.options.length; i++) i],
            label: (i) => found.options[i].url ?? '${found.options[i].port}',
            style: mono.copyWith(fontSize: 13, color: C.text),
            onPick: _apply,
          ),
        if (_suggestion?.note case final note?) Text(note, style: _hint),
        ?_probeLine(),
      ];

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        child: DialogBody(widget.fillName == null ? '검사할 주소 추가' : '${widget.fillName} 에 주소 넣기', maxWidth: checkDialogWidth, [
          if (_auto) _servicePicker(),
          _input('검사 이름', _name, hint: '예: API 헬스', key: const ValueKey('check-name'), enabled: widget.fillName == null),
          Align(
            alignment: Alignment.centerLeft,
            child: SegmentedButton<bool>(
              showSelectedIcon: false,
              style: SegmentedButton.styleFrom(
                selectedBackgroundColor: C.primarySoft,
                selectedForegroundColor: C.remote.$2,
                side: const BorderSide(color: C.borderStrong),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                textStyle: const TextStyle(fontFamily: bodyFont, fontSize: 13, fontWeight: FontWeight.w600),
              ),
              segments: const [
                ButtonSegment(value: true, label: Text('주소(HTTP)')),
                ButtonSegment(value: false, label: Text('포트만')),
              ],
              selected: {_byUrl},
              onSelectionChanged: (s) => setState(() {
                _stale();
                _byUrl = s.first;
              }),
            ),
          ),
          if (_byUrl) ...[
            _input('주소', _url, hint: 'http://localhost:8080/health', key: const ValueKey('check-url'), code: true, info: const Tooltip(
              key: ValueKey('check-env-hint'),
              message: '토큰이 필요하면 주소에 직접 적지 말고 \${API_TOKEN} 처럼 이름으로 적어요.\n값은 프로젝트 폴더의 .env 에서 가져와요.',
              child: Icon(Icons.info_outline, size: 16, color: C.muted),
            ), below: [
              ..._belowValue(),
              if (_remoteHost(_url.text) case final host?)
                Text('검사하면 이 컴퓨터 밖의 서버($host)로 요청을 보내요.', key: const ValueKey('check-remote-note'), style: _hint),
            ]),
            _input('기대 응답 코드 (선택)', _status, hint: '비워 두면 200~399', key: const ValueKey('check-status')),
          ] else ...[
            _input('포트', _port, hint: '3306', key: const ValueKey('check-port'), code: true, below: _belowValue()),
            _input('호스트 (선택)', _host, hint: '비워 두면 이 컴퓨터', key: const ValueKey('check-host')),
          ],
          if (_error != null) Text(_error!, style: TextStyle(fontSize: 13.5, color: C.bad.$2)),
          Row(mainAxisAlignment: MainAxisAlignment.end, spacing: 8, children: [
            Btn('취소', onPressed: () => closeDialog(context)),
            Btn('저장', primary: true, onPressed: _finding ? null : _save),
          ]),
        ]),
      );
}

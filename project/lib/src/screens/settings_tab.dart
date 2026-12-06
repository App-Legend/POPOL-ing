import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';

import '../command_summary.dart';
import '../file_project_repository.dart';

/// 프로젝트 화면 설정 탭(목업 v2 6번, #92). 소개·메모·실행 항목·필요한 도구를 고치고 [저장]하면 popoling.yaml 에 쓴다.
///
/// 고치는 동안은 popoling.yaml 과 같은 모양의 Map([_draft])을 들고 있다가, 저장할 때 [ProjectConfig.fromMap] 으로
/// 읽어 형식을 검사한다. 화면에 칸이 없는 값(env, checks 등)도 Map 에 그대로 남아 저장 때 지워지지 않는다.
///
/// `.env` 파일은 이름만 보여 주고 내용은 읽지 않는다.
class SettingsTab extends StatefulWidget {
  const SettingsTab({super.key, required this.projectId, required this.projects, this.sync, this.structure, this.openFile, this.fileHistory});

  final String projectId;
  final ProjectRepository projects;

  /// 앱 밖에서 바뀐 popoling.yaml 알아채기(FR-13). 가짜 저장소처럼 파일이 없으면 null.
  final ConfigFileSync? sync;

  /// 맨 위에 끼울 "프로젝트 구조" 패널(FR-23). 없으면 숨긴다.
  final Widget Function(Project project)? structure;

  /// 설정 파일을 기본 프로그램으로 여는 함수. 열기 코드는 OS마다 달라 `runner/` 에 있어야 해서 밖에서 받는다.
  /// 없으면 [파일 열기] 버튼을 숨기고 경로 복사만 된다.
  final Future<void> Function(String path)? openFile;

  /// popoling.yaml 을 마지막으로 바꾼 커밋(#93). 없으면(데모 모드 등) 커밋을 보여 주지 않는다.
  final FileHistory? fileHistory;

  @override
  State<SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<SettingsTab> {
  Project? _project;
  String? _error;
  int? _open;

  /// 고치는 중인 이름. 앱 목록에만 저장하고 폴더 이름은 바꾸지 않는다.
  String _name = '';
  bool _saving = false;
  bool _confirming = false;

  /// 고치는 중인 설정. popoling.yaml 과 같은 모양.
  Map<String, Object?> _draft = {};

  /// 고칠 곳. 처음엔 파일의 문제, 저장을 누른 뒤엔 저장하려던 내용의 문제.
  List<ConfigIssue> _issues = const [];

  /// 항목을 더하거나 빼면 올려서 입력칸을 [_draft] 값으로 다시 만든다(칸 위치가 바뀌어 예전 글자가 남지 않게).
  int _gen = 0;

  /// 앱 밖에서 바뀐 popoling.yaml 이 있으면 true. [다시 불러오기]를 누르기 전까지 화면은 예전 값이다.
  bool _changedOutside = false;
  StreamSubscription<Project>? _outside;

  /// popoling.yaml 을 마지막으로 바꾼 커밋. Git 저장소가 아니거나 커밋된 적 없으면 null.
  FileCommit? _commit;

  @override
  void initState() {
    super.initState();
    widget.projects.getProject(widget.projectId).then((p) {
      if (mounted) setState(() => _show(p));
    }, onError: (Object e) {
      if (mounted) setState(() => _error = e is PopolingException ? e.message : '설정을 읽지 못했어요.');
    });
    // 폴더를 지켜보지 못해도(폴더가 없어짐 등) 설정 탭은 그대로 보여 준다.
    _outside = widget.sync?.watchOutsideChanges(widget.projectId).listen((_) {
      if (mounted) setState(() => _changedOutside = true);
    }, onError: (Object _) {});
  }

  @override
  void dispose() {
    _outside?.cancel();
    super.dispose();
  }

  Future<void> _reload() async {
    try {
      final p = await widget.sync!.reloadConfig(widget.projectId);
      if (mounted) {
        setState(() {
          _changedOutside = false;
          _show(p);
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(e is PopolingException ? e.message : '설정 파일을 다시 불러오지 못했어요.')));
      }
    }
  }

  Future<void> _confirmCommands() async {
    final p = _project!;
    setState(() => _confirming = true);
    try {
      final confirmed = await widget.sync!.confirmCommands(p);
      if (mounted) {
        setState(() {
          _show(confirmed);
          _confirming = false;
        });
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('명령을 확인했어요. 이제 실행할 수 있어요.')));
      }
    } on PopolingException catch (e) {
      if (mounted) {
        setState(() => _confirming = false);
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(e.message)));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _confirming = false);
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('명령을 확인하지 못했어요: $e')));
      }
    }
  }

  void _show(Project p) {
    _project = p;
    _name = p.name;
    _draft = (p.config ?? const ProjectConfig()).toMap();
    _issues = [...p.configIssues.where((i) => !i.isUnconfirmedCommands)];
    _open = null;
    _gen++;
    _commit = null;
    if (p.configIssues.any((i) => i.isUnconfirmedCommands)) unawaited(_loadCommit());
  }

  /// 명령 확인을 받을 때 popoling.yaml 이 마지막으로 바뀐 커밋을 함께 보여 준다(#93, 기획서 §8).
  /// 읽지 못해도 확인은 할 수 있게 두고 커밋만 안 보인다.
  Future<void> _loadCommit() async {
    final p = _project;
    final c = await widget.fileHistory?.lastCommit(widget.projectId, FileProjectRepository.configFileName).catchError((Object _) => null);
    if (mounted && identical(_project, p)) setState(() => _commit = c);
  }

  /// 읽지 못한 설정 위에 저장하면 원래 내용이 지워지므로, 파일을 읽지 못했으면 보기만 한다.
  bool get _editable => _project!.config != null || _project!.configIssues.isEmpty;

  Future<void> _save() async {
    final p = _project!;
    if (_changedOutside) {
      // 예전 화면 값으로 저장하면 밖에서 고친 내용을 덮어쓴다.
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('앱 밖에서 설정 파일이 바뀌었어요. [다시 불러오기]를 누른 뒤 고쳐 주세요.')));
      return;
    }
    final config = _readDraft();
    if (config == null) return;
    setState(() => _saving = true);
    String message;
    try {
      final saved = await widget.projects.updateProject(p.copyWith(name: _name.trim().isEmpty ? p.name : _name.trim(), config: config));
      if (mounted) setState(() => _show(saved));
      message = '저장했어요.';
    } on ConfigFormatException catch (e) {
      if (mounted) setState(() => _issues = e.issues);
      message = '${e.message} 빨간 글씨를 확인해 주세요.';
    } on PopolingException catch (e) {
      message = e.message;
    } on FileSystemException {
      message = '저장하지 못했어요. 다른 프로그램이 popoling.yaml 을 열고 있는지 확인해 주세요.';
    } catch (e) {
      message = '저장하지 못했어요: $e'; // 어떤 오류든 [저장] 버튼이 막힌 채 남지 않게
    }
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(message)));
  }

  /// 형식이 맞으면 설정을, 틀리면 고칠 곳을 [_issues] 에 담고 null 을 돌려준다.
  ProjectConfig? _readDraft() {
    final blanks = [
      for (final (i, s) in _services.indexed)
        for (final (j, w) in ((s as Map)['command'] as List? ?? const []).indexed)
          if ('$w'.trim().isEmpty) ConfigIssue(path: 'services[$i].command[$j]', message: '빈 칸이에요. 단어를 적거나 × 로 지워 주세요.'),
    ];
    try {
      final config = ProjectConfig.fromMap(_draft);
      if (blanks.isEmpty) return config;
      throw ConfigFormatException(blanks);
    } on ConfigFormatException catch (e) {
      final issues = [...blanks, ...e.issues.where((i) => blanks.every((b) => b.path != i.path))];
      setState(() => _issues = issues);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('고칠 곳이 ${issues.length}군데 있어요. 빨간 글씨를 확인해 주세요.')));
      return null;
    }
  }

  // ── 초안(_draft) 읽고 쓰기 ──

  List<Object?> get _services => (_draft['services'] ??= <Map<String, Object?>>[]) as List<Object?>;
  List<Object?> get _requires => (_draft['requires'] ??= <Map<String, Object?>>[]) as List<Object?>;
  Map<String, Object?> get _about => (_draft['about'] ??= <String, Object?>{}) as Map<String, Object?>;

  /// 빈 값이면 키를 빼서 기본값이 되게 한다.
  static void _put(Map<String, Object?> m, String key, Object? v) {
    if (v == null || v == '' || (v is List && v.isEmpty)) {
      m.remove(key);
    } else {
      m[key] = v;
    }
  }

  /// 숫자로 읽히지 않으면 글자 그대로 둬서 저장할 때 그 칸에 이유가 보이게 한다.
  static Object _num(String v) => num.tryParse(v.trim()) ?? v.trim();
  static List<String> _split(String v) => [for (final s in v.split(',')) if (s.trim().isNotEmpty) s.trim()];
  static String _str(Object? v) => v == null ? '' : v is List ? v.join(', ') : '$v';

  static bool _at(String issuePath, String path) => issuePath == path || issuePath.startsWith('$path[') || issuePath.startsWith('$path.');

  String? _errorAt(String path, {bool exact = false}) {
    final m = [for (final i in _issues) if (exact ? i.path == path : _at(i.path, path)) i.message];
    return m.isEmpty ? null : m.join('\n');
  }

  void _edit(String path, VoidCallback change) => setState(() {
        change();
        _issues = [..._issues.where((i) => !_at(i.path, path))]; // 고친 칸의 빨간 글씨는 지운다
      });

  /// 한 칸 입력. [path] 는 popoling.yaml 위치(예: `services[1].cwd`)라 그 위치의 문제가 칸 아래 보인다.
  Widget _input(String path, Object? value, void Function(String) set, {String? hint, bool isMono = false, int maxLines = 1, bool enabled = true}) =>
      TextFormField(
        key: ValueKey('$_gen:$path'),
        initialValue: _str(value),
        enabled: enabled,
        minLines: 1,
        maxLines: maxLines,
        onChanged: (v) => _edit(path, () => set(v)),
        style: isMono ? mono.copyWith(fontSize: 13) : const TextStyle(fontSize: 14),
        decoration: InputDecoration(isDense: true, border: const OutlineInputBorder(), hintText: hint, errorText: _errorAt(path), errorMaxLines: 4),
      );

  Widget _errorText(String? e) => e == null ? const SizedBox.shrink() : Text(e, style: TextStyle(fontSize: 12, color: C.bad.$2));

  @override
  Widget build(BuildContext context) {
    final p = _project;
    if (p == null) return _error == null ? const Loading('설정을 불러오는 중이에요…') : Text(_error!, style: const TextStyle(color: C.muted));
    final editable = _editable;
    final about = _about;
    final links = (about['links'] as Map?)?.cast<String, Object?>();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 16, children: [
      ?widget.structure?.call(p),
      if (_changedOutside)
        Notice(
          bg: C.warn.$1,
          border: C.warn.$1,
          icon: Icons.sync_problem,
          iconColor: C.warn.$2,
          trailing: [Btn('다시 불러오기', small: true, primary: true, onPressed: _reload)],
          child: Text(
            '앱 밖에서 popoling.yaml 이 바뀌었어요. 다시 불러오면 새 내용이 보여요. 실행 중인 항목은 다음에 시작할 때부터 새 설정을 써요.',
            style: TextStyle(fontSize: 14, color: C.warn.$2),
          ),
        ),
      if (p.configIssues.any((i) => i.isUnconfirmedCommands) && p.config != null)
        Notice(
          bg: C.warn.$1,
          border: C.warn.$1,
          icon: Icons.warning_amber,
          iconColor: C.warn.$2,
          trailing: [Btn('확인하고 실행 허용', small: true, primary: true, onPressed: _confirming ? null : _confirmCommands)],
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
            Text('처음 실행하거나 명령이 바뀌었어요. 아래 명령을 확인한 뒤 [확인하고 실행 허용]을 눌러 주세요.',
                style: TextStyle(fontSize: 14, color: C.warn.$2, height: 1.5)),
            if (_commit case final c?)
              Text('popoling.yaml 을 마지막으로 바꾼 커밋: ${c.shortHash} · ${c.subject} · ${c.author} · ${_commitDate(c.committedAt)}\n커밋하지 않은 변경은 반영되지 않아요. 위 명령은 지금 폴더에 있는 내용이에요.',
                  style: TextStyle(fontSize: 12.5, color: C.warn.$2, height: 1.5)),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: C.surface, border: Border.all(color: C.border), borderRadius: BorderRadius.circular(8)),
              child: SelectableText(summarizeCommandsDetailed(p.config!.services), style: mono.copyWith(fontSize: 12.5, color: C.text, height: 1.6)),
            ),
          ]),
        ),
      if (_issues.isNotEmpty)
        Notice(
          bg: C.bad.$1,
          border: C.bad.$1,
          icon: Icons.error_outline,
          iconColor: C.bad.$2,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
            Text('설정 파일에 고칠 곳이 ${_issues.length}개 있어요', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: C.bad.$2)),
            for (final i in _issues)
              Text(
                i.line != null ? '${i.line}번째 줄: ${i.message}' : (i.path.isEmpty ? i.message : '${i.path}: ${i.message}'),
                style: TextStyle(fontSize: 13, color: C.bad.$2),
              ),
          ]),
        ),
      Panel(
        title: '소개·메모',
        child: KeyValues([
          (
            '이름',
            Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
              _input('name', _name, (v) => _name = v, hint: '포폴링에서 보일 이름', enabled: editable),
              const Text('포폴링 화면에서만 바뀌어요. 실제 폴더 이름은 그대로예요.', style: TextStyle(fontSize: 12.5, color: C.muted)),
            ]),
          ),
          ('한 줄 설명', _input('about.summary', about['summary'], (v) => _put(about, 'summary', v.trim()), enabled: editable)),
          ('기술', _input('about.stack', about['stack'], (v) => _put(about, 'stack', _split(v)), hint: '쉼표로 나눠요. 예: React, MySQL', enabled: editable)),
          (
            '저장소',
            _input('about.links.repo', links?['repo'], (v) {
              final l = {...?links};
              _put(l, 'repo', v.trim());
              _put(about, 'links', l.isEmpty ? null : l);
            }, hint: 'https://github.com/...', enabled: editable),
          ),
          ('메모', _input('about.memo', about['memo'], (v) => _put(about, 'memo', v.trim()), hint: '이 프로젝트에 대해 남길 메모', maxLines: 3, enabled: editable)),
          (
            '설정 파일',
            Row(children: [
              Expanded(child: SelectableText('${p.folderPath}/${FileProjectRepository.configFileName}', style: mono.copyWith(fontSize: 13))),
              if (widget.openFile != null) Btn('파일 열기', small: true, onPressed: _openConfigFile),
            ]),
          ),
        ]),
      ),
      _servicesPanel(editable),
      _requiresPanel(editable),
      if (editable)
        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          Btn('저장', primary: true, onPressed: _saving ? null : _save),
        ]),
    ]);
  }

  Future<void> _openConfigFile() async {
    final p = _project!;
    String message;
    try {
      await widget.openFile!('${p.folderPath}/${FileProjectRepository.configFileName}');
      return;
    } on Object {
      message = '파일을 열지 못했어요. 위 경로를 복사해서 직접 열어 주세요.';
    }
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _servicesPanel(bool editable) {
    final services = _services;
    return Panel(
      title: services.isEmpty ? '실행 항목' : '실행 항목 · ${services.length}',
      padding: EdgeInsets.only(top: 12, bottom: editable ? 12 : 0),
      actions: [
        if (editable) Btn('항목 추가', small: true, icon: Icons.add, onPressed: () => setState(() => _addService(services))),
      ],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (services.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            // 빈 상태에서 무엇을 하면 되는지 알려 준다(#56). 파일을 못 읽었으면 [항목 추가] 도 없으므로 뒷말은 뺀다
            child: Text(editable ? '실행 방법이 아직 없어요. [항목 추가]로 직접 적을 수 있어요.' : '실행 방법이 아직 없어요', style: const TextStyle(fontSize: 14)),
          )
        else
          // 좁은 창(#227)에서는 표 전체가 한 덩어리로 가로 스크롤돼야 머리줄과 내용 줄이 같이 움직인다
          LayoutBuilder(builder: (context, box) {
            const minWidth = 660.0;
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: box.maxWidth < minWidth ? minWidth : box.maxWidth,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Container(
                    color: C.headBg,
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 9),
                    child: _cells(const Text('이름'), const Text('종류'), const Text('명령'), const Text('포트'), const Text('시작 순서'), header: true),
                  ),
                  for (final (i, s) in services.indexed) _serviceRow(i, s as Map<String, Object?>, editable),
                ]),
              ),
            );
          }),
      ]),
    );
  }

  void _addService(List<Object?> services) {
    final ids = {for (final s in services) (s as Map)['id']};
    var n = services.length + 1;
    while (ids.contains('item$n')) {
      n++;
    }
    services.add(<String, Object?>{'id': 'item$n', 'type': 'process', 'command': <String>[]});
    _open = services.length - 1;
    _gen++;
  }

  Widget _serviceRow(int i, Map<String, Object?> s, bool editable) {
    final open = _open == i;
    final ready = (s['ready'] as Map?)?.cast<String, Object?>();
    final ports = _str(s['ports']).isEmpty ? '—' : _str(s['ports']);
    final (kind, command, port) = switch (s['type']) {
      'process' => ('프로세스', ((s['command'] as List?) ?? const []).join(' '), ports),
      'compose' => ('Docker', [s['file'], ...?(s['services'] as List?)].join(' · '), ports),
      _ => ('원격', '${ready?['url'] ?? (ready?['port'] != null ? '${ready?['host'] ?? 'localhost'}:${ready?['port']}' : '—')}', '—'),
    };
    final deps = (s['dependsOn'] as List?) ?? const [];
    final order = s['type'] == 'remote'
        ? '연결만 확인'
        : deps.isEmpty
            ? '${i + 1} · 가장 먼저'
            : '${i + 1} · ${deps.join(', ')} 다음';
    final hasIssue = _issues.any((x) => _at(x.path, 'services[$i]'));
    return Container(
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: C.divider))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Material(
          color: open ? C.primarySoft : Colors.transparent,
          child: InkWell(
            onTap: () => setState(() => _open = open ? null : i),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              child: _cells(
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_str(s['id']), style: const TextStyle(fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis),
                  if (hasIssue) Text('고칠 곳 있음', style: TextStyle(fontSize: 12, color: C.bad.$2)),
                ]),
                s['type'] == 'remote' ? const StatusChip('원격', C.remote) : Tag(kind),
                Text(command, style: mono.copyWith(fontSize: 13), overflow: TextOverflow.ellipsis),
                Text(port, style: mono.copyWith(fontSize: 13)),
                Text(order, style: const TextStyle(fontSize: 13, color: C.text2)),
                open: open,
              ),
            ),
          ),
        ),
        if (open) Padding(padding: const EdgeInsets.fromLTRB(32, 12, 20, 16), child: _serviceEditor(i, s, editable)),
      ]),
    );
  }

  Widget _serviceEditor(int i, Map<String, Object?> s, bool editable) {
    final p = 'services[$i]';
    final type = s['type'];
    Widget input(String key, void Function(String) set, {String? hint, bool isMono = true}) =>
        _input('$p.$key', s[key], set, hint: hint, isMono: isMono, enabled: editable);
    return KeyValues([
      ('이름', input('id', (v) => _put(s, 'id', v.trim()), hint: '영문·숫자·-·_ 만 써요', isMono: false)),
      if (type == 'process') ...[
        ('명령', _commandEditor(p, s, editable)),
        ('실행할 폴더', _input('$p.cwd', s['cwd'] ?? '.', (v) => _put(s, 'cwd', v.trim() == '.' ? null : v.trim()), hint: '프로젝트 폴더 기준. 예: ./backend', isMono: true, enabled: editable)),
      ],
      if (type == 'compose') ('Docker Compose 파일', input('file', (v) => _put(s, 'file', v.trim()), hint: '예: ./docker-compose.yml')),
      if (type != 'remote') ('포트', input('ports', (v) => _put(s, 'ports', [for (final x in _split(v)) _num(x)]), hint: '쉼표로 나눠요. 예: 8080, 8081')),
      ('먼저 시작할 항목', _dependsEditor(i, s, editable)),
      ('준비 확인', _readyEditor(p, s, editable)),
      if (type == 'process') ...[
        ('고급 · 비밀값 파일', input('envFile', (v) => _put(s, 'envFile', v.trim()), hint: '.env 파일 경로. 내용은 읽지 않아요')),
        ('고급 · 중지 대기', input('stopTimeout', (v) => _put(s, 'stopTimeout', v.trim().isEmpty ? null : _num(v)), hint: '초. 비우면 10초', isMono: false)),
      ],
      if (editable)
        (
          '',
          Align(
            alignment: Alignment.centerLeft,
            child: Btn('이 항목 빼기', small: true, icon: Icons.delete_outline, onPressed: () => setState(() {
              _services.removeAt(i);
              _open = null;
              _gen++;
            })),
          ),
        ),
    ]);
  }

  /// 명령은 단어마다 한 칸. 셸을 거치지 않으므로 띄어쓰기가 든 인자도 한 칸에 그대로 적는다.
  Widget _commandEditor(String p, Map<String, Object?> s, bool editable) {
    List<String> words() => [for (final w in (s['command'] as List?) ?? const []) '$w'];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 6, children: [
      Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
        for (final (j, w) in words().indexed)
          SizedBox(
            width: 150,
            child: Row(children: [
              Expanded(child: _input('$p.command[$j]', w, (v) => s['command'] = words()..[j] = v, isMono: true, enabled: editable)),
              if (editable)
                IconButton(
                  tooltip: '이 단어 지우기',
                  icon: const Icon(Icons.close, size: 16),
                  onPressed: () => setState(() {
                    s['command'] = words()..removeAt(j);
                    _gen++;
                  }),
                ),
            ]),
          ),
        if (editable)
          Btn('단어 추가', small: true, icon: Icons.add, onPressed: () => setState(() {
            s['command'] = [...words(), ''];
            _gen++;
          })),
      ]),
      _errorText(_errorAt('$p.command', exact: true)),
    ]);
  }

  /// 같은 프로젝트의 다른 항목 중에서 고른다. 파일에 적힌 없는 이름도 보여 줘서 뺄 수 있게 한다.
  Widget _dependsEditor(int i, Map<String, Object?> s, bool editable) {
    final deps = [for (final d in (s['dependsOn'] as List?) ?? const []) '$d'];
    final options = {
      for (final (k, o) in _services.indexed)
        if (k != i && _str((o as Map)['id']).isNotEmpty) _str(o['id']),
      ...deps,
    };
    final path = 'services[$i].dependsOn';
    return Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 6, children: [
      if (options.isEmpty)
        const Text('고를 수 있는 다른 항목이 없어요', style: TextStyle(color: C.muted))
      else
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final id in options)
            FilterChip(
              label: Text(id),
              selected: deps.contains(id),
              onSelected: editable ? (on) => _edit(path, () => _put(s, 'dependsOn', on ? [...deps, id] : [...deps.where((d) => d != id)])) : null,
            ),
        ]),
      _errorText(_errorAt(path)),
    ]);
  }

  static const _readyLabels = {
    'none': '시작하면 바로 준비 완료',
    'port': '포트가 열리면',
    'http': '주소가 응답하면',
    'log': '로그에 글자가 나오면',
    'compose-healthy': 'Compose healthcheck',
  };

  Widget _readyEditor(String p, Map<String, Object?> s, bool editable) {
    final allowed = switch (s['type']) {
      'process' => const ['none', 'port', 'http', 'log'],
      'compose' => const ['none', 'port', 'http', 'log', 'compose-healthy'],
      _ => const ['http', 'port'],
    };
    final ready = (s['ready'] as Map?)?.cast<String, Object?>();
    final type = '${ready?['type'] ?? 'none'}';
    final rp = '$p.ready';
    Widget input(String key, String hint, {bool number = false}) =>
        _input('$rp.$key', ready![key], (v) => _put(ready, key, number && v.trim().isNotEmpty ? _num(v) : v.trim()), hint: hint, isMono: true, enabled: editable);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [
      Align(
        alignment: Alignment.centerLeft,
        child: DropdownButton<String>(
          value: allowed.contains(type) ? type : null, // 원격 항목은 none 이 없어 처음엔 비워 둔다
          hint: const Text('확인 방법을 골라 주세요'),
          items: [for (final t in allowed) DropdownMenuItem(value: t, child: Text(_readyLabels[t]!, style: const TextStyle(fontSize: 14)))],
          onChanged: editable
              ? (t) => _edit(rp, () {
                    // 종류마다 적는 칸이 달라 최대 시간만 남기고 새로 시작한다.
                    s['ready'] = <String, Object?>{'type': t, 'timeout': ?ready?['timeout']};
                    _gen++;
                  })
              : null,
        ),
      ),
      if (type == 'port') ...[
        input('port', '포트 번호. 예: 5173', number: true),
        input('host', s['type'] == 'remote' ? '연결할 곳. 예: db.example.com' : '연결할 곳. 비우면 이 컴퓨터'),
      ],
      if (type == 'http') input('url', '예: http://localhost:8080/health'),
      if (type == 'log') input('pattern', '정규식. 예: Started .* in'),
      if (ready != null && type != 'none') input('timeout', '최대 시간(초). 비우면 60초', number: true),
      _errorText([?_errorAt(rp, exact: true), ?_errorAt('$rp.type')].join('\n').emptyToNull),
    ]);
  }

  Widget _requiresPanel(bool editable) {
    final reqs = _requires;
    final docker = reqs.any((r) => (r as Map).containsKey('docker'));
    return Panel(
      title: '필요한 도구',
      actions: [
        if (editable)
          Btn('도구 추가', small: true, icon: Icons.add, onPressed: () => setState(() {
            reqs.add(<String, Object?>{});
            _gen++;
          })),
      ],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [
        for (final (k, r) in reqs.indexed)
          if (!(r as Map).containsKey('docker'))
            Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
              Expanded(child: _input('requires[$k].cli', r['cli'], (v) => _put(r.cast(), 'cli', v.trim()), hint: '도구 이름. 예: node', isMono: true, enabled: editable)),
              Expanded(
                  child: _input('requires[$k].version', r['version'], (v) => _put(r.cast(), 'version', v.trim()),
                      hint: '필요 버전. 예: >=20 (비우면 설치만 확인)', isMono: true, enabled: editable)),
              if (editable)
                IconButton(
                  tooltip: '이 도구 빼기',
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () => setState(() {
                    reqs.removeAt(k);
                    _gen++;
                  }),
                ),
            ]),
        Row(children: [
          Checkbox(
            value: docker,
            onChanged: editable
                ? (on) => setState(() {
                      if (on == true) {
                        reqs.add(<String, Object?>{'docker': true});
                      } else {
                        reqs.removeWhere((r) => (r as Map).containsKey('docker'));
                      }
                      _gen++;
                    })
                : null,
          ),
          const Text('Docker 가 켜져 있어야 해요', style: TextStyle(fontSize: 14)),
        ]),
        _errorText(_errorAt('requires', exact: true)),
      ]),
    );
  }

  /// 실행 항목 표의 한 줄(머리줄과 내용 줄이 같은 칸 폭을 쓴다). 가로 스크롤은 표 전체를 감싼 [_servicesPanel] 이 맡는다.
  Widget _cells(Widget name, Widget kind, Widget command, Widget port, Widget order, {bool header = false, bool open = false}) => DefaultTextStyle.merge(
        style: header ? const TextStyle(fontSize: 12.5, color: C.muted, fontWeight: FontWeight.w500) : null,
        child: Row(spacing: 12, children: [
          SizedBox(width: 20, child: header ? null : Icon(open ? Icons.expand_more : Icons.chevron_right, size: 18, color: C.muted)),
          SizedBox(width: 100, child: name),
          SizedBox(width: 100, child: Align(alignment: Alignment.centerLeft, child: kind)),
          Expanded(child: command),
          SizedBox(width: 70, child: port),
          SizedBox(width: 130, child: order),
        ]),
      );
}

extension on String {
  String? get emptyToNull => isEmpty ? null : this;
}

/// 커밋 시각. 예: `12/3 14:20`.
/// `%cI` 처럼 시간대가 붙은 값은 DateTime.parse 가 UTC 로 바꾸므로, 이 컴퓨터 시간대로 되돌려서 보여 준다.
String _commitDate(DateTime t) {
  final local = t.toLocal();
  return '${local.month}/${local.day} ${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
}

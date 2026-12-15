import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/ui.dart';
import 'package:yaml/yaml.dart';

import '../command_summary.dart';
import '../config_path_label.dart';
import '../confirm_commands_dialog.dart';
import '../file_project_repository.dart';
import '../fold_button.dart';
import '../folder_path.dart';

/// 프로젝트 명 최대 글자 수.
const nameMaxLength = 30;

/// 프로젝트 소개 최대 글자 수. 프로젝트 화면 머리는 소개가 3줄(폭 640·13px)을 넘으면 ... 으로 줄여서 그 안에 들어가게 맞췄다.
/// README 에서 자동으로 채우는 소개도 120자다.
const summaryMaxLength = 120;

/// 프로젝트 메모 최대 글자 수(FR-15).
const memoMaxLength = 500;

/// 기술 스택 칸에서 검색할 이름. 분석이 찾는 이름(`parts_rule.dart`)을 모두 담는다. 목록에 없는 기술은 적고 Enter 로 더한다.
const knownStacks = [
  'JavaScript', 'TypeScript', 'Python', 'Java', 'Kotlin', 'Dart', 'Go', 'Rust', 'C', 'C++', 'C#', 'Swift', 'PHP', 'Ruby', //
  'React', 'Next.js', 'Vue', 'Nuxt', 'Svelte', 'Angular', 'Vite', 'Tailwind CSS', 'HTML', 'CSS', //
  'Flutter', 'React Native', 'Android', 'iOS', 'SwiftUI', 'Unity', //
  'Node.js', 'Express', 'NestJS', 'Spring Boot', 'Spring', 'Django', 'FastAPI', 'Flask', '.NET', 'Laravel', 'Ruby on Rails', 'GraphQL', //
  'MySQL', 'PostgreSQL', 'MariaDB', 'MongoDB', 'Redis', 'SQLite', 'Oracle', 'Firebase', 'Supabase', 'Elasticsearch', 'Kafka', //
  'Docker', 'Kubernetes', 'AWS', 'GCP', 'Azure', 'Nginx', 'GitHub Actions', 'Jenkins', 'Vercel', //
  'PyTorch', 'TensorFlow', 'LangChain', 'OpenAI', 'Gemini', 'vLLM',
];

/// 실행할 폴더 [dir] 을 보고 실행할 만한 명령을 찾는다(많아야 [maxSuggestions] 개). AI 없이 파일만 읽는다.
/// - Python: main.py·app.py 와 `__main__` 이 있는 .py. 한 단계 아래 폴더까지 본다. 가상환경(.venv·venv·env)이 [dir] 이나
///   그 위 폴더([root] 까지)에 있으면 그 파이썬으로 실행한다(시스템 python3 에는 프로젝트 라이브러리가 없어 ModuleNotFoundError 가 난다).
/// - Node: package.json scripts 의 dev·start·serve.
/// - Go: go.mod 와 `package main` 이 있으면 `go run .`, cmd/<이름>/ 아래 실행 파일이면 `go run ./cmd/<이름>`.
/// - Java: gradlew·mvnw 가 있으면 Spring Boot 는 bootRun·spring-boot:run, Gradle application 플러그인은 run.
List<({List<String> command, String why})> suggestCommands(String dir, {String? root}) {
  final out = <({List<String> command, String why})>[];
  try {
    final pythons = _pythonFor(dir, root ?? dir);
    for (final (rel, named) in _pythonMains(dir)) {
      for (final (python, pythonWhy) in pythons) {
        out.add((command: [python, rel], why: '$pythonWhy · ${named ? '흔히 쓰는 시작 파일' : '__main__ 이 있는 파일'}'));
      }
    }
    final pkg = File('$dir/package.json');
    if (pkg.existsSync()) {
      final scripts = (jsonDecode(pkg.readAsStringSync()) as Map)['scripts'];
      if (scripts is Map) {
        for (final k in const ['dev', 'start', 'serve']) {
          if (scripts.containsKey(k)) out.add((command: k == 'start' ? ['npm', 'start'] : ['npm', 'run', k], why: 'package.json 의 $k 스크립트'));
        }
      }
    }
    if (File('$dir/go.mod').existsSync()) {
      if (_hasGoMain(dir)) out.add((command: ['go', 'run', '.'], why: 'go.mod · package main 이 있는 폴더'));
      final cmd = Directory('$dir/cmd');
      if (cmd.existsSync()) {
        for (final d in _subdirs(cmd)) {
          final name = d.uri.pathSegments.where((x) => x.isNotEmpty).last;
          if (_hasGoMain(d.path)) out.add((command: ['go', 'run', './cmd/$name'], why: 'go.mod · cmd/$name 의 실행 파일'));
        }
      }
    }
    final gradle = ['build.gradle', 'build.gradle.kts'].map((f) => File('$dir/$f')).where((f) => f.existsSync()).firstOrNull;
    if (gradle != null) {
      final text = gradle.readAsStringSync();
      final tool = File('$dir/gradlew').existsSync() ? './gradlew' : 'gradle';
      final via = tool == './gradlew' ? 'Gradle 래퍼(gradlew)' : 'Gradle';
      if (text.contains('org.springframework.boot')) {
        out.add((command: [tool, 'bootRun'], why: '$via · Spring Boot'));
      } else if (RegExp(r'\bapplication\b').hasMatch(text)) {
        out.add((command: [tool, 'run'], why: '$via · application 플러그인'));
      }
    }
    final pom = File('$dir/pom.xml');
    if (pom.existsSync() && pom.readAsStringSync().contains('spring-boot')) {
      final tool = File('$dir/mvnw').existsSync() ? './mvnw' : 'mvn';
      out.add((command: [tool, 'spring-boot:run'], why: '${tool == './mvnw' ? 'Maven 래퍼(mvnw)' : 'Maven'} · Spring Boot'));
    }
  } on Object {
    // 읽을 수 없는 폴더·깨진 package.json 이면 찾은 데까지만 추천한다
  }
  return out.take(maxSuggestions).toList();
}

/// 한 번에 보여 줄 추천 수.
const maxSuggestions = 6;

/// 하위 폴더를 볼 때 건너뛰는 폴더(가상환경·의존성·빌드 결과).
const _skipDirs = {'venv', '.venv', 'env', 'node_modules', 'build', 'dist', 'target', 'out', '__pycache__', 'site-packages'};

List<Directory> _subdirs(Directory d) {
  bool skip(String name) => name.startsWith('.') || _skipDirs.contains(name);
  return [for (final e in d.listSync().whereType<Directory>()) if (!skip(e.uri.pathSegments.where((x) => x.isNotEmpty).last)) e]
    ..sort((a, b) => a.path.compareTo(b.path));
}

/// [dir] 과 한 단계 아래 폴더의 Python 시작 파일. (실행할 폴더 기준 경로, 흔한 이름인지)
List<(String, bool)> _pythonMains(String dir) {
  List<(String, bool)> inDir(Directory d, String prefix) {
    final names = [for (final f in d.listSync().whereType<File>()) if (f.path.endsWith('.py')) f.uri.pathSegments.last]..sort();
    return [
      for (final name in names)
        if (name == 'main.py' || name == 'app.py')
          ('$prefix$name', true)
        else if (File('${d.path}/$name').lengthSync() < 512 * 1024 && File('${d.path}/$name').readAsStringSync().contains('__main__'))
          ('$prefix$name', false),
    ];
  }

  final root = Directory(dir);
  return [
    ...inDir(root, ''),
    for (final sub in _subdirs(root)) ...inDir(sub, '${sub.uri.pathSegments.where((x) => x.isNotEmpty).last}/'),
  ];
}

/// 쓸 파이썬과 그 이유. [dir] 부터 [root] 까지 올라가며 가상환경을 찾는다.
/// 없으면 macOS 용 python3 와 Windows 용 python 을 둘 다 준다(macOS 엔 python 이, Windows 엔 python3 가 없는 경우가 많다. 화면에서 OS 를 나누지 않으려고).
List<(String, String)> _pythonFor(String dir, String root) {
  final rootKey = folderKey(root);
  var at = Directory(dir).absolute;
  var up = '';
  for (var depth = 0; depth < 6; depth++) {
    for (final v in const ['.venv', 'venv', 'env']) {
      // macOS·Linux 는 bin/python, Windows 는 Scripts/python.exe. 파일이 있는지만 보므로 OS 를 나누지 않는다
      for (final p in ['$v/bin/python', '$v/Scripts/python.exe']) {
        if (File('${at.path}/$p').existsSync()) return [(up.isEmpty ? './$p' : '$up$p', '가상환경(${up.isEmpty ? v : '$up$v'}) 파이썬')];
      }
    }
    if (folderKey(at.path) == rootKey || at.parent.path == at.path) break;
    at = at.parent;
    up = '$up../';
  }
  return const [('python3', '가상환경 없음 · macOS'), ('python', '가상환경 없음 · Windows')];
}

bool _hasGoMain(String dir) => Directory(dir)
    .listSync()
    .whereType<File>()
    .any((f) => f.path.endsWith('.go') && !f.path.endsWith('_test.go') && f.lengthSync() < 512 * 1024 && f.readAsStringSync().contains(RegExp(r'^package main\b', multiLine: true)));

/// 명령에 적은 파일·폴더가 실제로 있는지 본다. 없으면 경고 문장. 빌드하면 생기는 파일도 있어 저장을 막지는 않는다.
/// 프로젝트 폴더가 없으면(데모 모드 등) 보지 않는다. 프로그램(python3 등)이 깔렸는지는 OS별 코드라 보지 않는다(실행하면 알려 준다).
List<String> commandWarnings(String root, String cwd, List<String> words) {
  if (!Directory(root).existsSync()) return const [];
  final dir = '$root/$cwd';
  if (!Directory(dir).existsSync()) return ['실행할 폴더($cwd)가 없어요'];
  bool looksLikeFile(String w) =>
      !w.startsWith('-') && !w.startsWith('@') && !w.contains('://') && !w.contains('=') && (w.contains('/') || RegExp(r'\.[A-Za-z][A-Za-z0-9]{0,4}$').hasMatch(w));
  return [
    for (final (i, w) in words.indexed)
      // python -m 다음은 파일이 아니라 모듈 이름이다
      if ((i == 0 || words[i - 1] != '-m') && looksLikeFile(w))
        if (!_exists(w.startsWith('/') || RegExp(r'^[A-Za-z]:[\\/]').hasMatch(w) ? w : '$dir/$w')) '$w 파일이 없어요(실행할 폴더 기준). 빌드하면 생기는 파일이면 괜찮아요',
  ];
}

bool _exists(String path) => File(path).existsSync() || Directory(path).existsSync();

/// 한 줄 명령을 단어로 나눈다. 띄어쓰기로 나누고, "…" 나 '…' 로 묶은 부분은 띄어쓰기가 있어도 한 단어로 둔다.
/// shortcut: 닫지 않은 따옴표는 줄 끝까지 한 단어로 보고, 따옴표 안 이스케이프(\")는 지원하지 않는다. 필요해지면 추가한다.
List<String> splitCommand(String line) {
  final words = <String>[];
  final word = StringBuffer();
  String? quote;
  var inWord = false;
  for (final ch in line.split('')) {
    if (quote != null) {
      if (ch == quote) {
        quote = null;
      } else {
        word.write(ch);
      }
    } else if (ch == '"' || ch == "'") {
      quote = ch;
      inWord = true; // "" 도 빈 단어 하나다
    } else if (ch.trim().isEmpty) {
      if (inWord) words.add(word.toString());
      word.clear();
      inWord = false;
    } else {
      word.write(ch);
      inWord = true;
    }
  }
  if (inWord) words.add(word.toString());
  return words;
}

/// [splitCommand] 의 반대. 띄어쓰기·따옴표가 든 단어나 빈 단어는 따옴표로 묶어 다시 나눠도 같은 단어가 되게 한다.
/// 큰따옴표와 작은따옴표가 함께 든 단어는 " 만 '"' 로 감싸고 나머지를 "…" 로 감싸 이어 붙인다(따옴표 묶음이 붙어 있으면 한 단어다).
String joinCommand(List<String> words) => [
      for (final w in words)
        if (w.isNotEmpty && !w.contains(RegExp(r'''[\s"']''')))
          w
        else if (w.contains('"') && w.contains("'"))
          w.split('"').map((x) => x.isEmpty ? '' : '"$x"').join("'\"'")
        else if (w.contains('"'))
          "'$w'"
        else
          '"$w"',
    ].join(' ');

/// 프로젝트 화면 설정 탭(목업 v2 6번, #92). 소개·실행 항목·필요한 도구를 고치고 그 패널의 [저장]을 누르면 그 패널만 popoling.yaml 에 쓴다.
///
/// 고치는 동안은 popoling.yaml 과 같은 모양의 Map([_draft])을 들고 있다가, 저장할 때 [ProjectConfig.fromMap] 으로
/// 읽어 형식을 검사한다. 화면에 칸이 없는 값(env, checks 등)도 Map 에 그대로 남아 저장 때 지워지지 않는다.
///
/// `.env` 파일은 이름만 보여 주고 내용은 읽지 않는다.
class SettingsTab extends StatefulWidget {
  const SettingsTab({
    super.key,
    required this.projectId,
    required this.projects,
    this.sync,
    this.structure,
    this.openFile,
    this.fileHistory,
    this.analyzer,
    this.pickFolder = _pick,
  });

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

  /// 실행할 폴더를 고르면 그 폴더의 명령·포트·준비 확인을 찾아 채운다. 없으면(데모 모드 등) 폴더만 바꾼다.
  final ProjectAnalyzer? analyzer;

  /// 폴더 고르기 창(Finder·파일 탐색기). 테스트가 바꿔 끼운다.
  final Future<String?> Function(String initialDirectory) pickFolder;

  static Future<String?> _pick(String initialDirectory) => getDirectoryPath(initialDirectory: initialDirectory, confirmButtonText: '이 폴더 고르기');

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

  // ── 패널마다 따로 저장·취소 ──
  // 패널 이름은 popoling.yaml 의 키와 같다: 'about'(프로젝트 명 포함)·'services'·'requires'.
  // 한 패널을 저장할 때는 마지막으로 저장된 설정에 그 패널 값만 바꿔 넣어서, 다른 패널의 고치던 값은 저장도 지워지지도 않는다.

  /// 마지막으로 저장된 설정. 부를 때마다 새 Map 이라 고쳐도 [_project] 는 그대로다.
  Map<String, Object?> _baseline() => (_project!.config ?? const ProjectConfig()).toMap();

  bool _inSection(String issuePath, String section) => _at(issuePath, section) || (section == 'about' && issuePath == 'name');

  /// 저장된 값과 다르면 true. 이때만 [취소]·[저장]을 누를 수 있다.
  bool _dirty(String section) => !_same(_draft[section], _baseline()[section]) || (section == 'about' && _name != _project!.name);

  /// 빈 값과 없는 값은 같게 본다(칸을 비우면 [_put] 이 키를 빼서).
  static bool _same(Object? a, Object? b) {
    bool empty(Object? v) => v == null || v == '' || (v is Map && v.isEmpty) || (v is List && v.isEmpty);
    if (empty(a) && empty(b)) return true;
    if (a is Map && b is Map) return {...a.keys, ...b.keys}.every((k) => _same(a[k], b[k]));
    if (a is List && b is List) return a.length == b.length && [for (var i = 0; i < a.length; i++) i].every((i) => _same(a[i], b[i]));
    return a == b;
  }

  /// [section] 을 저장된 값으로 되돌린다.
  void _resetSection(String section) {
    final base = _baseline();
    if (base.containsKey(section)) {
      _draft[section] = base[section];
    } else {
      _draft.remove(section);
    }
    if (section == 'about') {
      _name = _project!.name;
      _stackNote = null;
    }
    if (section == 'services') _open = null;
    _issues = [..._issues.where((i) => !_inSection(i.path, section))];
    _gen++;
  }

  void _cancel(String section) => setState(() => _resetSection(section));

  Future<void> _save(String section) async {
    final p = _project!;
    if (_changedOutside) {
      // 예전 화면 값으로 저장하면 밖에서 고친 내용을 덮어쓴다.
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('앱 밖에서 설정 파일이 바뀌었어요. [다시 불러오기]를 누른 뒤 고쳐 주세요.')));
      return;
    }
    if (section == 'services') {
      final before = [for (final b in (_baseline()['services'] as List?) ?? const []) b];
      final noneIds = _noneReadyIds();
      for (final s in _services) {
        // 손대지 않은 항목은 파일에 적힌 그대로 둔다
        if (before.any((b) => _same(b, s))) continue;
        _autoReady(s as Map<String, Object?>, before: before, keepNone: noneIds.contains(s['id']));
      }
    }
    final merged = _baseline();
    if (_draft.containsKey(section)) {
      merged[section] = _draft[section];
    } else {
      merged.remove(section);
    }
    final config = _readDraft(merged, section);
    if (config == null) return;
    setState(() => _saving = true);
    String message;
    try {
      final name = section == 'about' && _name.trim().isNotEmpty ? _name.trim() : p.name;
      final saved = await widget.projects.updateProject(p.copyWith(name: name, config: config));
      if (mounted) {
        setState(() {
          _project = saved;
          _resetSection(section);
          if (_commit == null && saved.configIssues.any((i) => i.isUnconfirmedCommands)) unawaited(_loadCommit());
        });
      }
      message = '저장했어요.';
    } on ConfigFormatException catch (e) {
      if (mounted) setState(() => _issues = e.issues);
      message = '${e.message} 아래 안내를 보고 고쳐 주세요.';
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

  /// 형식이 맞으면 설정을, 틀리면 [section] 의 고칠 곳을 [_issues] 에 담고 null 을 돌려준다. 다른 패널의 고칠 곳은 그대로 둔다.
  ProjectConfig? _readDraft(Map<String, Object?> map, String section) {
    final own = [
      if (section == 'services')
        for (final (i, s) in _services.indexed)
          for (final (j, w) in ((s as Map)['command'] as List? ?? const []).indexed)
            if ('$w'.trim().isEmpty) ConfigIssue(path: 'services[$i].command[$j]', message: '실행 명령에 빈 따옴표("")가 있어요. 지우거나 글자를 적어 주세요.'),
      // 입력칸은 더 못 적게 막지만, 파일에 이미 긴 값이 있으면 그대로 들어와 있어 저장 때 한 번 더 막는다. 글자 수는 칸 아래 숫자와 같은 방식으로 센다
      // 손대지 않은 긴 값은 막지 않는다. 막으면 그 값을 줄이기 전까지 소개의 다른 값도 저장할 수 없다
      if (section == 'about' && _name.trim() != _project!.name && _name.trim().characters.length > nameMaxLength)
        ConfigIssue(path: 'name', message: '프로젝트 명은 $nameMaxLength자까지 적을 수 있어요.'),
      if (section == 'about' &&
          _about['summary'] != (_baseline()['about'] as Map?)?['summary'] &&
          '${_about['summary'] ?? ''}'.characters.length > summaryMaxLength)
        ConfigIssue(path: 'about.summary', message: '프로젝트 소개는 $summaryMaxLength자까지 적을 수 있어요.'),
      if (section == 'about' &&
          _about['memo'] != (_baseline()['about'] as Map?)?['memo'] &&
          '${_about['memo'] ?? ''}'.characters.length > memoMaxLength)
        ConfigIssue(path: 'about.memo', message: '메모는 $memoMaxLength자까지 적을 수 있어요.'),
    ];
    try {
      final config = ProjectConfig.fromMap(map);
      if (own.isEmpty) return config;
      throw ConfigFormatException(own);
    } on ConfigFormatException catch (e) {
      final mine = [...own, ...e.issues.where((i) => own.every((b) => b.path != i.path))];
      setState(() => _issues = [..._issues.where((i) => !_inSection(i.path, section)), ...mine]);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('고칠 곳이 ${mine.length}군데 있어요. 아래 안내를 보고 고쳐 주세요.')));
      return null;
    }
  }

  /// 입력칸이 넓은 창에서 끝없이 늘어나지 않게 [width] 까지만 쓴다. 창이 더 좁으면 창에 맞춘다.
  static Widget _narrow(double width, Widget child) =>
      Align(alignment: Alignment.centerLeft, child: ConstrainedBox(constraints: BoxConstraints(maxWidth: width), child: child));

  /// 접은 패널. 'about'·'services'·'requires'. 접어도 고치던 값은 [_draft] 에 남는다.
  final _folded = <String>{};

  Widget _foldButton(String section) => FoldButton(
        key: ValueKey('fold-$section'),
        folded: _folded.contains(section),
        onPressed: () => setState(() => _folded.contains(section) ? _folded.remove(section) : _folded.add(section)),
      );

  /// 패널 오른쪽 아래 [취소]·[저장]. 고친 게 없으면 흐리게 둔다.
  Widget _saveBar(String section) {
    final on = _dirty(section) && !_saving;
    return Row(mainAxisAlignment: MainAxisAlignment.end, spacing: 8, children: [
      Btn('취소', key: ValueKey('cancel-$section'), small: true, onPressed: on ? () => _cancel(section) : null),
      Btn('저장', key: ValueKey('save-$section'), small: true, primary: true, onPressed: on ? () => _save(section) : null),
    ]);
  }

  /// 준비 확인 칸은 화면에 없어서(원격 제외) 고친 항목을 저장할 때 정한다: 준비 확인이 없으면 첫 포트가 열리면 준비 완료, 포트도 없으면 켜지면 바로.
  /// 파일에 적힌 확인 방법(none·주소 응답·로그 글자·healthcheck, 포트 목록 밖의 포트)은 그대로 둔다.
  /// 단 포트 확인이 가리키던 포트를 이번에 포트 목록에서 지웠으면 남은 첫 포트로 옮긴다.
  static void _autoReady(Map<String, Object?> s, {List<Object?> before = const [], bool keepNone = false}) {
    if (s['type'] == 'remote') return;
    final ready = (s['ready'] as Map?)?.cast<String, Object?>();
    final ports = [for (final p in (s['ports'] as List?) ?? const []) ?num.tryParse('$p')];
    if (ready?['type'] == null && keepNone) {
      ready?['type'] = 'none'; // 준비 대기 시간만 적었으면 none 에 붙인다
      return;
    }
    if (ready?['type'] == null) {
      // 준비 대기 시간만 적은 경우도 여기로 온다([_serviceEditor] 고급 설정)
      if (ports.isEmpty) {
        s.remove('ready');
      } else {
        s['ready'] = <String, Object?>{'type': 'port', 'port': ports.first, 'timeout': ?ready?['timeout']};
      }
      return;
    }
    if (ready!['type'] != 'port') return;
    final port = num.tryParse('${ready['port']}');
    final old = before.whereType<Map>().where((b) => b['id'] == s['id']).firstOrNull;
    final hadPort = [for (final p in (old?['ports'] as List?) ?? const []) ?num.tryParse('$p')].contains(port);
    if (!hadPort || ports.contains(port)) return;
    if (ports.isEmpty) {
      s.remove('ready');
    } else {
      ready['port'] = ports.first;
    }
  }

  /// 파일에 `ready: {type: none}` 을 직접 적은 항목 id. 기본값이라 설정으로 읽으면 사라져 "안 적음"과 구분하려고 원문을 본다.
  Set<Object?> _noneReadyIds() {
    try {
      final doc = loadYaml(File('${_project!.folderPath}/${FileProjectRepository.configFileName}').readAsStringSync());
      final services = doc is Map ? doc['services'] : null;
      return {for (final s in services is List ? services : const []) if (s is Map && s['ready'] is Map && s['ready']['type'] == 'none') s['id']};
    } on Exception {
      return const {}; // 파일이 없거나 읽지 못하면 예전처럼 채운다
    }
  }

  /// 폴더를 분석 중인 항목. 그동안 그 항목의 [폴더 고르기] 자리에 로딩을 보이고, 다른 항목의 버튼은 막는다.
  Map<String, Object?>? _analyzingCwd;

  /// [폴더 고르기]: 프로젝트 폴더 안에서 고르면 실행할 폴더를 바꾸고, 그 폴더를 분석해 명령·포트·준비 확인을 새로 채운다.
  Future<void> _pickCwd(int i, Map<String, Object?> s) async {
    final rel = await _chooseFolder();
    if (rel == null || !mounted) return;
    setState(() {
      _put(s, 'cwd', rel == '.' ? null : rel);
      _issues = [..._issues.where((x) => !_at(x.path, 'services[$i]'))];
      _gen++;
    });
    await _fillFromFolder(i, s, rel);
  }

  void _say(String m) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(m)));

  /// 폴더 고르기 창을 열어 프로젝트 폴더 기준 경로를 돌려준다(맨 위는 `.`). 취소했거나 프로젝트 밖이면 null.
  /// 분석 결과의 폴더 표기(`backend`)와 같게 돌려줘 구조 패널의 "실행 방법 모름" 판단과 맞춘다.
  Future<String?> _chooseFolder() async {
    final root = _project!.folderPath;
    final picked = await widget.pickFolder(root);
    if (picked == null || !mounted) return null;
    final rootKey = folderKey(root), pickedKey = folderKey(picked);
    if (pickedKey != rootKey && !pickedKey.startsWith('$rootKey/')) {
      _say('프로젝트 폴더 안에 있는 폴더를 골라 주세요');
      return null;
    }
    return pickedKey == rootKey ? '.' : pickedKey.substring(rootKey.length + 1);
  }

  /// [항목 추가]: 실행할 폴더부터 고르게 하고, 이름은 폴더 이름으로 채운 뒤 그 폴더의 명령·포트를 찾아 채운다. 취소하면 더하지 않는다.
  Future<void> _addServiceFromFolder() async {
    setState(() => _folded.remove('services')); // 접힌 채 더하면 새 항목이 안 보인다
    final rel = await _chooseFolder();
    if (rel == null || !mounted) return;
    final services = _services;
    final s = <String, Object?>{'id': _idFor(rel, services), 'type': 'process', 'command': <String>[], 'cwd': ?(rel == '.' ? null : rel)};
    setState(() {
      services.add(s);
      _open = services.length - 1;
      _gen++;
    });
    await _fillFromFolder(services.length - 1, s, rel);
  }

  /// 폴더 이름으로 만든 항목 이름. 이름은 영문·숫자·-·_ 만 쓸 수 있어 나머지는 - 로 바꾸고, 남는 게 없으면 item, 겹치면 -2·-3 을 붙인다.
  String _idFor(String rel, List<Object?> services) {
    final folder = (rel == '.' ? _project!.folderPath : rel).split(RegExp(r'[/\\]')).lastWhere((x) => x.isNotEmpty, orElse: () => '');
    var base = folder.replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');
    if (base.isEmpty) base = 'item';
    final taken = {for (final x in services) '${(x as Map)['id']}'};
    var id = base;
    for (var n = 2; taken.contains(id); n++) {
      id = '$base-$n';
    }
    return id;
  }

  /// 고른 폴더를 분석해 그 폴더의 명령·포트·준비 확인으로 [s] 를 덮어쓴다. 못 찾으면 직접 적으라고 알린다.
  Future<void> _fillFromFolder(int i, Map<String, Object?> s, String rel) async {
    void say(String m) => _say(m);
    final root = _project!.folderPath;
    final analyzer = widget.analyzer;
    if (analyzer == null) return;
    final ProjectAnalysis a;
    setState(() => _analyzingCwd = s);
    try {
      a = await analyzer.analyze(root);
    } on Object {
      say('폴더를 분석하지 못했어요. 명령과 포트를 직접 적어 주세요');
      return;
    } finally {
      if (mounted) setState(() => _analyzingCwd = null);
    }
    if (!mounted || !identical(_services.elementAtOrNull(i), s)) return; // 그 사이 항목을 빼거나 다시 불러왔으면 채우지 않는다
    final found = a.services.whereType<ProcessService>().where((x) => x.cwd.replaceFirst(RegExp(r'^\./'), '') == rel).firstOrNull;
    if (found == null) {
      say('이 폴더에서 실행 방법을 찾지 못했어요. 명령과 포트를 직접 적어 주세요');
      return;
    }
    final m = (ProjectConfig(services: [found]).toMap()['services'] as List).single as Map<String, Object?>;
    // 직접 적은 주소 응답·로그 글자 확인은 화면에서 다시 적을 칸이 없어 덮지 않는다
    final ownReady = !{null, 'none', 'port'}.contains((s['ready'] as Map?)?['type']);
    setState(() {
      for (final k in ['command', 'ports', if (!ownReady) 'ready']) {
        _put(s, k, m[k]);
      }
      _gen++;
    });
    say('폴더를 보고 명령·포트를 채웠어요.${ownReady ? ' 파일에 적힌 준비 확인은 그대로 뒀어요.' : ''} 확인한 뒤 [저장]을 눌러 주세요');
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
        _issues = [..._issues.where((i) => !_at(i.path, path))]; // 고친 칸의 안내는 지운다
      });

  /// 한 칸 입력. [path] 는 popoling.yaml 위치(예: `services[1].cwd`)라 그 위치의 문제가 칸 아래 보인다.
  /// [maxLength] 를 주면 칸 아래에 `0/30` 처럼 글자 수를 보이고 그 이상은 못 적게 한다.
  Widget _input(String path, Object? value, void Function(String) set, {String? hint, bool isMono = false, int maxLines = 1, int? maxLength, bool enabled = true}) =>
      TextFormField(
        key: ValueKey('$_gen:$path'),
        initialValue: _str(value),
        enabled: enabled,
        minLines: 1,
        maxLines: maxLines,
        maxLength: maxLength,
        onChanged: (v) => _edit(path, () => set(v)),
        style: isMono ? mono.copyWith(fontSize: 13) : const TextStyle(fontSize: 14),
        decoration: InputDecoration(isDense: true, border: const OutlineInputBorder(), hintText: hint, errorText: _errorAt(path), errorMaxLines: 4),
      );

  /// 기술 스택 검색 칸. 고르면 비워서 바로 다음 기술을 찾게 한다. 칸은 [Autocomplete] 가 갖고 있어 여기서 닫지 않는다.
  TextEditingController? _stackField;

  /// 이미 있는 기술을 다시 더하려 할 때 칸 아래에 보이는 안내. 다시 적기 시작하면 지운다.
  String? _stackNote;

  /// 기술 스택: 고른 기술은 칩으로, 아래 칸에서 검색해 더한다. 목록에 없으면 적고 Enter 로 더한다.
  Widget _stackEditor(Map<String, Object?> about, bool editable) {
    List<String> stack() => [for (final s in (about['stack'] as List?) ?? const []) '$s'];
    bool added(String name) => stack().any((s) => s.toLowerCase() == name.toLowerCase());
    Iterable<String> search(String text) {
      final q = text.trim().toLowerCase();
      if (q.isEmpty) return const [];
      final hits = [for (final k in knownStacks) if (k.toLowerCase().contains(q)) k];
      bool front(String k) => k.toLowerCase().startsWith(q);
      // 더할 수 있는 이름 중 앞부분이 맞는 것을 먼저 둬서 Enter 가 그것을 고르게 한다(Go 를 치면 Django 보다 Go).
      // 이미 더한 이름은 맨 아래에 "이미 추가됨"으로 보인다.
      return [
        ...hits.where((k) => !added(k) && front(k)),
        ...hits.where((k) => !added(k) && !front(k)),
        ...hits.where(added),
      ];
    }

    void add(String v) {
      final t = v.trim();
      _stackField?.clear();
      if (t.isEmpty) return;
      final name = knownStacks.firstWhere((k) => k.toLowerCase() == t.toLowerCase(), orElse: () => t); // 목록 표기로 맞춘다
      if (added(name)) {
        setState(() => _stackNote = '$name 은(는) 이미 추가되어 있어요');
        return;
      }
      _stackNote = null;
      _edit('about.stack', () => _put(about, 'stack', [...stack(), name]));
    }

    final now = stack();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [
      if (editable)
        Align(alignment: Alignment.centerLeft, child: Autocomplete<String>(
          key: ValueKey('$_gen:about.stack'),
          optionsBuilder: (v) => search(v.text),
          onSelected: add,
          optionsViewBuilder: (context, onSelected, options) {
            final highlighted = AutocompleteHighlightedOption.of(context);
            return Align(
              alignment: Alignment.topLeft,
              child: Material(
                elevation: 4,
                borderRadius: BorderRadius.circular(8),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 240, maxWidth: 360),
                  child: ListView(shrinkWrap: true, padding: const EdgeInsets.symmetric(vertical: 4), children: [
                    for (final (i, o) in options.indexed)
                      added(o)
                          ? ListTile(
                              dense: true,
                              enabled: false,
                              title: Text(o, style: const TextStyle(fontSize: 14)),
                              trailing: const Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: [
                                Icon(Icons.check, size: 15, color: C.muted),
                                Text('이미 추가됨', style: TextStyle(fontSize: 12.5, color: C.muted)),
                              ]),
                            )
                          : ListTile(dense: true, selected: i == highlighted, title: Text(o, style: const TextStyle(fontSize: 14)), onTap: () => onSelected(o)),
                  ]),
                ),
              ),
            );
          },
          fieldViewBuilder: (context, controller, focus, submit) {
            _stackField = controller;
            final field = TextField(
              controller: controller,
              focusNode: focus,
              onChanged: (_) {
                if (_stackNote != null) setState(() => _stackNote = null);
              },
              onSubmitted: (v) {
                final exact = [...knownStacks, ...stack()].any((k) => k.toLowerCase() == v.trim().toLowerCase());
                if (exact || search(v).isEmpty) {
                  add(v); // 이름을 다 적었으면 그 이름(이미 있으면 안내), 목록에 없으면 적은 그대로
                } else {
                  submit(); // 목록에서 맨 위(강조된) 이름을 고른다
                }
                focus.requestFocus();
              },
              style: const TextStyle(fontSize: 14),
              decoration: InputDecoration(
                isDense: true,
                border: const OutlineInputBorder(),
                prefixIcon: const Icon(Icons.search, size: 18),
                // 아이콘 기본 자리(48)가 칸을 다른 입력칸보다 키워서 줄인다
                prefixIconConstraints: const BoxConstraints(minWidth: 36),
                hintText: '기술 이름을 검색해 주세요',
              ),
            );
            // 목록에 없는 기술은 적은 그대로 [직접 추가]로 더한다(Enter 도 같다). 비어 있으면 누를 수 없다.
            // 버튼은 칸 높이에 맞춰 늘린다. 그래서 안내·오류 글자는 칸 안이 아니라 아래([_stackEditor])에 둔다
            return IntrinsicHeight(
                child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [
              // 좁은 창에서는 버튼 자리를 남기고 칸이 줄어든다
              Flexible(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 260), child: field)),
              ValueListenableBuilder(
                valueListenable: controller,
                builder: (context, v, _) => Btn('직접 추가', key: const ValueKey('stack-add'), icon: Icons.add, onPressed: v.text.trim().isEmpty ? null : () {
                  add(v.text);
                  focus.requestFocus();
                }),
              ),
            ]));
          },
        )),
      if (_stackNote case final note?) Text(note, style: const TextStyle(fontSize: 12, color: C.muted)),
      _errorText(_errorAt('about.stack')),
      if (now.isNotEmpty)
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final s in now)
            InputChip(
              label: Text(s),
              deleteButtonTooltipMessage: '$s 빼기',
              onDeleted: editable ? () => _edit('about.stack', () => _put(about, 'stack', [...now.where((x) => x != s)])) : null,
            ),
        ]),
    ]);
  }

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
            '앱 밖에서 popoling.yaml 이 바뀌었어요. 다시 불러오면 새 내용이 보여요. 실행 중인 항목에는 다음 시작부터 새 설정을 써요.',
            style: TextStyle(fontSize: 14, color: C.warn.$2),
          ),
        ),
      if (p.configIssues.any((i) => i.isUnconfirmedCommands) && p.config != null)
        // 오류나 경고가 아니라 사용자 확인을 기다리는 단계라 노란색 경고 대신 파란 확인 모양으로 보인다
        Notice(
          bg: C.remote.$1,
          border: const Color(0xFFD9E2FF),
          icon: Icons.fact_check_outlined,
          iconColor: C.remote.$2,
          trailing: [Btn('확인하고 실행 허용', small: true, primary: true, onPressed: _confirming ? null : _confirmCommands)],
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
            Text('처음 실행하거나 명령이 바뀌었어요. 아래 명령을 확인한 뒤 [확인하고 실행 허용]을 눌러 주세요.',
                style: TextStyle(fontSize: 14, color: C.remote.$2, height: 1.5)),
            if (_commit case final c?)
              Text(configCommitNote(c),
                  style: TextStyle(fontSize: 12.5, color: C.remote.$2, height: 1.5)),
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
                i.line != null ? '${i.line}번째 줄: ${i.message}' : (i.path.isEmpty ? i.message : '${whereInConfig(i.path)}: ${i.message}'),
                style: TextStyle(fontSize: 13, color: C.bad.$2),
              ),
          ]),
        ),
      Panel(
        title: '소개',
        subtitle: '실제 폴더 이름은 바꾸지 않음',
        actions: [_foldButton('about')],
        padding: _folded.contains('about') ? foldedPadding : const EdgeInsets.all(20),
        child: _folded.contains('about') ? foldedBody : Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 16, children: [
          LayoutBuilder(builder: (context, box) {
            final name = ('프로젝트 명', _narrow(360, _input('name', _name, (v) => _name = v, hint: '포폴링에서 보일 이름', maxLength: nameMaxLength, enabled: editable)));
            final summary = (
              '프로젝트 소개',
              // 프로젝트 화면 머리의 소개 폭(640)과 같아서, 여기서 3줄이면 머리에서도 3줄이다
              _narrow(640, _input('about.summary', about['summary'], (v) => _put(about, 'summary', v.trim()),
                  hint: '어떤 프로젝트인지 적어 주세요', maxLines: 3, maxLength: summaryMaxLength, enabled: editable)),
            );
            final stack = ('기술 스택', _stackEditor(about, editable));
            final memo = (
              '메모',
              _narrow(640, _input('about.memo', about['memo'], (v) => _put(about, 'memo', v.trim()),
                  hint: '이 프로젝트에 대해 남길 메모. 비밀값은 적지 마세요', maxLines: 3, maxLength: memoMaxLength, enabled: editable)),
            );
            final repo = (
              '저장소',
              _narrow(640, _input('about.links.repo', links?['repo'], (v) {
                final l = {...?links};
                _put(l, 'repo', v.trim());
                _put(about, 'links', l.isEmpty ? null : l);
              }, hint: 'https://github.com/...', enabled: editable)),
            );
            final file = ('설정 파일', _configFileLink(p));
            // 넓으면 2단(왼쪽 이름·소개, 오른쪽 기술·저장소)으로 둬서 칸이 왼쪽에만 몰려 오른쪽이 비지 않게 한다
            if (box.maxWidth < 900) return KeyValues([name, summary, stack, memo, repo, file]);
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 10, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 32, children: [
                Expanded(child: KeyValues([name, summary])),
                Expanded(child: KeyValues([stack, repo])),
              ]),
              KeyValues([memo, file]),
            ]);
          }),
          if (editable) _saveBar('about'),
        ]),
      ),
      _servicesPanel(editable),
      _requiresPanel(editable),
    ]);
  }

  /// 설정 파일 경로. 열 수 있으면 누르면 기본 프로그램으로 여는 밑줄 링크로 보인다.
  /// 고를 수 있는 글자(SelectableText)는 마우스를 입력 커서로 바꿔서 링크로 안 보여 일반 글자로 둔다.
  Widget _configFileLink(Project p) {
    final path = '${p.folderPath}/${FileProjectRepository.configFileName}';
    if (widget.openFile == null) return SelectableText(path, style: mono.copyWith(fontSize: 13));
    return Align(
      alignment: Alignment.centerLeft,
      child: Tooltip(
        message: '눌러서 파일 열기',
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            key: const ValueKey('config-file-link'),
            onTap: _openConfigFile,
            child: Text(path, style: mono.copyWith(fontSize: 13, color: C.primary, decoration: TextDecoration.underline, decorationColor: C.primary)),
          ),
        ),
      ),
    );
  }

  Future<void> _openConfigFile() async {
    final p = _project!;
    String message;
    try {
      await widget.openFile!('${p.folderPath}/${FileProjectRepository.configFileName}');
      return;
    } on Object {
      message = '파일을 열지 못했어요. 직접 열어 주세요: ${p.folderPath}/${FileProjectRepository.configFileName}';
    }
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _servicesPanel(bool editable) {
    final services = _services;
    return Panel(
      title: services.isEmpty ? '실행 항목' : '실행 항목 · ${services.length}',
      padding: _folded.contains('services') ? foldedPadding : EdgeInsets.only(top: 12, bottom: editable ? 12 : 0),
      actions: [
        if (editable) Btn('항목 추가', small: true, icon: Icons.add, onPressed: _analyzingCwd == null ? _addServiceFromFolder : null),
        _foldButton('services'),
      ],
      child: _folded.contains('services') ? foldedBody : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (services.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            // 빈 상태에서 무엇을 하면 되는지 알려 준다(#56). 파일을 못 읽었으면 [항목 추가] 도 없으므로 뒷말은 뺀다
            child: Text(editable ? '실행 방법이 아직 없어요. [항목 추가]로 직접 적을 수 있어요. 실행할 폴더를 고르면 명령과 포트를 찾아 줘요.' : '실행 방법이 아직 없어요', style: const TextStyle(fontSize: 14)),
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
                    child: _cells(const Text('이름'), const Text('종류'), const Text('실행 명령'), const Text('포트'), const Text('시작 순서'), header: true, editable: editable),
                  ),
                  for (final (i, s) in services.indexed) _serviceRow(i, s as Map<String, Object?>, editable),
                ]),
              ),
            );
          }),
        // 항목을 다 빼도 저장할 수 있게 빈 상태에서도 둔다
        if (editable) Padding(padding: const EdgeInsets.fromLTRB(20, 12, 20, 0), child: _saveBar('services')),
      ]),
    );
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
                editable: editable,
                // [저장] 전에는 [취소]로 되돌릴 수 있다
                remove: IconButton(
                  tooltip: '이 항목 빼기',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(width: 32, height: 32),
                  icon: const Icon(Icons.delete_outline, size: 18, color: C.muted),
                  onPressed: () => setState(() {
                    _services.removeAt(i);
                    _open = null;
                    _gen++;
                  }),
                ),
              ),
            ),
          ),
        ),
        if (open) Padding(padding: const EdgeInsets.fromLTRB(32, 12, 20, 16), child: _serviceEditor(i, s, editable)),
      ]),
    );
  }

  /// 고급 설정(비밀값 파일·중지 대기)을 펼쳤는지. 항목 Map 마다 기억하고, 없으면 값이 있을 때만 펼친다.
  final _advancedOpen = <Map<String, Object?>, bool>{};

  Widget _serviceEditor(int i, Map<String, Object?> s, bool editable) {
    final readyTimeout = (s['ready'] as Map?)?['timeout'];
    final advanced = _advancedOpen[s] ?? (s['envFile'] != null || s['stopTimeout'] != null || readyTimeout != null);
    final p = 'services[$i]';
    final type = s['type'];
    Widget input(String key, void Function(String) set, {String? hint, bool isMono = true}) =>
        _input('$p.$key', s[key], set, hint: hint, isMono: isMono, enabled: editable);
    return KeyValues([
      ('이름', input('id', (v) => _put(s, 'id', v.trim()), hint: '영문·숫자·-·_ 만 써요', isMono: false)),
      if (type == 'process') ...[
        ('실행 명령', _commandEditor(p, s, editable)),
        (
          '실행할 폴더',
          Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
            Expanded(
                child: _input('$p.cwd', s['cwd'] ?? '.', (v) => _put(s, 'cwd', v.trim() == '.' ? null : v.trim()),
                    hint: '프로젝트 폴더 기준. 예: ./backend', isMono: true, enabled: editable)),
            if (editable)
              // 프로젝트 전체를 분석해 몇 초 걸릴 수 있어, 그동안 버튼 자리에 로딩을 보인다(또 누르지 않게)
              identical(_analyzingCwd, s)
                  ? const Padding(padding: EdgeInsets.only(top: 6), child: Loading('폴더를 분석하는 중이에요…', 24))
                  : Btn('폴더 고르기', key: ValueKey('pick-cwd-$i'), icon: Icons.folder_open, onPressed: _analyzingCwd == null ? () => _pickCwd(i, s) : null),
          ]),
        ),
      ],
      if (type == 'compose') ('Docker Compose 파일', input('file', (v) => _put(s, 'file', v.trim()), hint: '예: ./docker-compose.yml')),
      if (type != 'remote') ('포트', input('ports', (v) => _put(s, 'ports', [for (final x in _split(v)) _num(x)]), hint: '쉼표로 나눠요. 예: 8080, 8081')),
      ('먼저 시작할 항목', _dependsEditor(i, s, editable)),
      // 프로세스·Docker 는 포트가 있으면 "포트가 열리면 준비 완료"로 저장할 때 자동으로 정한다([_autoReady]). 원격은 연결할 곳이 필요해 칸을 둔다
      if (type == 'remote') ('준비 확인', _readyEditor(p, s, editable)),
      if (type == 'process' || type == 'compose') ...[
        // 대부분 손댈 일이 없어 접어 둔다. 값이 적혀 있으면 처음부터 펼친다
        (
          '',
          Align(
            alignment: Alignment.centerLeft,
            child: Btn('고급 설정', key: ValueKey('advanced-$i'), small: true, ghost: true, icon: advanced ? Icons.expand_more : Icons.chevron_right,
                onPressed: () => setState(() => _advancedOpen[s] = !advanced)),
          ),
        ),
        if (advanced) ...[
          // 준비 시간 초과 안내의 [준비 조건 바꾸기]가 여기로 온다. 준비 확인이 없으면 저장할 때 [_autoReady] 가 종류를 채운다
          (
            '준비 대기',
            _input('$p.ready.timeout', readyTimeout, (v) {
              final ready = (s['ready'] as Map?)?.cast<String, Object?>() ?? <String, Object?>{};
              _put(ready, 'timeout', v.trim().isEmpty ? null : _num(v));
              _put(s, 'ready', ready.isEmpty ? null : ready);
            }, hint: '초. 이 시간 안에 준비되지 않으면 알려요. 비우면 60초', enabled: editable),
          ),
          if (type == 'process') ...[
            ('비밀값 파일', input('envFile', (v) => _put(s, 'envFile', v.trim()), hint: '.env 파일 경로. 내용은 읽지 않아요')),
            ('중지 대기', input('stopTimeout', (v) => _put(s, 'stopTimeout', v.trim().isEmpty ? null : _num(v)), hint: '초. 비우면 10초', isMono: false)),
          ],
        ],
      ],
    ]);
  }

  /// 명령은 한 줄로 적고 [splitCommand] 로 나눠 단어 목록으로 저장한다. 셸을 거치지 않으므로 `&&`·`|` 는 동작하지 않는다.
  /// 칸 아래에 없는 파일 경고와 폴더를 보고 찾은 추천 명령을 둔다.
  Widget _commandEditor(String p, Map<String, Object?> s, bool editable) {
    final words = [for (final w in (s['command'] as List?) ?? const []) '$w'];
    final dir = _cwdPath(s);
    final suggestions = editable && dir != null
        ? [for (final c in _suggestCache[dir] ??= suggestCommands(dir, root: _project!.folderPath)) if (joinCommand(c.command) != joinCommand(words)) c]
        : const <({List<String> command, String why})>[];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [
      _input('$p.command', joinCommand(words), (v) => s['command'] = splitCommand(v),
          hint: '예: npm run dev · 띄어쓰기가 든 단어는 "따옴표"로 묶어요', isMono: true, enabled: editable),
      for (final w in commandWarnings(_project!.folderPath, '${s['cwd'] ?? '.'}', words))
        Row(spacing: 6, children: [
          Icon(Icons.warning_amber_rounded, size: 16, color: C.warn.$2),
          Expanded(child: Text(w, style: TextStyle(fontSize: 12.5, color: C.warn.$2))),
        ]),
      if (suggestions.isNotEmpty) _suggestionBox(p, s, suggestions),
    ]);
  }

  /// "이 폴더에서 찾은 실행 방법": 명령과 그렇게 고른 이유를 한 줄씩, 오른쪽에 [쓰기].
  Widget _suggestionBox(String p, Map<String, Object?> s, List<({List<String> command, String why})> suggestions) => Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 8),
        decoration: BoxDecoration(color: C.remote.$1, border: Border.all(color: const Color(0xFFD9E2FF)), borderRadius: BorderRadius.circular(10)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 4, children: [
          Row(spacing: 6, children: [
            Icon(Icons.auto_awesome, size: 16, color: C.remote.$2),
            Text('이 폴더에서 찾은 실행 방법', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: C.remote.$2)),
          ]),
          for (final c in suggestions)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(spacing: 10, children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
                    Text(joinCommand(c.command), style: mono.copyWith(fontSize: 13, color: C.text, fontWeight: FontWeight.w600)),
                    Text(c.why, style: const TextStyle(fontSize: 12, color: C.text2)),
                  ]),
                ),
                Btn('쓰기', key: ValueKey('use-${joinCommand(c.command)}'), small: true, onPressed: () => _edit(p, () {
                  s['command'] = c.command;
                  _gen++;
                })),
              ]),
            ),
        ]),
      );

  /// 폴더별 추천 명령. 폴더 안 파일을 읽어 만들어서 한 번만 계산한다.
  final _suggestCache = <String, List<({List<String> command, String why})>>{};

  /// 항목의 실행할 폴더 실제 경로. 프로젝트 폴더나 그 폴더가 없으면(데모 모드 등) null.
  String? _cwdPath(Map<String, Object?> s) {
    final path = '${_project!.folderPath}/${s['cwd'] ?? '.'}';
    return Directory(path).existsSync() ? path : null;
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
        child: ChoiceDropdown<String>(
          value: allowed.contains(type) ? type : null, // 원격 항목은 none 이 없어 처음엔 비워 둔다
          hint: '확인 방법을 골라 주세요',
          items: [for (final t in allowed) (t, _readyLabels[t]!)],
          tooltip: '준비 확인 방법',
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
            _folded.remove('requires');
            reqs.add(<String, Object?>{});
            _gen++;
          })),
        _foldButton('requires'),
      ],
      padding: _folded.contains('requires') ? foldedPadding : const EdgeInsets.all(20),
      child: _folded.contains('requires') ? foldedBody : Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [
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
        if (editable) _saveBar('requires'),
      ]),
    );
  }

  /// 실행 항목 표의 한 줄(머리줄과 내용 줄이 같은 칸 폭을 쓴다). 가로 스크롤은 표 전체를 감싼 [_servicesPanel] 이 맡는다.
  /// [editable] 이면 맨 끝에 빼기 아이콘 칸을 둔다(머리줄은 빈 칸이라 칸 폭이 맞는다).
  Widget _cells(Widget name, Widget kind, Widget command, Widget port, Widget order,
          {bool header = false, bool open = false, bool editable = false, Widget? remove}) =>
      DefaultTextStyle.merge(
        style: header ? const TextStyle(fontSize: 12.5, color: C.muted, fontWeight: FontWeight.w500) : null,
        child: Row(spacing: 12, children: [
          SizedBox(width: 20, child: header ? null : Icon(open ? Icons.expand_more : Icons.chevron_right, size: 18, color: C.muted)),
          SizedBox(width: 100, child: name),
          SizedBox(width: 100, child: Align(alignment: Alignment.centerLeft, child: kind)),
          Expanded(child: command),
          SizedBox(width: 70, child: port),
          SizedBox(width: 130, child: order),
          if (editable) SizedBox(width: 32, child: remove),
        ]),
      );
}

extension on String {
  String? get emptyToNull => isEmpty ? null : this;
}

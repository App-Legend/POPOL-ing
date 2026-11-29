import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:popoling_core/contracts.dart';
import 'package:yaml/yaml.dart';
import 'package:yaml_edit/yaml_edit.dart';

import 'schema_config_validator.dart';

/// popoling.yaml 동기화(FR-13)와 실행할 명령 확인(§8). 설정 탭이 쓴다.
abstract interface class ConfigFileSync {
  /// 앱 밖에서 popoling.yaml 이 바뀌어 지금 불러온 설정과 달라지면, 새로 읽은 프로젝트를 알린다.
  Stream<Project> watchOutsideChanges(String id);

  /// popoling.yaml 을 다시 읽어 목록에 반영한다. 실행 중인 항목은 다음 시작 때부터 새 설정을 쓴다.
  Future<Project> reloadConfig(String id);

  /// 사용자가 [seen] 의 명령을 보고 확인했다고 기록한다. 명령이 바뀌기 전까지 다시 묻지 않는다.
  /// 그사이 명령이 바뀌었으면 기록하지 않고 [PopolingException].
  Future<Project> confirmCommands(Project seen);
}

/// 명령을 확인받지 않았을 때 [Project.configIssues] 에 담는 문제. 실행기는 설정 문제가 있으면 실행하지 않는다.
const unconfirmedCommands = ConfigIssue(path: '', message: '실행할 명령을 아직 확인하지 않았어요. [설정] 탭에서 명령을 확인해 주세요.');

bool isUnconfirmedCommands(ConfigIssue i) => i.path.isEmpty && i.message == unconfirmedCommands.message;

/// 확인받아야 하는 내용(명령·작업 폴더·환경변수·.env 파일·Compose 파일). 실행할 항목이 없으면 빈 글자.
String commandsKey(ProjectConfig? config) {
  final services = config?.services ?? const <ServiceConfig>[];
  if (services.isEmpty) return '';
  return jsonEncode([
    for (final s in services)
      switch (s) {
        ProcessService(:final id, :final command, :final cwd, :final env, :final envFile) =>
          {'id': id, 'command': command, 'cwd': cwd, 'env': env, 'envFile': envFile},
        ComposeService(:final id, :final file, :final services) => {'id': id, 'file': file, 'services': services},
        RemoteService(:final id) => {'id': id},
      },
  ]);
}

/// [ProjectRepository] 의 진짜 구현.
///
/// 등록 목록(ID·이름·폴더·등록 시각)은 앱 데이터 폴더의 JSON 파일 하나에 두고,
/// 각 프로젝트의 설정은 그 폴더의 popoling.yaml 에서 읽는다. 폴더와 popoling.yaml 은 지우지 않는다.
class FileProjectRepository implements ProjectRepository, ConfigFileSync {
  /// [listFile] 은 등록 목록 파일을 돌려준다. 처음 쓸 때 한 번만 부른다.
  FileProjectRepository(this._listFile, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  static const configFileName = 'popoling.yaml';

  final Future<File> Function() _listFile;
  final DateTime Function() _clock;
  final List<StreamController<List<Project>>> _watchers = [];
  Future<List<Project>>? _loading;

  /// 앱이 popoling.yaml 을 저장하는 중인 프로젝트 ID. 이때 생긴 파일 변경은 앱 밖의 변경이 아니다.
  final Set<String> _savingConfig = {};

  /// 프로젝트 ID → 사용자가 확인한 [commandsKey]. 목록 파일에 함께 저장한다.
  final Map<String, String> _confirmed = {};

  @override
  Future<List<Project>> listProjects() async => List.unmodifiable(await _projects());

  @override
  Stream<List<Project>> watchProjects() {
    late final StreamController<List<Project>> controller;
    controller = StreamController(
      onListen: () {
        // 먼저 등록해 첫 목록을 읽는 사이의 변경도 놓치지 않는다.
        _watchers.add(controller);
        listProjects().then(controller.add, onError: controller.addError);
      },
      onCancel: () => _watchers.remove(controller),
    );
    return controller.stream;
  }

  @override
  Future<Project> getProject(String id) async {
    final projects = await _projects();
    return projects[_indexOf(projects, id)];
  }

  @override
  Future<Project> addProject(String folderPath, {String? name}) async {
    final projects = await _projects();
    if (!await Directory(folderPath).exists()) {
      throw FolderNotFoundException(folderPath);
    }
    for (final p in projects) {
      if (p.folderPath == folderPath) {
        throw ProjectAlreadyRegisteredException(folderPath, projectId: p.id);
      }
    }
    final folderName = _folderName(folderPath);
    final project = await withFolderConfig(Project(
      id: _newId(projects, folderName),
      name: (name == null || name.trim().isEmpty) ? folderName : name.trim(),
      folderPath: folderPath,
      registeredAt: _clock(),
    ));
    // 프로젝트 추가 화면이 등록 전에 명령을 확인받는다.
    _confirmed[project.id] = commandsKey(project.config);
    await _save([...projects, project]);
    projects.add(project);
    _notify(projects);
    return project;
  }

  @override
  Future<Project> updateProject(Project project) async {
    final projects = await _projects();
    final i = _indexOf(projects, project.id);
    final before = projects[i];
    final config = project.config;
    if (config != null && before.config == null && before.configIssues.isNotEmpty) {
      // 읽지 못한 설정 위에 새 설정을 쓰면 services 등 원래 내용이 지워진다. 파일을 먼저 고치게 한다.
      throw PopolingException('popoling.yaml 에 문제가 있어 저장하지 않았어요. 파일을 먼저 고쳐 주세요.');
    }
    var updated = before.copyWith(name: project.name);
    if (config != null) {
      final issues = const SchemaConfigValidator().validate(config);
      if (issues.isNotEmpty) throw ConfigFormatException(issues);
      updated = Project(
          id: before.id, name: updated.name, folderPath: before.folderPath, registeredAt: before.registeredAt, category: before.category, config: config);
    }
    // 확인받은 명령이었으면 앱에서 고친 명령은 사용자가 직접 적은 것이라 확인된 것으로 둔다.
    // 확인받지 않은 채였으면 메모만 저장해도 확인한 것이 되지 않게 그대로 둔다.
    final wasConfirmed = !before.configIssues.any(isUnconfirmedCommands);
    final confirmedBefore = _confirmed[before.id];
    if (wasConfirmed) _confirmed[before.id] = commandsKey(updated.config);
    updated = _checked(updated);

    // 설정 파일을 먼저 저장하고, 성공하면 목록 파일을 바꾼다. 설정 저장이 실패하면 목록은 바꾸지 않는다.
    _savingConfig.add(project.id);
    try {
      await _saveConfig(before.config, updated);
      final next = [...projects]..[i] = updated;
      await _save(next);
      projects[i] = updated;
    } catch (_) {
      _restoreConfirmed(before.id, confirmedBefore);
      rethrow;
    } finally {
      _savingConfig.remove(project.id);
    }
    _notify(projects);
    return updated;
  }

  @override
  Future<Project> confirmCommands(Project seen) async {
    final projects = await _projects();
    final i = _indexOf(projects, seen.id);
    final current = projects[i];
    final key = commandsKey(current.config);
    if (key != commandsKey(seen.config)) {
      throw PopolingException('그사이 popoling.yaml 의 명령이 바뀌었어요. 다시 불러온 뒤 확인해 주세요.');
    }
    final confirmedBefore = _confirmed[seen.id];
    _confirmed[seen.id] = key;
    final updated = current.copyWith(configIssues: [...current.configIssues.where((i) => !isUnconfirmedCommands(i))]);
    try {
      await _save([...projects]..[i] = updated);
    } catch (_) {
      _restoreConfirmed(seen.id, confirmedBefore);
      rethrow;
    }
    projects[i] = updated;
    _notify(projects);
    return updated;
  }

  void _restoreConfirmed(String id, String? value) => value == null ? _confirmed.remove(id) : _confirmed[id] = value;

  /// 확인받은 명령과 다르면 [unconfirmedCommands] 를 붙인다.
  Project _checked(Project p) {
    final issues = [...p.configIssues.where((i) => !isUnconfirmedCommands(i))];
    final key = commandsKey(p.config);
    if (key.isNotEmpty && key != _confirmed[p.id]) issues.add(unconfirmedCommands);
    return p.copyWith(configIssues: issues);
  }

  @override
  Stream<Project> watchOutsideChanges(String id) {
    // async* 로 쓰면 폴더 변경을 기다리는 동안 구독 취소가 끝나지 않아 StreamController 로 만든다.
    StreamSubscription<FileSystemEvent>? files;
    var cancelled = false;
    late final StreamController<Project> out;
    Future<void> check() async {
      try {
        if (await _outsideChange(id) case final fresh? when !out.isClosed) out.add(fresh);
      } on ProjectNotFoundException {
        await files?.cancel(); // 목록에서 뺐으면 더 지켜볼 것이 없다
        if (!out.isClosed) await out.close();
      } catch (e) {
        if (!out.isClosed) out.addError(e);
      }
    }

    out = StreamController(
      onListen: () async {
        try {
          final folder = (await getProject(id)).folderPath;
          if (cancelled) return;
          // 파일을 바꿔 끼우며 저장하는 편집기도 있어, 파일 대신 폴더를 지켜본다.
          files = Directory(folder).watch().where(_touchesConfig).listen((_) {
            if (!_savingConfig.contains(id)) check();
          }, onError: out.addError);
          await check(); // 듣기 전에 이미 바뀌어 있었어도 알린다(홈에 있을 때 고친 경우)
        } catch (e) {
          if (!out.isClosed) out.addError(e);
        }
      },
      onCancel: () {
        cancelled = true;
        return files?.cancel();
      },
    );
    return out.stream;
  }

  /// 파일에서 새로 읽은 설정이 지금 불러온 것과 다르면 새 프로젝트를, 같으면 null 을 돌려준다.
  Future<Project?> _outsideChange(String id) async {
    final loaded = await getProject(id);
    final fresh = await _reread(loaded);
    return _sameConfig(loaded, fresh) ? null : fresh;
  }

  @override
  Future<Project> reloadConfig(String id) async {
    final fresh = await _reread(await getProject(id));
    final projects = await _projects();
    projects[_indexOf(projects, id)] = fresh;
    _notify(projects);
    return fresh;
  }

  /// 이름·폴더는 그대로 두고 popoling.yaml 만 새로 읽는다.
  Future<Project> _reread(Project p) async => _checked(await withFolderConfig(
      Project(id: p.id, name: p.name, folderPath: p.folderPath, registeredAt: p.registeredAt, category: p.category)));

  static bool _touchesConfig(FileSystemEvent e) =>
      _isConfigPath(e.path) || (e is FileSystemMoveEvent && e.destination != null && _isConfigPath(e.destination!));

  static bool _isConfigPath(String path) => path.split(RegExp(r'[\\/]')).last == configFileName;

  static bool _sameConfig(Project a, Project b) =>
      _same(a.config?.toMap(), b.config?.toMap()) &&
      _same([for (final i in a.configIssues) '$i'], [for (final i in b.configIssues) '$i']);

  /// 수정한 설정을 그 폴더의 popoling.yaml 에 저장한다. 설정이 없으면 쓰지 않는다.
  /// 원자적 저장: 임시 파일에 다 쓴 뒤 바꿔 끼워, 쓰다가 멈춰도 원본을 잃지 않는다.
  /// 기존 파일이 있으면 [before] 와 달라진 값만 고쳐 주석·형식·모르는 값을 그대로 둔다.
  Future<void> _saveConfig(ProjectConfig? before, Project project) async {
    final config = project.config;
    if (config == null) return;
    final file = File('${project.folderPath}${Platform.pathSeparator}$configFileName');
    await file.parent.create(recursive: true);

    final exists = await file.exists();
    final doc = YamlEditor(exists ? await file.readAsString() : '');
    if (exists && before != null) {
      _applyChanges(doc, const [], before.toMap(), config.toMap());
    } else {
      doc.update(const [], config.toMap()); // 새 파일은 빈 문서에서 시작해 여러 줄 YAML 이 된다
    }
    final content = doc.toString();

    final temp = File('${file.path}.tmp');
    try {
      await temp.writeAsString(content, flush: true);
      await temp.rename(file.path);
    } on FileSystemException {
      if (await temp.exists()) await temp.delete(); // 지우다 실패해 원래 오류를 가리지 않게
      rethrow;
    }
  }

  /// [before] 와 [after] 가 다른 곳만 [doc] 에 고친다. 맵은 키마다 내려가고, 목록·값은 통째로 바꾼다.
  static void _applyChanges(YamlEditor doc, List<Object> path, Object? before, Object? after) {
    if (before is Map && after is Map) {
      for (final key in {...before.keys, ...after.keys}) {
        final at = [...path, key as Object];
        final inFile = _hasKey(doc, path, key);
        if (!after.containsKey(key)) {
          if (inFile) doc.remove(at);
        } else if (!inFile) {
          doc.update(at, after[key]);
        } else {
          _applyChanges(doc, at, before[key], after[key]);
        }
      }
    } else if (!_same(before, after)) {
      doc.update(path, after);
    }
  }

  static bool _hasKey(YamlEditor doc, List<Object> path, Object key) {
    final parent = doc.parseAt(path, orElse: () => wrapAsYamlNode(null));
    return parent is YamlMap && parent.containsKey(key);
  }

  static bool _same(Object? a, Object? b) {
    if (a is Map && b is Map) return a.length == b.length && a.keys.every((k) => b.containsKey(k) && _same(a[k], b[k]));
    if (a is List && b is List) return a.length == b.length && [for (var i = 0; i < a.length; i++) i].every((i) => _same(a[i], b[i]));
    return a == b;
  }

  @override
  Future<void> removeProject(String id) async {
    final projects = await _projects();
    final i = _indexOf(projects, id);
    await _save([...projects]..removeAt(i)); // 목록 파일에서만 뺀다. 폴더는 건드리지 않는다.
    projects.removeAt(i);
    _confirmed.remove(id);
    _notify(projects);
  }

  Future<List<Project>> _projects() => _loading ??= _load();

  Future<List<Project>> _load() async {
    final file = await _listFile();
    if (!await file.exists()) {
      return [];
    }
    final List<Object?> raw;
    try {
      raw = jsonDecode(await file.readAsString()) as List<Object?>;
    } on FormatException {
      // 덮어쓰면 등록 목록을 잃으므로 고치지 않고 알린다.
      throw PopolingException('등록한 프로젝트 목록 파일을 읽지 못했어요: ${file.path}');
    } on TypeError {
      throw PopolingException('등록한 프로젝트 목록 파일을 읽지 못했어요: ${file.path}');
    }
    final projects = <Project>[];
    for (final item in raw.cast<Map<String, Object?>>()) {
      final id = item['id']! as String;
      // 이 칸이 없는 목록(명령 확인 전 버전)은 처음 실행 전에 한 번 확인받는다.
      if (item['confirmedCommands'] case final String key) _confirmed[id] = key;
      projects.add(_checked(await withFolderConfig(Project(
        id: id,
        name: item['name']! as String,
        folderPath: item['folderPath']! as String,
        registeredAt: DateTime.parse(item['registeredAt']! as String),
      ))));
    }
    return projects;
  }

  /// 임시 파일에 다 쓴 뒤 바꿔 끼워, 쓰다가 멈춰도 기존 목록이 깨지지 않게 한다.
  Future<void> _save(List<Project> projects) async {
    final file = await _listFile();
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(jsonEncode([
      for (final p in projects)
        {
          'id': p.id,
          'name': p.name,
          'folderPath': p.folderPath,
          'registeredAt': p.registeredAt.toIso8601String(),
          if (_confirmed[p.id] case final String key) 'confirmedCommands': key
        },
    ]), flush: true);
    await temp.rename(file.path);
  }

  /// 폴더의 popoling.yaml 을 읽어 붙인다. 없으면 설정 없음, 형식이 틀리면 문제 목록에 담는다(등록은 된다).
  /// 항목끼리의 관계(순환 의존·중복 id·없는 의존 대상)도 검사해, 문제가 있으면 설정과 함께 담는다(AT-10).
  /// 프로젝트 추가 화면이 등록 전에 실행할 명령을 보여 줄 때도 쓴다.
  static Future<Project> withFolderConfig(Project project) async {
    final file = File('${project.folderPath}${Platform.pathSeparator}$configFileName');
    if (!await file.exists()) {
      return project;
    }
    final YamlNode doc;
    try {
      doc = loadYamlNode(await file.readAsString(), sourceUrl: file.uri);
    } on YamlException catch (e) {
      return project.copyWith(configIssues: [
        ConfigIssue(path: '', message: _yamlMessage(e.message), line: e.span == null ? null : e.span!.start.line + 1),
      ]);
    } on FileSystemException catch (e) {
      return project.copyWith(configIssues: [
        ConfigIssue(path: '', message: 'popoling.yaml 을 열지 못했어요: ${e.message}'),
      ]);
    }
    if (doc is! YamlMap) {
      return project.copyWith(configIssues: const [
        ConfigIssue(path: '', message: 'popoling.yaml 의 맨 위는 "이름: 값" 형태여야 해요.', line: 1),
      ]);
    }
    try {
      final config = ProjectConfig.fromMap(doc);
      return project.copyWith(config: config, configIssues: _withLines(doc, const SchemaConfigValidator().validate(config)));
    } on ConfigFormatException catch (e) {
      return project.copyWith(configIssues: _withLines(doc, e.issues));
    }
  }

  /// YAML 문법 오류(영어 원문)를 쉬운 한국어로 바꾼다. 모르는 오류는 확인할 곳을 알려 준다.
  static String _yamlMessage(String raw) {
    final m = raw.toLowerCase();
    if (m.contains("']'")) return "목록을 닫는 ']' 가 없어요.";
    if (m.contains("'}'")) return "묶음을 닫는 '}' 가 없어요.";
    if (m.contains('duplicate mapping key')) return '같은 이름이 두 번 적혀 있어요. 하나만 남겨 주세요.';
    if (m.contains('tab')) return '들여쓰기에 탭을 썼어요. 띄어쓰기로 바꿔 주세요.';
    if (m.contains('mapping values are not allowed')) return "':' 위치나 들여쓰기가 맞지 않아요.";
    if (m.contains('end of file')) return '파일이 중간에 끝났어요. 닫지 않은 따옴표나 괄호가 있는지 확인해 주세요.';
    return '형식이 맞지 않아요. 들여쓰기·따옴표·괄호를 확인해 주세요.';
  }

  /// 줄 번호가 없는 문제에 [ConfigIssue.path] 가 가리키는 곳의 줄 번호를 붙인다.
  /// 가리키는 값이 파일에 없으면(빠진 필수값 등) 그 위쪽에서 찾은 곳의 줄을 쓴다.
  static List<ConfigIssue> _withLines(YamlMap doc, List<ConfigIssue> issues) => [
        for (final i in issues)
          i.line != null || i.path.isEmpty ? i : ConfigIssue(path: i.path, message: i.message, line: _lineAt(doc, i.path)),
      ];

  static int? _lineAt(YamlNode root, String path) {
    YamlNode found = root;
    for (final key in RegExp(r'[^.\[\]]+').allMatches(path).map((m) => m[0]!)) {
      final node = switch (found) {
        YamlMap(:final nodes) => nodes[key],
        YamlList(:final nodes) => switch (int.tryParse(key)) { final i? when i < nodes.length => nodes[i], _ => null },
        _ => null,
      };
      if (node == null) break;
      found = node;
    }
    return identical(found, root) ? null : found.span.start.line + 1;
  }

  void _notify(List<Project> projects) {
    final snapshot = List<Project>.unmodifiable(projects);
    for (final watcher in [..._watchers]) {
      watcher.add(snapshot);
    }
  }

  static int _indexOf(List<Project> projects, String id) {
    final i = projects.indexWhere((p) => p.id == id);
    if (i < 0) {
      throw ProjectNotFoundException(id);
    }
    return i;
  }

  /// 폴더 이름으로 ID 를 만든다. 예: 'My Team Project' → 'my-team-project'. 겹치면 -2, -3 을 붙인다.
  static String _newId(List<Project> projects, String folderName) {
    var base = folderName.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');
    if (base.isEmpty) {
      base = 'project'; // 한글만 있는 폴더 이름 등
    }
    var id = base;
    for (var n = 2; projects.any((p) => p.id == id); n++) {
      id = '$base-$n';
    }
    return id;
  }

  static String _folderName(String path) {
    final parts = path.split(RegExp(r'[\\/]')).where((part) => part.isNotEmpty);
    return parts.isEmpty ? path : parts.last;
  }
}

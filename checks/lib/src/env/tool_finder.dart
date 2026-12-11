/// 프로젝트 파일에서 필요한 도구와 버전을 찾는다(#306). 폴더를 읽기만 하고 아무 명령도 실행하지 않는다.
///
/// 찾은 것은 "제안"일 뿐이다. 환경 점검 탭이 근거(어느 파일의 무엇)와 함께 보여 주고,
/// 사용자가 [추가]를 눌러야 `popoling.yaml` 의 `requires` 에 들어간다.
/// 버전은 파일에 적혀 있을 때만 채운다. 적혀 있지 않으면 설치 여부만 본다.
library;

import 'dart:convert';
import 'dart:io';

import 'package:popoling_core/models.dart';

/// 찾은 도구 하나와 그 근거.
class FoundTool {
  const FoundTool(this.requirement, this.evidence);

  final Requirement requirement;

  /// 어느 파일에서 무엇을 보고 찾았는지. 예: `package.json 의 engines.node`
  final String evidence;

  /// 같은 도구인지 가르는 이름: 명령은 `node`, 개발 키트는 `android`·`xcode`.
  String get cli => requirementName(requirement);

  /// 적혀 있던 버전 범위. 없으면 null.
  String? get version => switch (requirement) {
        CliRequirement(:final version) => version,
        _ => null,
      };

  /// 화면에 보일 이름.
  String get label => switch (cli) {
        SdkRequirement.android => 'Android SDK',
        SdkRequirement.xcode => 'Xcode',
        final name => name,
      };
}

/// [r] 의 이름. 명령이면 명령 이름, 개발 키트면 종류, Docker 면 `docker`.
String requirementName(Requirement r) => switch (r) {
      CliRequirement(:final cli) => cli,
      DockerRequirement() => 'docker',
      SdkRequirement(:final kind) => kind,
    };

/// 프로젝트 폴더와 그 바로 아래 폴더의 설정 파일을 읽어 필요한 도구를 찾는다.
class ToolFinder {
  const ToolFinder({this.maxSubfolders = 30, this.isMacOS});

  /// null 이면 이 컴퓨터를 따른다. Xcode 는 맥에서만 제안한다.
  final bool? isMacOS;

  /// 훑을 하위 폴더 수 상한. 폴더가 아주 많은 저장소에서 오래 걸리지 않게.
  final int maxSubfolders;

  /// Flutter 의 OS 폴더(`android/` 등)는 앱의 일부다. 여기 든 `build.gradle` 은 JDK·Gradle 제안으로 잡지 않는다.
  static const _skipDirs = {
    'node_modules', 'build', 'dist', 'out', 'target', 'vendor', 'venv', 'env', 'coverage', '__pycache__', //
    'android', 'ios', 'macos', 'windows', 'linux', 'test', 'tests', 'docs', 'example', 'examples',
  };

  static const _composeNames = {'docker-compose.yml', 'docker-compose.yaml', 'compose.yml', 'compose.yaml'};

  /// [folder] 의 도구 제안. 읽지 못하는 파일·폴더는 건너뛴다. 같은 도구가 여러 곳에서 나오면 버전이 적힌 것을 먼저 쓴다.
  Future<List<FoundTool>> find(String folder) async {
    final root = Directory(folder);
    final found = <FoundTool>[];
    try {
      if (!await root.exists()) return const [];
      final names = await _names(root);
      // Compose 가 빌드하는 폴더(Dockerfile 이 있는 하위 폴더)의 도구는 컨테이너 안에서 쓰이니 내 컴퓨터에는 필요 없다.
      final hasCompose = names.any((n) => _composeNames.contains(n.toLowerCase()));
      found.addAll(await _scan(root, ''));
      var seen = 0;
      await for (final e in root.list(followLinks: false)) {
        if (e is! Directory) continue;
        final name = e.uri.pathSegments.where((s) => s.isNotEmpty).last;
        if (name.startsWith('.') || _skipDirs.contains(name.toLowerCase())) continue;
        if (++seen > maxSubfolders) break;
        if (hasCompose && (await _names(e)).any((n) => n.toLowerCase() == 'dockerfile')) continue;
        found.addAll(await _scan(e, '$name/'));
      }
    } on FileSystemException {
      // 읽을 수 있는 만큼만 돌려준다
    }
    return _merge(found);
  }

  static Future<Set<String>> _names(Directory d) async {
    try {
      return {await for (final e in d.list(followLinks: false)) e.uri.pathSegments.where((s) => s.isNotEmpty).last};
    } on FileSystemException {
      return const {};
    }
  }

  /// 폴더 하나의 설정 파일을 읽는다. [prefix] 는 근거에 붙일 폴더 이름(`api/`).
  Future<List<FoundTool>> _scan(Directory dir, String prefix) async {
    final names = await _names(dir);
    final lower = {for (final n in names) n.toLowerCase(): n};
    final out = <FoundTool>[];

    Future<String?> read(String name) async {
      final real = lower[name.toLowerCase()];
      if (real == null) return null;
      try {
        final file = File('${dir.path}${Platform.pathSeparator}$real');
        if (await file.length() > _maxFileBytes) return null;
        return utf8.decode(await file.readAsBytes(), allowMalformed: true).replaceAll('\r\n', '\n');
      } on FileSystemException {
        return null;
      }
    }

    void add(String cli, String? version, String file, String what) {
      out.add(FoundTool(CliRequirement(cli, version: version), '$prefix$file$what'));
    }

    bool has(String name) => lower.containsKey(name.toLowerCase());

    // Flutter·Dart
    if (await read('pubspec.yaml') case final text?) {
      final isFlutter = RegExp(r'^\s+sdk:\s*flutter\s*$', multiLine: true).hasMatch(text);
      if (isFlutter) {
        final v = normalizeRange(_yamlEnv(text, 'flutter'));
        add('flutter', v, 'pubspec.yaml', v == null ? ' 에 Flutter 가 쓰여요' : ' 의 environment.flutter');
      } else {
        final v = normalizeRange(_yamlEnv(text, 'sdk'));
        add('dart', v, 'pubspec.yaml', v == null ? ' 이 Dart 패키지예요' : ' 의 environment.sdk');
      }
    }

    // Node 와 패키지 관리자
    if (await read('package.json') case final text?) {
      Map<String, Object?>? json;
      try {
        if (jsonDecode(text) case final Map<String, Object?> m) json = m;
      } on FormatException {
        // 깨진 package.json 이어도 node 가 필요하다는 건 안다
      }
      final engines = json?['engines'];
      final fromEngines = engines is Map ? normalizeRange(engines['node']) : null;
      if (fromEngines != null) {
        add('node', fromEngines, 'package.json', ' 의 engines.node');
      } else {
        var pinned = false;
        for (final f in const ['.nvmrc', '.node-version']) {
          final v = _pinMajor(await read(f));
          if (v == null) continue;
          add('node', v, f, ' 에 적힌 버전');
          pinned = true;
          break;
        }
        if (!pinned) add('node', null, 'package.json', ' 이 있어요');
      }
      final pm = json?['packageManager'];
      final pmMatch = pm is String ? RegExp(r'^(pnpm|yarn|npm|bun)@(\d+)').firstMatch(pm) : null;
      if (pmMatch != null) {
        if (pmMatch[1] != 'npm') add(pmMatch[1]!, '=${pmMatch[2]}', 'package.json', ' 의 packageManager');
      } else if (has('pnpm-lock.yaml')) {
        add('pnpm', null, 'pnpm-lock.yaml', ' 이 있어요');
      } else if (has('yarn.lock')) {
        add('yarn', null, 'yarn.lock', ' 이 있어요');
      } else if (has('bun.lockb') || has('bun.lock')) {
        add('bun', null, has('bun.lockb') ? 'bun.lockb' : 'bun.lock', ' 이 있어요');
      }
    }

    // Java: Maven·Gradle
    String? javaFrom;
    String? javaVersion;
    if (await read('pom.xml') case final text?) {
      final m = RegExp(r'<(?:java\.version|maven\.compiler\.release|maven\.compiler\.source|release)>\s*(\d+(?:\.\d+)?)\s*<').firstMatch(text);
      javaVersion = _javaRange(m?[1]);
      javaFrom = javaVersion == null ? 'pom.xml 이 있어요' : 'pom.xml 의 Java 버전';
      if (!has('mvnw')) add('mvn', null, 'pom.xml', ' 이 있어요');
    }
    for (final g in const ['build.gradle', 'build.gradle.kts']) {
      if (await read(g) case final text?) {
        final m = RegExp(r'JavaVersion\.VERSION_(\d+)(?:_(\d+))?').firstMatch(text);
        final v = m != null
            ? (m[1] == '1' && m[2] != null ? m[2] : m[1])
            : RegExp(r'''(?:sourceCompatibility\s*=?\s*['"]?|JavaLanguageVersion\.of\(|jvmToolchain\()\s*(\d+(?:\.\d+)?)''').firstMatch(text)?[1];
        final range = _javaRange(v);
        if (javaVersion == null) {
          javaVersion = range;
          javaFrom = range == null ? '$g 가 있어요' : '$g 의 Java 버전';
        }
        if (!has('gradlew')) add('gradle', null, g, ' 가 있어요');
        break;
      }
    }
    if (javaFrom == null) {
      final text = await read('.java-version');
      if (text != null) {
        javaVersion = _javaRange(RegExp(r'\d+(?:\.\d+)?').firstMatch(text)?[0]);
        javaFrom = '.java-version';
      }
    }
    if (javaFrom != null) {
      // 근거 글은 위에서 "파일 + 설명" 으로 만들었으니 그대로 쓴다.
      out.add(FoundTool(CliRequirement('java', version: javaVersion), '$prefix$javaFrom'));
    }

    // Python
    final hasPython = has('requirements.txt') || has('pyproject.toml') || has('setup.py') || has('pipfile');
    if (hasPython) {
      final pyproject = await read('pyproject.toml');
      var v = normalizeRange(pyproject == null ? null : RegExp(r'''requires-python\s*=\s*["']([^"']+)["']''').firstMatch(pyproject)?[1]);
      var from = v == null ? has('pyproject.toml') ? 'pyproject.toml 이 있어요' : has('requirements.txt') ? 'requirements.txt 가 있어요' : 'Python 설정 파일이 있어요' : 'pyproject.toml 의 requires-python';
      final pin = v == null ? await read('.python-version') : null;
      if (pin != null) {
        final m = RegExp(r'^\s*(\d+)\.(\d+)').firstMatch(pin);
        if (m != null) {
          v = '=${m[1]}.${m[2]}';
          from = '.python-version';
        }
      }
      out.add(FoundTool(CliRequirement('python', version: v), '$prefix$from'));
      if (pyproject != null && pyproject.contains('[tool.poetry]') || has('poetry.lock')) {
        add('poetry', null, has('poetry.lock') ? 'poetry.lock' : 'pyproject.toml', has('poetry.lock') ? ' 이 있어요' : ' 의 [tool.poetry]');
      } else if (has('uv.lock')) {
        add('uv', null, 'uv.lock', ' 이 있어요');
      }
    }

    // Go
    if (await read('go.mod') case final text?) {
      final m = RegExp(r'^go\s+(\d+\.\d+(?:\.\d+)?)', multiLine: true).firstMatch(text);
      add('go', m == null ? null : '>=${m[1]}', 'go.mod', m == null ? ' 이 있어요' : ' 의 go 줄');
    }

    // Rust
    if (await read('Cargo.toml') case final text?) {
      add('cargo', null, 'Cargo.toml', ' 이 있어요');
      final m = RegExp(r'''^rust-version\s*=\s*["'](\d+\.\d+(?:\.\d+)?)["']''', multiLine: true).firstMatch(text);
      if (m != null) add('rustc', '>=${m[1]}', 'Cargo.toml', ' 의 rust-version');
    }

    // PHP
    if (await read('composer.json') case final text?) {
      String? v;
      try {
        if (jsonDecode(text) case {'require': {'php': final String php}}) v = normalizeRange(php);
      } on FormatException {
        // 버전 없이 설치 여부만 본다
      }
      add('php', v, 'composer.json', v == null ? ' 이 있어요' : ' 의 require.php');
      add('composer', null, 'composer.json', ' 이 있어요');
    }

    // Ruby
    if (has('gemfile')) {
      final gem = await read('Gemfile') ?? '';
      final inGem = RegExp(r'''^\s*ruby\s+["'](\d+\.\d+)''', multiLine: true).firstMatch(gem);
      final pin = inGem == null ? RegExp(r'^\s*(\d+\.\d+)').firstMatch(await read('.ruby-version') ?? '') : null;
      final m = inGem ?? pin;
      add('ruby', m == null ? null : '=${m[1]}', pin != null ? '.ruby-version' : 'Gemfile', m == null ? ' 이 있어요' : ' 에 적힌 Ruby 버전');
    }

    // .NET
    final csproj = names.where((n) => n.toLowerCase().endsWith('.csproj')).toList();
    if (csproj.isNotEmpty || has('global.json')) {
      String? v;
      var from = csproj.isNotEmpty ? csproj.first : 'global.json';
      if (await read('global.json') case final text?) {
        try {
          if (jsonDecode(text) case {'sdk': {'version': final String sdk}}) {
            final m = RegExp(r'^(\d+)\.(\d+)').firstMatch(sdk);
            if (m != null) {
              v = '>=${m[1]}.${m[2]}';
              from = 'global.json';
            }
          }
        } on FormatException {
          // 버전 없이 설치 여부만 본다
        }
      }
      if (v == null && csproj.isNotEmpty) {
        final text = await read(csproj.first);
        final m = text == null ? null : RegExp(r'<TargetFramework>net(\d+)\.\d+').firstMatch(text);
        if (m != null) v = '>=${m[1]}';
      }
      add('dotnet', v, from, v == null ? ' 이 있어요' : ' 의 .NET 버전');
    }

    // asdf·mise 의 .tool-versions
    if (await read('.tool-versions') case final text?) {
      for (final line in text.split('\n')) {
        final parts = line.split('#').first.trim().split(RegExp(r'\s+'));
        if (parts.length < 2) continue;
        final cli = _toolVersionNames[parts[0]];
        if (cli == null) continue;
        final v = parts[1].replaceFirst(RegExp(r'^[A-Za-z_-]+-'), ''); // temurin-17.0.1 → 17.0.1
        final m = RegExp(r'^v?(\d+)(?:\.(\d+))?').firstMatch(v);
        if (m == null) continue;
        final range = switch (cli) {
          'node' => '=${m[1]}',
          'java' => '>=${m[1]}',
          _ => m[2] == null ? '=${m[1]}' : '=${m[1]}.${m[2]}',
        };
        out.add(FoundTool(CliRequirement(cli, version: range), '$prefix.tool-versions 의 ${parts[0]} 줄'));
      }
    }

    // 개발 키트: 폴더 이름과 설정 파일만 본다. 안드로이드는 `android/` 의 gradle 파일, Xcode 는 `ios/`·`macos/` 의 Xcode 프로젝트.
    Future<bool> inside(String sub, bool Function(String lowerName) match) async {
      final real = lower[sub];
      if (real == null) return false;
      return (await _names(Directory('${dir.path}${Platform.pathSeparator}$real'))).any((n) => match(n.toLowerCase()));
    }

    bool gradle(String n) => n == 'build.gradle' || n == 'build.gradle.kts' || n == 'settings.gradle' || n == 'settings.gradle.kts';
    bool xcode(String n) => n == 'podfile' || n.endsWith('.xcodeproj') || n.endsWith('.xcworkspace');
    if (await inside('android', gradle)) {
      out.add(FoundTool(const SdkRequirement(SdkRequirement.android), '${prefix}android/ 폴더의 gradle 파일'));
    }
    if ((isMacOS ?? Platform.isMacOS) && (await inside('ios', xcode) || await inside('macos', xcode) || names.any((n) => xcode(n.toLowerCase())))) {
      out.add(FoundTool(const SdkRequirement(SdkRequirement.xcode), '${prefix}ios/·macos/ 폴더의 Xcode 프로젝트'));
    }
    return out;
  }

  static const _maxFileBytes = 512 * 1024;

  static const _toolVersionNames = {
    'nodejs': 'node',
    'python': 'python',
    'java': 'java',
    'golang': 'go',
    'ruby': 'ruby',
    'rust': 'rustc',
    'pnpm': 'pnpm',
    'yarn': 'yarn',
    'flutter': 'flutter',
    'dart': 'dart',
    'php': 'php',
    'dotnet-core': 'dotnet',
  };

  /// 같은 도구는 한 줄로. 버전이 적힌 제안을 먼저 쓰고, 둘 다 있으면 먼저 찾은 것을 쓴다.
  static String? _versionOf(FoundTool t) => switch (t.requirement) {
        CliRequirement(:final version) => version,
        _ => null,
      };

  static List<FoundTool> _merge(List<FoundTool> all) {
    final byCli = <String, FoundTool>{};
    for (final t in all) {
      final old = byCli[t.cli];
      if (old == null || (_versionOf(old) == null && _versionOf(t) != null)) byCli[t.cli] = t;
    }
    return byCli.values.toList();
  }
}

/// `environment:` 블록 안의 [key] 값. 없으면 null.
String? _yamlEnv(String text, String key) {
  final block = RegExp(r'^environment:[ \t]*\n((?:[ \t]+.*(?:\n|$))+)', multiLine: true).firstMatch(text)?[1];
  if (block == null) return null;
  final value = RegExp('^[ \\t]+$key:[ \\t]*(.+?)[ \\t]*\$', multiLine: true).firstMatch(block)?[1];
  return value?.split(RegExp(r'\s#')).first.trim();
}

/// `.nvmrc` 같은 파일 한 줄 버전을 `=20`(큰 번호만)으로. `lts/*` 처럼 숫자가 아니면 null.
String? _pinMajor(String? text) {
  final m = text == null ? null : RegExp(r'^\s*v?(\d+)').firstMatch(text);
  return m == null ? null : '=${m[1]}';
}

/// Java 버전은 최소 버전으로 본다. `1.8` 은 8 이다.
String? _javaRange(String? raw) {
  if (raw == null) return null;
  final m = RegExp(r'^(\d+)(?:\.(\d+))?').firstMatch(raw);
  if (m == null) return null;
  final major = m[1] == '1' && m[2] != null ? m[2]! : m[1]!;
  return '>=$major';
}

/// npm·pub·pip 식 버전 조건을 환경 점검이 읽는 모양(`>=20 <21`)으로 바꾼다. 해석할 수 없으면 null(설치만 확인).
///
/// 지원: `>=1.2`, `^1.2.3`, `~1.2`, `18.x`, `18`, `>=3.9,<4`, 공백으로 이은 조건.
/// 지원하지 않음(null): `||`, `a - b`, `*`, `any`, `~=`.
String? normalizeRange(Object? raw) {
  if (raw is! String) return null;
  var text = raw.trim().replaceAll(RegExp('^[\'"]|[\'"]\$'), '');
  if (text.isEmpty || text.contains('||') || text.contains(' - ') || text.contains('~=') || text == '*' || text == 'any') return null;
  text = text.replaceAll(',', ' ').replaceAllMapped(RegExp(r'(>=|<=|>|<|=)\s+'), (m) => m[1]!).trim();
  final out = <String>[];
  for (var token in text.split(RegExp(r'\s+'))) {
    token = token.replaceFirst(RegExp(r'^v'), '');
    if (RegExp(r'^(>=|<=|>|<|=)\d+(\.\d+)*$').hasMatch(token)) {
      out.add(token);
    } else if (RegExp(r'^\d+\.\d+\.\d+(\.\d+)*$').hasMatch(token)) {
      out.add('=$token'); // 정확한 버전
    } else if (RegExp(r'^\d+(\.\d+)?(\.[x*])*$').hasMatch(token)) {
      out.add('=${token.split('.').where((p) => p != 'x' && p != '*').join('.')}'); // 18, 18.2, 18.x → 적은 자리까지만
    } else if (RegExp(r'^\^\d+(\.\d+)*$').hasMatch(token)) {
      final p = token.substring(1).split('.').map(int.parse).toList();
      out.add('>=${p.join('.')}');
      out.add(p[0] > 0 || p.length == 1 ? '<${p[0] + 1}' : '<0.${p[1] + 1}');
    } else if (RegExp(r'^~\d+(\.\d+)*$').hasMatch(token)) {
      final p = token.substring(1).split('.').map(int.parse).toList();
      out.add('>=${p.join('.')}');
      out.add(p.length == 1 ? '<${p[0] + 1}' : '<${p[0]}.${p[1] + 1}');
    } else {
      return null; // 하나라도 못 읽으면 버전 없이 제안한다
    }
  }
  return out.isEmpty ? null : out.join(' ');
}

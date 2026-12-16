// 이름 있는 매개변수는 _ 로 시작할 수 없어서 생성자에서 옮겨 담는다.
// ignore_for_file: prefer_initializing_formals

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:popoling_core/contracts.dart';

import 'gitignore.dart';
import 'secret_lines.dart';

/// AI-04 규칙 검사(`ProjectScan`)의 진짜 구현. 프로젝트 폴더를 내 컴퓨터에서 읽기만 한다.
/// 명령은 추적 중인 `.env` 를 찾는 `git ls-files` 하나만 부른다(#260).
///
/// 훑는 일은 따로 떼어(isolate) 돌린다. 큰 프로젝트에서도 화면이 멈추지 않게.
/// [maxFiles] 개를 넘게 훑으면 거기서 멈추고 그때까지 센 것으로 답한다.
class SystemProjectScan implements ProjectScan {
  SystemProjectScan({
    required ProjectRepository Function() projects,
    this.maxFiles = 20000,
    DateTime Function() now = DateTime.now,
  })  : _projects = projects,
        _now = now;

  /// [AppRegistry.read] 처럼 쓸 때 꺼낸다. 등록 중에는 아직 가짜일 수 있어서.
  final ProjectRepository Function() _projects;
  final DateTime Function() _now;

  /// 한 번에 훑을 최대 파일 수.
  final int maxFiles;

  @override
  Future<ScanReport> scan(String projectId) async {
    final project = await _projects().getProject(projectId); // 없으면 ProjectNotFoundException
    final folder = project.folderPath;
    final at = _now();
    final limit = maxFiles;
    final found = await Isolate.run(() => scanFolder(folder, maxFiles: limit));
    return found.toReport(projectId, at);
  }
}

/// 폴더 하나를 훑은 결과(프로젝트 ID·시각을 붙이기 전).
class FolderScan {
  final secretLines = <SecretLine>[];
  bool gitignoreHasEnv = false;
  final trackedEnvFiles = <String>[];
  final largeFiles = <String>[];
  final longFiles = <String>[];
  bool readmeHasRunSteps = false;
  int testFileCount = 0;
  bool hasCi = false;

  /// 그만 훑었는가([maxFiles] 에 닿음).
  bool truncated = false;

  final _candidates = <_Candidate>[];

  /// 다 훑은 뒤 뽑힌 파일만 읽어 채운다.
  final _filesToSend = <ScanFile>[];

  ScanReport toReport(String projectId, DateTime at) => ScanReport(
        projectId: projectId,
        scannedAt: at,
        secretLines: List.unmodifiable(secretLines),
        gitignoreHasEnv: gitignoreHasEnv,
        largeFiles: List.unmodifiable(largeFiles),
        longFiles: List.unmodifiable(longFiles),
        readmeHasRunSteps: readmeHasRunSteps,
        testFileCount: testFileCount,
        hasCi: hasCi,
        filesToSend: List.unmodifiable(_filesToSend),
        truncated: truncated,
        trackedEnvFiles: List.unmodifiable(trackedEnvFiles),
      );
}

/// [folderPath] 를 훑는다. 폴더가 없으면 빈 결과. 읽을 수 없는 파일·폴더는 건너뛴다.
Future<FolderScan> scanFolder(String folderPath, {int maxFiles = 20000}) async {
  final result = FolderScan();
  final root = Directory(folderPath);
  if (!await root.exists()) return result;

  // 만난 .env 가 모두 빠지는지(#260). 하나도 못 만나면 어느 .gitignore 든 .env 를 빼는지로 답한다.
  var envFound = false, envExposed = false, ruleForEnv = false;

  var seen = 0;
  Future<void> walk(Directory dir, String rel, GitignoreRules rules) async {
    if (result.truncated) return;
    final ignoreText = await _readText(File('${dir.path}/.gitignore'));
    final here = ignoreText == null ? rules : rules.withFile(ignoreText, base: rel);
    if (ignoreText != null && here.ignores(rel.isEmpty ? '.env' : '$rel/.env', isDir: false)) ruleForEnv = true;

    final List<FileSystemEntity> entries;
    try {
      entries = await dir.list(followLinks: false).toList();
    } on FileSystemException {
      return;
    }
    entries.sort((a, b) => a.path.compareTo(b.path));
    for (final entity in entries) {
      if (result.truncated) return;
      final name = entity.path.split(RegExp(r'[/\\]')).last;
      final path = rel.isEmpty ? name : '$rel/$name';
      // 바로가기(링크)는 따라가지 않는다. 폴더 밖을 가리킬 수 있어서.
      if (entity is Link) continue;
      if (entity is Directory) {
        if (name == '.git' || _skipDirs.contains(name) || here.ignores(path, isDir: true)) continue;
        await walk(entity, path, here);
      } else if (entity is File) {
        if (name == '.env') {
          envFound = true;
          if (!here.ignores(path, isDir: false)) envExposed = true;
        }
        if (name == '.git' || _isEnvFile(name) || here.ignores(path, isDir: false)) continue;
        if (++seen > maxFiles) {
          result.truncated = true;
          return;
        }
        await _scanFile(entity, path, result);
      }
    }
  }

  await walk(root, '', GitignoreRules());
  result.gitignoreHasEnv = envFound ? !envExposed : ruleForEnv;
  result.trackedEnvFiles.addAll(await _trackedEnvFiles(folderPath));
  for (final c in _pickFiles(result._candidates)) {
    final file = await _readPicked(root, c);
    if (file != null) result._filesToSend.add(file);
  }
  return result;
}

/// git 이 추적 중인 `.env` 류 파일(#260). [folderPath] 안의 것만, 그 폴더 기준 경로로 받는다.
/// git 이 없거나 저장소가 아니거나 [_gitTimeout] 안에 끝나지 않으면 빈 목록.
Future<List<String>> _trackedEnvFiles(String folderPath) async {
  final Process git;
  try {
    // fsmonitor 는 저장소 설정에 적힌 프로그램을 실행할 수 있어서 끈다. 남이 만든 저장소도 점검하므로.
    git = await Process.start('git', ['-c', 'core.fsmonitor=false', 'ls-files', '-z'], workingDirectory: folderPath);
  } on ProcessException {
    return const [];
  }
  final out = git.stdout.transform(const Utf8Decoder(allowMalformed: true)).join();
  unawaited(git.stderr.drain<void>());
  try {
    if (await git.exitCode.timeout(_gitTimeout) != 0) return const [];
    return [
      for (final path in (await out.timeout(_gitTimeout)).split(String.fromCharCode(0)))
        if (path.isNotEmpty && _isEnvFile(path.split('/').last)) path,
    ];
  } on TimeoutException {
    git.kill(); // 방금 우리가 띄운 git 이다.
    return const [];
  }
}

const _gitTimeout = Duration(seconds: 10);

/// 내려받거나 빌드로 만들어진 것이 담기는 폴더. `.gitignore` 가 없어도 세지도 고르지도 않는다(기획서 §2 "보내지 않는 것").
const _skipDirs = {
  'node_modules', 'build', 'dist', '.dart_tool', 'target', 'vendor', '.venv', '__pycache__', '.next',
};

/// `env.<환경>` 꼴 비밀값 파일. `env.ts` 같은 코드 파일이 빠지지 않게 환경 이름을 적어 둔다.
const _envDotNames = {
  'env.local', 'env.development', 'env.production', 'env.staging', 'env.test', 'env.dev', 'env.prod',
};

/// `example.env`·`local.sample.env` 처럼 `.env` 로 끝나지만 예시인 이름.
final _exampleEnv = RegExp(r'(^|[._-])(example|sample|template|dist|defaults)\.env$');

/// `.env.`·`.envrc.` 뒤가 이 말이면 예시 파일.
const _exampleSuffixes = {'example', 'sample', 'template', 'dist', 'defaults'};

/// `.env`·`.env.*`·`.envrc`·`.envrc.*`·`*.env`·`env.<환경>` 은 `.gitignore` 가 없어도 세지 않는다. 예시 파일은 센다.
bool _isEnvFile(String name) {
  final n = name.toLowerCase();
  if (n == '.env' || n == '.envrc' || _envDotNames.contains(n)) return true;
  for (final base in const ['.env.', '.envrc.']) {
    if (n.startsWith(base)) return !_exampleSuffixes.contains(n.substring(base.length));
  }
  return n.endsWith('.env') && !_exampleEnv.hasMatch(n);
}

Future<String?> _readText(File file) async {
  try {
    return await file.exists() ? await file.readAsString() : null;
  } on FileSystemException {
    return null;
  } on FormatException {
    return null;
  }
}

/// 글자 파일 내용. 바이너리이거나 못 읽으면 null.
Future<String?> _readCode(File file) async {
  try {
    final bytes = await file.readAsBytes();
    if (bytes.take(8000).contains(0)) return null;
    return utf8.decode(bytes, allowMalformed: true);
  } on FileSystemException {
    return null;
  }
}

Future<void> _scanFile(File file, String path, FolderScan out) async {
  final name = path.split('/').last;
  final lower = name.toLowerCase();

  if (_isTestFile(path)) out.testFileCount++;
  if (_isCiFile(path)) out.hasCi = true;

  final int size;
  try {
    size = await file.length();
  } on FileSystemException {
    return;
  }
  if (size > ScanReport.largeFileBytes) {
    out.largeFiles.add(path);
    return; // 내용은 읽지 않는다.
  }

  final text = await _readCode(file);
  if (text == null) return;
  final lines = text.split('\n');
  final lineCount = text.endsWith('\n') ? lines.length - 1 : lines.length;
  if (lineCount > ScanReport.longFileLines) out.longFiles.add(path);

  for (final (i, line) in lines.indexed) {
    if (looksLikeSecretLine(line, path: path)) out.secretLines.add(SecretLine(path: path, line: i + 1));
  }

  if (!path.contains('/') && lower.startsWith('readme') && _hasRunSteps(lines)) out.readmeHasRunSteps = true;

  final kind = _kindOf(path);
  if (kind != null) out._candidates.add(_Candidate(path, kind, lineCount));
}

// --- README·테스트·CI ---

final _runHeading = RegExp(r'^\s{0,3}#{1,6}.*(실행|시작|설치|사용법|사용 방법|빌드|usage|getting started|quick ?start|run|install|setup)',
    caseSensitive: false);
final _runCommand = RegExp(
    r'^\s*(\$\s*)?(npm|npx|yarn|pnpm|bun|node|flutter|dart|python3?|pip3?|uv|poetry|docker|docker-compose|\./gradlew|gradle|mvn|\./mvnw|java|go|cargo|make|deno|rails|bundle|php|dotnet)\b');

bool _hasRunSteps(List<String> lines) {
  var inCode = false;
  for (final line in lines) {
    if (line.trimLeft().startsWith('```')) {
      inCode = !inCode;
      continue;
    }
    if (!inCode && _runHeading.hasMatch(line)) return true;
    if (inCode && _runCommand.hasMatch(line)) return true;
  }
  return false;
}

const _testDirs = {'test', 'tests', '__tests__', 'spec', 'specs', 'integration_test'};
final _testName = RegExp(r'(_test\.|\.test\.|\.spec\.|^test_.*\.py$|Tests?\.(java|kt|cs|swift)$)');

bool _isTestFile(String path) {
  final parts = path.split('/');
  if (parts.length > 1 && parts.sublist(0, parts.length - 1).any(_testDirs.contains)) return true;
  return _testName.hasMatch(parts.last);
}

bool _isCiFile(String path) {
  final p = path.toLowerCase();
  if (p.startsWith('.github/workflows/') && (p.endsWith('.yml') || p.endsWith('.yaml'))) return true;
  return const {
    '.gitlab-ci.yml', '.circleci/config.yml', 'jenkinsfile', 'azure-pipelines.yml', '.travis.yml',
    'bitbucket-pipelines.yml', 'appveyor.yml',
  }.contains(p);
}

// --- 보낼 파일 고르기 ---

class _Candidate {
  _Candidate(this.path, this.kind, this.lines);

  /// 내용은 담지 않는다. 뽑힌 것만 [_readPicked] 로 다시 읽는다.
  final String path;
  final ScanFileReason kind;
  final int lines;

  int get depth => '/'.allMatches(path).length;
}

/// 설정 파일 이름. 앞에 있을수록 먼저 고른다.
const _configNames = [
  'popoling.yaml', 'package.json', 'pubspec.yaml', 'pom.xml', 'build.gradle', 'build.gradle.kts', 'settings.gradle',
  'requirements.txt', 'pyproject.toml', 'setup.py', 'cargo.toml', 'go.mod', 'composer.json', 'gemfile',
  'docker-compose.yml', 'docker-compose.yaml', 'compose.yml', 'compose.yaml', 'dockerfile',
  'application.yml', 'application.yaml', 'application.properties', 'tsconfig.json', '.env.example',
];
final _configPattern = RegExp(r'^(application-[\w-]+\.(yml|yaml|properties)|(vite|next|webpack|nuxt)\.config\.\w+)$');

const _codeExtensions = {
  'dart', 'js', 'jsx', 'ts', 'tsx', 'mjs', 'cjs', 'py', 'java', 'kt', 'go', 'rs', 'rb', 'php', 'cs', 'swift', 'c',
  'cc', 'cpp', 'h', 'hpp', 'scala', 'vue', 'svelte',
};
/// 화면 파일. 코드가 쓰고 남은 자리에만 보낸다(#287).
const _webExtensions = {'html', 'htm', 'css', 'scss'};
const _entryStems = {'main', 'app', 'index', 'server', 'program', 'manage', 'application'};
const _skipNames = {'package-lock.json', 'yarn.lock', 'pnpm-lock.yaml', 'pubspec.lock', 'poetry.lock', 'cargo.lock'};

ScanFileReason? _kindOf(String path) {
  final name = path.split('/').last;
  final lower = name.toLowerCase();
  if (_skipNames.contains(lower) || lower.contains('.min.') || _isTestFile(path)) return null;
  if (_configNames.contains(lower) || _configPattern.hasMatch(lower)) return ScanFileReason.config;
  final dot = lower.lastIndexOf('.');
  if (dot <= 0) return null;
  final ext = lower.substring(dot + 1);
  final stem = lower.substring(0, dot);
  // index.css 는 이름이 index 여도 시작 파일이 아니다.
  if (_webExtensions.contains(ext)) return stem == 'index' && ext.startsWith('htm') ? ScanFileReason.entry : ScanFileReason.large;
  if (!_codeExtensions.contains(ext)) return null;
  if (_entryStems.contains(stem) || stem.endsWith('application')) return ScanFileReason.entry;
  return ScanFileReason.large;
}

int _configRank(String path) {
  final lower = path.split('/').last.toLowerCase();
  final i = _configNames.indexOf(lower);
  return i < 0 ? _configNames.length : i;
}

/// 시작 파일은 `src/`·`lib/`·맨 위 폴더, 얕은 것부터.
int _entryRank(String path) {
  final top = path.split('/').first;
  final preferred = !path.contains('/') || top == 'src' || top == 'lib' || top == 'app' || top == 'bin';
  return (preferred ? 0 : 100) + '/'.allMatches(path).length;
}

bool _isWeb(_Candidate c) => _webExtensions.contains(c.path.split('.').last.toLowerCase());

/// API 를 받는 코드로 보이는 폴더 이름.
const _apiFolders = {
  'controller', 'controllers', 'route', 'routes', 'router', 'routers', 'api', 'apis', 'handler', 'handlers', 'endpoint', 'endpoints', 'resolvers',
};

/// API 를 받는 코드로 보이는 이름 끝(소문자). 이름을 점으로 나눈 조각(확장자 빼고)마다 본다.
/// 예: `UserController.java`, `users.controller.ts`(NestJS), `auth.routes.js`, `views.py`·`viewsets.py`(Django)
const _apiStemEnds = [
  'controller', 'router', 'routes', 'route', 'handler', 'handlers', 'endpoint', 'endpoints', 'resolver', 'api', 'views', 'viewset', 'viewsets',
];

/// 경로나 이름으로 API 코드(컨트롤러·라우트 등)로 보이는가. AI-04 보안 질문(SQL·로그인 확인·userId)은 이 코드를 봐야 답할 수 있다.
bool _isApi(String path) {
  final parts = path.toLowerCase().split('/');
  final pieces = parts.removeLast().split('.');
  if (pieces.length > 1) pieces.removeLast(); // 확장자
  return parts.any(_apiFolders.contains) || pieces.any((p) => _apiStemEnds.any(p.endsWith));
}

/// 설정 파일 2개 → 시작 파일 1개 → API 코드 2개(줄이 많은 것부터) → 설정 파일 1개 더 → 시작 파일 1개 더 →
/// 남은 자리는 남은 설정·시작·API 파일, 그다음 줄이 많은 코드 파일, 마지막으로 화면 파일(index.html 먼저, 그다음 html, 줄이 많은 것).
/// API 코드 자리를 먼저 떼어 두는 까닭: 설정·시작 파일만으로 다섯 자리가 차면 AI-04 보안 질문이 볼 코드가 없다(기획서 v1.12 12/08).
/// API 코드가 없으면 예전과 같다(설정 3개·시작 2개). 결과는 [ScanFileReason] 순서로 정렬한다.
List<_Candidate> _pickFiles(List<_Candidate> all) {
  int byPath(_Candidate a, _Candidate b) => a.path.compareTo(b.path);
  final web = all.where(_isWeb).toList()
    ..sort((a, b) {
      int rank(_Candidate c) => c.kind == ScanFileReason.entry ? 0 : (c.path.toLowerCase().contains('.htm') ? 1 : 2);
      final r = rank(a).compareTo(rank(b));
      if (r != 0) return r;
      if (a.depth != b.depth) return a.depth.compareTo(b.depth);
      return a.lines != b.lines ? b.lines.compareTo(a.lines) : byPath(a, b);
    });
  all = [for (final c in all) if (!_isWeb(c)) c];
  final configs = all.where((c) => c.kind == ScanFileReason.config).toList()
    ..sort((a, b) {
      final r = _configRank(a.path).compareTo(_configRank(b.path));
      return r != 0 ? r : (a.depth != b.depth ? a.depth.compareTo(b.depth) : byPath(a, b));
    });
  final entries = all.where((c) => c.kind == ScanFileReason.entry).toList()
    ..sort((a, b) {
      final r = _entryRank(a.path).compareTo(_entryRank(b.path));
      return r != 0 ? r : byPath(a, b);
    });
  final code = all.where((c) => c.kind == ScanFileReason.large).toList()
    ..sort((a, b) => a.lines != b.lines ? b.lines.compareTo(a.lines) : byPath(a, b));
  final apis = [for (final c in code) if (_isApi(c.path)) c];
  final large = [for (final c in code) if (!_isApi(c.path)) c];

  const max = ScanReport.maxFilesToSend;
  final picked = <_Candidate>[
    ...configs.take(2),
    ...entries.take(1),
    ...apis.take(2),
    ...configs.skip(2).take(1),
    ...entries.skip(1).take(1),
  ];
  for (final c in [...configs.skip(3), ...entries.skip(2), ...apis.skip(2), ...large, ...web]) {
    if (picked.length >= max) break;
    picked.add(c);
  }
  final chosen = picked.take(max).toList()
    ..sort((a, b) {
      final r = a.kind.index.compareTo(b.kind.index);
      if (r != 0) return r;
      return picked.indexOf(a).compareTo(picked.indexOf(b));
    });
  return chosen;
}

/// 뽑힌 파일만 다시 읽는다. 훑은 뒤 지워졌거나 못 읽게 됐으면 null(그 파일은 빠진다).
Future<ScanFile?> _readPicked(Directory root, _Candidate c) async {
  final text = await _readCode(File('${root.path}/${c.path}'));
  if (text == null) return null;
  final lines = text.split('\n');
  if (lines.length <= ScanReport.maxLinesPerFile) return ScanFile(path: c.path, text: text, reason: c.kind);
  return ScanFile(
    path: c.path,
    text: lines.take(ScanReport.maxLinesPerFile).join('\n'),
    reason: c.kind,
    truncated: true,
  );
}

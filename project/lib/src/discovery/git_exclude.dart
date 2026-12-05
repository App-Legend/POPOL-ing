import 'dart:io';

/// 폴더가 Git 저장소면 `info/exclude` 에 [fileName] 한 줄을 더한다(이미 있으면 그대로).
///
/// `.gitignore` 는 저장소에 올라가는 파일이라 바꾸면 그 자체가 변경으로 보인다. exclude 는 내 컴퓨터에만 있다.
/// `.git` 이 파일(worktree·서브모듈)이면 그 안의 `gitdir:` 을 따라가 실제 Git 폴더를 찾는다.
/// worktree 는 `commondir` 가 가리키는 원래 저장소의 exclude 를 쓴다(Git 도 거기서 읽는다).
Future<void> addGitExclude(String folderPath, String fileName) async {
  final git = await _gitDir(folderPath);
  if (git == null) return;
  final file = File('${git.path}${Platform.pathSeparator}info${Platform.pathSeparator}exclude');
  final text = await file.exists() ? await file.readAsString() : '';
  if (text.split('\n').any((l) => l.trim() == fileName)) return;
  await file.parent.create(recursive: true);
  await file.writeAsString('$text${text.isEmpty || text.endsWith('\n') ? '' : '\n'}$fileName\n');
}

/// exclude 가 있는 Git 폴더. 저장소가 아니거나 가리키는 곳이 진짜 Git 폴더(`HEAD` 가 있음)가 아니면 null.
/// 폴더 안 `.git` 파일은 남이 만든 것일 수 있어서, 엉뚱한 곳에 쓰지 않게 `HEAD` 로 확인한다.
Future<Directory?> _gitDir(String folderPath) async {
  final sep = Platform.pathSeparator;
  final dot = '$folderPath$sep.git';
  if (await Directory(dot).exists()) return Directory(dot);
  final pointer = File(dot);
  if (!await pointer.exists()) return null;
  final first = (await pointer.readAsString()).split('\n').first.trim();
  if (!first.startsWith('gitdir:')) return null;
  final dir = Directory(_resolve(folderPath, first.substring('gitdir:'.length).trim()));
  if (!await File('${dir.path}${sep}HEAD').exists()) return null;
  final common = File('${dir.path}${sep}commondir');
  if (!await common.exists()) return dir; // 서브모듈
  final origin = Directory(_resolve(dir.path, (await common.readAsString()).trim()));
  return await File('${origin.path}${sep}HEAD').exists() ? origin : null;
}

/// [path] 가 절대 경로면 그대로, 상대 경로면 [base] 기준으로 푼다(Windows 의 `C:\` 도 절대 경로).
String _resolve(String base, String path) {
  if (path.startsWith('/') || path.startsWith(r'\\') || RegExp(r'^[A-Za-z]:[\\/]').hasMatch(path)) return path;
  return Uri.directory(base).resolve(path.replaceAll('\\', '/')).toFilePath();
}

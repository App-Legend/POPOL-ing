import 'dart:io';

/// 폴더가 Git 저장소면 `.git/info/exclude` 에 [fileName] 한 줄을 더한다(이미 있으면 그대로).
///
/// `.gitignore` 는 저장소에 올라가는 파일이라 바꾸면 그 자체가 변경으로 보인다. exclude 는 내 컴퓨터에만 있다.
/// `.git` 이 파일(worktree·서브모듈)이면 실제 위치를 따라가지 않고 건너뛴다.
Future<void> addGitExclude(String folderPath, String fileName) async {
  final git = Directory('$folderPath${Platform.pathSeparator}.git');
  if (!await git.exists()) return;
  final file = File('${git.path}${Platform.pathSeparator}info${Platform.pathSeparator}exclude');
  final text = await file.exists() ? await file.readAsString() : '';
  if (text.split('\n').any((l) => l.trim() == fileName)) return;
  await file.parent.create(recursive: true);
  await file.writeAsString('$text${text.isEmpty || text.endsWith('\n') ? '' : '\n'}$fileName\n');
}

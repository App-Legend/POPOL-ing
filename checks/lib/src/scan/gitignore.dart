/// `.gitignore` 를 읽어 경로가 빠지는지 판단한다(AI-04 규칙 검사용).
///
/// 자주 쓰는 문법만 지원한다: 빈 줄·`#` 주석, `!` 되살리기, 끝 `/`(폴더만), 앞이나 가운데 `/`(그 .gitignore 기준),
/// `*`·`?`·`**`, `\` 로 감싼 글자. 대괄호(`[abc]`) 같은 드문 문법은 글자 그대로 본다.
library;

class GitignoreRule {
  GitignoreRule._(this.base, this._regex, {required this.negate, required this.dirOnly});

  /// 이 규칙이 적힌 `.gitignore` 의 폴더(프로젝트 기준, `/` 로 이음). 맨 위면 빈 문자열.
  final String base;
  final RegExp _regex;
  final bool negate;
  final bool dirOnly;

  /// [relPath](프로젝트 기준)가 이 규칙에 걸리는가. 되살리기(`!`)도 '걸림'으로 답한다.
  bool matches(String relPath, {required bool isDir}) {
    if (dirOnly && !isDir) return false;
    final String sub;
    if (base.isEmpty) {
      sub = relPath;
    } else if (relPath.startsWith('$base/')) {
      sub = relPath.substring(base.length + 1);
    } else {
      return false;
    }
    return _regex.hasMatch(sub);
  }

  /// `.gitignore` 한 줄을 규칙으로. 규칙이 아닌 줄(빈 줄·주석)은 null.
  static GitignoreRule? parse(String line, {String base = ''}) {
    var p = line.replaceAll('\r', '');
    // 끝 공백은 `\ ` 로 감싸지 않았으면 버린다.
    while (p.endsWith(' ') && !p.endsWith(r'\ ')) {
      p = p.substring(0, p.length - 1);
    }
    if (p.isEmpty || p.startsWith('#')) return null;
    var negate = false;
    if (p.startsWith('!')) {
      negate = true;
      p = p.substring(1);
    } else if (p.startsWith(r'\!') || p.startsWith(r'\#')) {
      p = p.substring(1);
    }
    var dirOnly = false;
    if (p.endsWith('/')) {
      dirOnly = true;
      p = p.substring(0, p.length - 1);
    }
    if (p.isEmpty) return null;
    // 가운데나 앞에 / 가 있으면 그 .gitignore 기준 경로, 없으면 어느 깊이의 이름이든.
    final anchored = p.contains('/');
    if (p.startsWith('/')) p = p.substring(1);
    final body = _globToRegex(p);
    final source = anchored ? '^$body\$' : '^(?:.*/)?$body\$';
    return GitignoreRule._(base, RegExp(source), negate: negate, dirOnly: dirOnly);
  }

  static String _globToRegex(String glob) {
    final out = StringBuffer();
    var i = 0;
    while (i < glob.length) {
      final c = glob[i];
      if (c == '*') {
        final double = i + 1 < glob.length && glob[i + 1] == '*';
        if (double) {
          final atStart = i == 0 || glob[i - 1] == '/';
          final slashAfter = i + 2 < glob.length && glob[i + 2] == '/';
          final atEnd = i + 2 == glob.length;
          if (atStart && slashAfter) {
            out.write('(?:.*/)?'); // `**/` : 0개 이상의 폴더
            i += 3;
            continue;
          }
          if (atStart && atEnd) {
            out.write('.*'); // 끝 `/**` : 안의 모든 것
            i += 2;
            continue;
          }
          out.write('[^/]*');
          i += 2;
          continue;
        }
        out.write('[^/]*');
      } else if (c == '?') {
        out.write('[^/]');
      } else if (c == r'\' && i + 1 < glob.length) {
        out.write(RegExp.escape(glob[i + 1]));
        i += 2;
        continue;
      } else {
        out.write(RegExp.escape(c));
      }
      i++;
    }
    return out.toString();
  }
}

/// 여러 `.gitignore` 의 규칙. 위(부모) 폴더 규칙 뒤에 아래(자식) 폴더 규칙이 오고, 마지막으로 걸린 규칙이 이긴다.
class GitignoreRules {
  GitignoreRules([List<GitignoreRule> rules = const []]) : _rules = [...rules];

  final List<GitignoreRule> _rules;

  bool get isEmpty => _rules.isEmpty;

  /// [base] 폴더의 `.gitignore` 내용을 더한 새 규칙 묶음.
  GitignoreRules withFile(String content, {String base = ''}) => GitignoreRules([
        ..._rules,
        for (final line in content.split('\n')) ?GitignoreRule.parse(line, base: base),
      ]);

  bool ignores(String relPath, {required bool isDir}) {
    var ignored = false;
    for (final rule in _rules) {
      if (rule.matches(relPath, isDir: isDir)) ignored = !rule.negate;
    }
    return ignored;
  }
}

/// 비밀값처럼 보이는 줄 찾기(AI-04 "앱이 확인" 줄). 값은 돌려주지 않고 줄인지 아닌지만 답한다.
///
/// D 의 보내기 전 가리기(`ai/` redact)와 같은 모양을 보되, 세는 쪽이라 헛것을 줄인다:
/// - 이름은 비밀값을 뜻하는 말만 본다(`keyboard` 처럼 KEY 가 들어간 평범한 이름은 세지 않는다).
/// - 빈 값·`${DB_PASSWORD}`·`<비밀번호>`·`process.env.X` 처럼 자리만 잡아 둔 값은 세지 않는다.
/// - 코드 파일에서는 따옴표로 감싼 값만 센다(`password = TextEditingController()` 같은 코드는 비밀값이 아니다).
library;

/// 이름에 이 말이 들어가면 비밀값 이름으로 본다.
final _secretName = RegExp(
  r'(password|passwd|pwd|secret|token|credential|private[_.-]?key|api[_.-]?key|access[_.-]?key|signing[_.-]?key|'
  r'encryption[_.-]?key|master[_.-]?key|client[_.-]?key|auth[_.-]?key)',
  caseSensitive: false,
);

/// `이름 = 값`, `이름: 값`, `"이름": "값"`. 값은 따옴표 문자열이나 공백·쉼표 전까지.
final _assignment = RegExp(
  r'''([A-Za-z0-9_.-]+)["']?\s*(?::|=)(?!=)\s*((?:Bearer\s+)?(?:"[^"\n]*"|'[^'\n]*'|[^\s"',;]+))''',
);

/// 이름 없이 나와도 모양만으로 알 수 있는 비밀값.
final _shapes = [
  RegExp(r'-----BEGIN [A-Z ]*PRIVATE KEY-----'),
  RegExp(r'\bBearer\s+[A-Za-z0-9._~+/=-]{8,}'),
  RegExp(r'\bAIza[0-9A-Za-z_-]{30,}'), // Google API 키
  RegExp(r'\bAQ\.[0-9A-Za-z_-]{20,}'), // Google API 키(새 모양)
  RegExp(r'\bgh[pousr]_[A-Za-z0-9]{20,}'), // GitHub 토큰
  RegExp(r'\bsk-[A-Za-z0-9_-]{20,}'),
  RegExp(r'\bAKIA[0-9A-Z]{16}\b'), // AWS 접근 키
  RegExp(r'\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}'), // JWT
];

/// 주소 안의 `사용자:비밀번호@`.
final _urlCredentials = RegExp(r'://[^/\s:@]+:([^/\s@]+)@');

/// 자리만 잡아 둔 값.
final _placeholder = RegExp(
  r'^(?:\$\{.*\}|\$[A-Za-z_][A-Za-z0-9_]*|<.*>|\{\{.*|%.*%|\*+|x{3,}|\.{3,}|'
  r'(?:process\.env|os\.environ|os\.getenv|System\.getenv|Platform\.environment|import\.meta\.env)\b.*|env\(.*|ENV\[.*|'
  r'changeme|change[_-]?me|your[_-].*|example.*|dummy|test|null|none|nil|undefined|true|false|'
  r'string|str|int|number|bool|boolean|required|optional)$',
  caseSensitive: false,
);

/// 따옴표 값만 비밀값으로 보는 코드 파일 확장자.
const _codeExtensions = {
  'dart', 'js', 'jsx', 'ts', 'tsx', 'mjs', 'cjs', 'py', 'java', 'kt', 'kts', 'go', 'rs', 'rb', 'php', 'cs', 'swift',
  'c', 'cc', 'cpp', 'h', 'hpp', 'scala', 'vue', 'svelte',
};

/// [path] 파일의 한 줄 [line] 이 비밀값처럼 보이는가.
bool looksLikeSecretLine(String line, {required String path}) {
  if (_shapes.any((s) => s.hasMatch(line))) return true;
  for (final m in _urlCredentials.allMatches(line)) {
    if (!_isPlaceholder(m[1]!)) return true;
  }
  final code = _codeExtensions.contains(_extension(path));
  for (final m in _assignment.allMatches(line)) {
    if (!_secretName.hasMatch(m[1]!)) continue;
    var value = m[2]!;
    if (value.startsWith('Bearer')) value = value.substring(6).trim();
    final quoted = value.length >= 2 &&
        ((value.startsWith('"') && value.endsWith('"')) || (value.startsWith("'") && value.endsWith("'")));
    if (code && !quoted) continue;
    if (quoted) value = value.substring(1, value.length - 1);
    if (!_isPlaceholder(value)) return true;
  }
  return false;
}

bool _isPlaceholder(String value) {
  final v = value.trim();
  return v.isEmpty || _placeholder.hasMatch(v);
}

String _extension(String path) {
  final name = path.split('/').last;
  final dot = name.lastIndexOf('.');
  return dot <= 0 ? '' : name.substring(dot + 1).toLowerCase();
}

/// 주소의 `${이름}` 을 프로젝트 `.env` 값으로 바꾼다(FR-18: 비밀값은 `.env` 로만 참조).
///
/// `popoling.yaml` 은 저장소에 올라가므로 토큰·비밀번호는 `${API_TOKEN}` 처럼 이름만 적고,
/// 값은 Git 에 올리지 않는 `.env` 에 둔다. 바꾼 값은 확인 요청에만 쓰고 화면·기록에는 남기지 않는다.
library;

import 'dart:io';

final envRef = RegExp(r'\$\{([A-Za-z_][A-Za-z0-9_]*)\}');

/// `.env` 의 `이름=값`. 파일이 없거나 읽을 수 없으면 빈 맵.
///
/// 주석·빈 줄·`export ` 앞말을 처리하고, 따옴표 값은 닫는 따옴표까지만 값으로 본다.
/// 따옴표가 없으면 공백 뒤 `#` 부터는 주석이다(`PW=abc # 메모` → `abc`). 공백 없이 붙은 `#`(`abc#def`)은 값이다.
/// 비밀값을 가리는 데도 쓰므로 주석이 값에 섞이면 안 된다(#192). `runner/` 의 `readEnvFile` 과 같은 규칙이다.
Map<String, String> readEnvMap(String path) {
  try {
    final file = File(path);
    if (!file.existsSync()) return const {};
    final env = <String, String>{};
    for (var line in file.readAsLinesSync()) {
      line = line.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      if (line.startsWith(RegExp(r'export\s'))) line = line.substring(7).trimLeft();
      final eq = line.indexOf('=');
      if (eq <= 0) continue;
      final raw = line.substring(eq + 1);
      var value = raw.trim();
      final close = value.startsWith('"') || value.startsWith("'") ? value.indexOf(value[0], 1) : -1;
      if (close > 0) {
        value = value.substring(1, close); // 닫는 따옴표 뒤(주석 등)는 버린다
      } else if (raw.indexOf(RegExp(r'\s#')) case final hash when hash >= 0) {
        value = raw.substring(0, hash).trim();
      }
      env[line.substring(0, eq).trim()] = value;
    }
    return env;
  } on FileSystemException {
    return const {};
  }
}

/// [text] 의 `${이름}` 을 [env] 값으로 바꾼 결과, 그때 쓴 값(이름 → 값), `.env` 에 없는 이름.
({String text, Map<String, String> used, List<String> missing}) expandEnvRefs(String text, Map<String, String> env) {
  final used = <String, String>{};
  final missing = <String>[];
  final out = text.replaceAllMapped(envRef, (m) {
    final name = m[1]!;
    final value = env[name];
    if (value == null || value.isEmpty) {
      if (!missing.contains(name)) missing.add(name);
      return m[0]!;
    }
    used[name] = value;
    return value;
  });
  return (text: out, used: used, missing: missing);
}

/// [text] 안에 들어간 [used] 값을 다시 `${이름}` 으로 되돌린다. 확인 결과(대상·실패 이유)에 비밀값이 남지 않게.
String hideEnvValues(String text, Map<String, String> used) {
  var out = text;
  // 긴 값부터 되돌려 한 값이 다른 값의 일부일 때도 남지 않게 한다.
  for (final e in used.entries.toList()..sort((a, b) => b.value.length.compareTo(a.value.length))) {
    out = out.replaceAll(e.value, '\${${e.key}}');
  }
  return out;
}

import 'dart:io';

/// 원격 항목 주소의 `${이름}` 을 프로젝트 `.env` 값으로 바꾼다(FR-18: 비밀값은 `.env` 로만 참조).
///
/// `popoling.yaml` 은 저장소에 올라가므로 토큰·비밀번호는 `${API_TOKEN}` 처럼 이름만 적고,
/// 값은 Git 에 올리지 않는 `.env` 에 둔다. 바꾼 값은 확인 요청에만 쓰고 화면·기록에는 남기지 않는다.
final envRef = RegExp(r'\$\{([A-Za-z_][A-Za-z0-9_]*)\}');

/// `.env` 의 `이름=값`. 파일이 없거나 읽을 수 없으면 빈 맵. 주석·빈 줄은 건너뛰고 값의 앞뒤 따옴표는 뗀다.
Map<String, String> readEnvMap(String path) {
  try {
    final file = File(path);
    if (!file.existsSync()) return const {};
    return {
      for (final line in file.readAsLinesSync())
        if (!line.trimLeft().startsWith('#') && line.contains('='))
          line.substring(0, line.indexOf('=')).replaceFirst(RegExp(r'^\s*export\s+'), '').trim():
              line.substring(line.indexOf('=') + 1).trim().replaceAll(RegExp(r'''^["']|["']$'''), ''),
    };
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

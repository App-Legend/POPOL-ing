/// 설치할 버전 고르기(#88, FR-07). popoling.yaml `requires` 의 버전 조건에서 brew·winget·nvm 에 넘길 버전을 정한다.
library;

import '../env/version.dart';

/// 버전을 고르지 않고 최신을 설치하는 도구.
const _latestOnly = {'go', 'git', 'docker'};

/// 조건이 없을 때 설치할 버전(LTS). 여기에 없는 도구는 버전 없이 설치한다. node 는 `lts` 별칭이 brew 에 없어 숫자로 둔다.
const _defaults = {'node': '22', 'java': '21', 'python': '3.12'};

final _condition = RegExp(r'^(>=|>|=)?(\d+(?:\.\d+)*)$');

/// [tool] 을 [range] 에 맞게 설치할 버전. 정하지 못하면 null(앱이 버전을 지어내지 않고 안내만 한다).
///
/// - 조건이 없으면 [_defaults](없으면 `''`, 버전 없이 설치).
/// - 아래 경계(`>=X`, `>X`, `=X`, 연산자 없음)의 주 버전. `>X` 는 다음 주 버전.
/// - node 는 세 자리까지 적은 버전은 그대로(nvm 은 딱 그 버전을 설치할 수 있다). python 은 `3.12` 처럼 두 자리.
/// - 아래 경계가 없거나 고른 버전이 조건에 맞지 않으면 null.
String? pickVersion(String tool, String? range) {
  if (_latestOnly.contains(tool)) return '';
  if (range == null || range.trim().isEmpty) return _defaults[tool] ?? '';
  String? picked;
  for (final c in range.trim().split(RegExp(r'\s+'))) {
    final m = _condition.firstMatch(c);
    if (m == null) continue; // <, <= 는 아래 경계가 아니다(못 읽는 조건은 아래 versionAllows 가 거른다)
    final parts = m[2]!.split('.');
    final strict = m[1] == '>';
    picked = switch (tool) {
      'node' when !strict && parts.length == 3 => m[2],
      'python' when parts.length < 2 => null,
      'python' => '${parts[0]}.${int.parse(parts[1]) + (strict ? 1 : 0)}',
      _ => '${int.parse(parts[0]) + (strict ? 1 : 0)}',
    };
    break;
  }
  if (picked == null) return null;
  return versionAllows(range, picked) == true ? picked : null;
}

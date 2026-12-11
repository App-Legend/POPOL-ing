/// 설치할 버전 고르기(#88, FR-07). popoling.yaml `requires` 의 버전 조건에서 brew·winget·nvm 에 넘길 버전을 정한다.
library;

import '../env/version.dart';

/// 버전을 고르지 않고 최신을 설치하는 도구.
const _latestOnly = {'go', 'git', 'docker'};

/// 조건이 없을 때 설치할 버전(LTS). 여기에 없는 도구는 버전 없이 설치한다. node 는 `lts` 별칭이 brew 에 없어 숫자로 둔다.
const _defaults = {'node': '22', 'java': '21', 'python': '3.12'};

/// #307 에서 더한 도구의 최신(2026-12 기준) 버전. 조건이 이 버전을 허락하면 최신을 설치한다.
/// [_numbered] 는 버전 없는 설치 이름이 없어(winget) 이 값을 기본 버전으로 쓴다.
const _latest = {
  'dart': '3.14.1', 'pnpm': '12.28.0', 'yarn': '1.22.22', 'rustc': '1.100.1', 'cargo': '1.100.1',
  'ruby': '3.4', 'php': '8.4', 'dotnet': '10',
};
const _numbered = {'ruby', 'php', 'dotnet'};

final _condition = RegExp(r'^(>=|>|=)?(\d+(?:\.\d+)*)$');

/// [tool] 을 [range] 에 맞게 설치할 버전. 정하지 못하면 null(앱이 버전을 지어내지 않고 안내만 한다).
///
/// - 조건이 없으면 [_defaults](없으면 `''`, 버전 없이 설치).
/// - 아래 경계(`>=X`, `>X`, `=X`, 연산자 없음)의 주 버전. `>X` 는 다음 주 버전.
/// - node 는 세 자리까지 적은 버전은 그대로(nvm 은 딱 그 버전을 설치할 수 있다). python 은 `3.12` 처럼 두 자리.
/// - 아래 경계가 없거나 고른 버전이 조건에 맞지 않으면 null.
String? pickVersion(String tool, String? range) {
  if (_latestOnly.contains(tool)) return '';
  if (_latest[tool] case final latest?) return _pickAdded(tool, range, latest);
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

/// 조건이 없거나 최신으로 되면 최신(`''`, [_numbered] 는 기본 버전), 하나로 고정돼 있거나 최신이 안 되면 그 아래 경계.
/// dotnet 은 조건이 있으면 늘 아래 경계의 주 버전이다. .NET 앱은 기본으로 더 높은 주 버전에서 실행되지 않는다.
String? _pickAdded(String tool, String? range, String latest) {
  final numbered = _numbered.contains(tool);
  final fallback = numbered ? latest : '';
  if (range == null || range.trim().isEmpty) return fallback;
  for (final c in range.trim().split(RegExp(r'\s+'))) {
    final m = _condition.firstMatch(c);
    if (m == null) continue;
    final parts = m[2]!.split('.');
    final pinned = m[1] == null || m[1] == '=';
    // `=3` 처럼 앞자리만 고정한 건 최신이 맞으면 최신으로 충분하다.
    final loose = tool != 'dotnet' && (!pinned || parts.length == 1 || (numbered && parts.length == 2));
    if (loose && versionAllows(range, latest) == true) return fallback;
    if (m[1] == '>') return null;
    final version = switch (tool) {
      'dart' => [...parts, '0', '0'].take(3).join('.'), // 설치 이름이 세 자리다
      'ruby' || 'php' => [...parts, '0'].take(parts.length < 3 ? 2 : parts.length).join('.'),
      'dotnet' => parts.length < 3 ? parts.first : m[2]!,
      _ => m[2]!,
    };
    return versionAllows(range, version) == true ? version : null;
  }
  return versionAllows(range, latest) == true ? fallback : null;
}

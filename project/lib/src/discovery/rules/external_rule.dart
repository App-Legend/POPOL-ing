import 'package:popoling_core/models.dart';

import 'folder_reader.dart';
import 'found_collector.dart';
import 'parts_rule.dart';

/// 외부 연결(클라우드) 하나를 알아보는 단서.
class _Cloud {
  const _Cloud(this.name, {this.names = const [], this.prefixes = const [], this.envPrefix, this.files = const []});
  final String name;
  final List<String> names;
  final List<String> prefixes;
  final String? envPrefix;

  /// 이 서비스를 쓴다는 단서가 되는 설정 파일 이름.
  final List<String> files;
}

const _clouds = [
  _Cloud('AWS', names: ['aws-sdk', 'boto3'], prefixes: ['@aws-sdk/', 'software.amazon.awssdk'], envPrefix: 'AWS_'),
  _Cloud('Firebase', names: ['firebase', 'firebase-admin'], envPrefix: 'FIREBASE_', files: ['firebase.json']),
  _Cloud('Supabase', names: ['@supabase/supabase-js', 'supabase'], envPrefix: 'SUPABASE_'),
  _Cloud('Google Cloud', prefixes: ['@google-cloud/', 'google-cloud-']),
  _Cloud('Azure', prefixes: ['@azure/']),
  _Cloud('Vercel', names: ['vercel'], prefixes: ['@vercel/'], envPrefix: 'VERCEL_', files: ['vercel.json']),
  _Cloud('Netlify', names: ['netlify'], prefixes: ['@netlify/'], envPrefix: 'NETLIFY_', files: ['netlify.toml']),
  _Cloud('Stripe', names: ['stripe'], prefixes: ['@stripe/'], envPrefix: 'STRIPE_'),
];

/// 예시 환경변수 파일. 실제 `.env` 는 읽지 않는다.
const envExampleFiles = ['.env.example', '.env.sample'];

/// 클라우드 SDK 의존성·설정 파일 이름·예시 환경변수 이름으로 외부 연결을 찾는다. 값은 담지 않는다.
Future<List<FoundThing>> findExternals(FolderReader r, List<ProjectPart> parts) async {
  final found = FoundCollector();
  final deps = {for (final p in parts) p: await partDependencies(r, p.path)};
  final envNames = <String, List<String>>{}; // 파일 → 변수 이름들
  for (final dir in {'.', ...parts.map((p) => p.path)}) {
    for (final f in envExampleFiles) {
      final t = await r.text(inPart(dir, f));
      if (t == null) continue;
      envNames[inPart(dir, f)] = [
        for (final line in t.split('\n'))
          if (line.contains('=') && !line.trimLeft().startsWith('#')) line.split('=').first.trim(),
      ];
    }
  }
  for (final c in _clouds) {
    for (final MapEntry(key: part, value: d) in deps.entries) {
      for (final n in c.names) {
        if (d.has(n)) found.add(c.name, Evidence(path: part.evidence.path, detail: d.found(n)));
      }
      for (final p in c.prefixes) {
        if (d.hasPrefix(p)) found.add(c.name, Evidence(path: part.evidence.path, detail: d.found(p)));
      }
    }
    for (final dir in {'.', ...parts.map((p) => p.path)}) {
      for (final f in c.files) {
        if (await r.exists(inPart(dir, f))) found.add(c.name, Evidence(path: inPart(dir, f)));
      }
    }
    if (c.envPrefix case final String prefix) {
      for (final MapEntry(key: file, value: names) in envNames.entries) {
        final name = names.where((n) => n.startsWith(prefix)).firstOrNull;
        if (name != null) found.add(c.name, Evidence(path: file, detail: name));
      }
    }
  }
  return found.toList();
}

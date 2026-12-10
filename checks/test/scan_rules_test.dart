import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_checks/src/scan/gitignore.dart';
import 'package:popoling_checks/src/scan/secret_lines.dart';

void main() {
  group('.gitignore', () {
    bool ignored(String rules, String path, {bool isDir = false, String base = ''}) =>
        GitignoreRules().withFile(rules, base: base).ignores(path, isDir: isDir);

    test('이름만 적으면 어느 깊이에서든', () {
      expect(ignored('node_modules/', 'node_modules', isDir: true), isTrue);
      expect(ignored('node_modules/', 'web/node_modules', isDir: true), isTrue);
      expect(ignored('node_modules/', 'node_modules', isDir: false), isFalse, reason: '끝 / 는 폴더만');
      expect(ignored('*.log', 'a/b/c.log'), isTrue);
    });

    test('앞이나 가운데 / 는 그 .gitignore 기준', () {
      expect(ignored('/build', 'build', isDir: true), isTrue);
      expect(ignored('/build', 'app/build', isDir: true), isFalse);
      expect(ignored('doc/*.txt', 'doc/a.txt'), isTrue);
      expect(ignored('doc/*.txt', 'doc/sub/a.txt'), isFalse);
      expect(ignored('generated/', 'api/generated', isDir: true, base: 'api'), isTrue);
      expect(ignored('generated/', 'web/generated', isDir: true, base: 'api'), isFalse);
    });

    test('** 와 ?', () {
      expect(ignored('**/logs', 'a/b/logs', isDir: true), isTrue);
      expect(ignored('**/logs', 'logs', isDir: true), isTrue);
      expect(ignored('a/**/b', 'a/b', isDir: true), isTrue);
      expect(ignored('a/**/b', 'a/x/y/b', isDir: true), isTrue);
      expect(ignored('out/**', 'out/x/y.js'), isTrue);
      expect(ignored('file?.txt', 'file1.txt'), isTrue);
      expect(ignored('file?.txt', 'file10.txt'), isFalse);
    });

    test('! 되살리기, 주석·빈 줄, 마지막 규칙이 이긴다', () {
      const rules = '# 로그\n\n*.log\n!keep.log\n';
      expect(ignored(rules, 'a.log'), isTrue);
      expect(ignored(rules, 'keep.log'), isFalse);
      expect(ignored('!keep.log\n*.log\n', 'keep.log'), isTrue);
    });

    test('.env 류', () {
      expect(ignored('.env', '.env'), isTrue);
      expect(ignored('.env*', '.env'), isTrue);
      expect(ignored('*.env', '.env'), isTrue);
      expect(ignored('.env.local', '.env'), isFalse);
    });
  });

  group('비밀값 줄', () {
    bool secret(String line, {String path = 'config/app.yml'}) => looksLikeSecretLine(line, path: path);

    test('설정 파일의 비밀값 이름 = 값', () {
      expect(secret('    password: s3cret-sample'), isTrue);
      expect(secret('DB_PASSWORD=hunter22', path: '.env.example'), isTrue);
      expect(secret('spring.datasource.password=abc123', path: 'application.properties'), isTrue);
      expect(secret('"apiKey": "AB12cd34EF"', path: 'firebase.json'), isTrue);
      expect(secret('client_secret = "xyz789"', path: 'settings.toml'), isTrue);
    });

    test('자리만 잡은 값은 아니다', () {
      expect(secret('password:'), isFalse);
      expect(secret(r'password: ${DB_PASSWORD}'), isFalse);
      expect(secret('password: <비밀번호>'), isFalse);
      expect(secret('API_KEY=your-key-here', path: '.env.example'), isFalse);
      expect(secret('token: changeme'), isFalse);
      expect(secret('password: "********"'), isFalse);
      expect(secret('password: {{ .Values.db.password }}'), isFalse);
    });

    test('비밀값 이름이 아닌 KEY 는 세지 않는다', () {
      expect(secret('keyboard: qwerty'), isFalse);
      expect(secret('monkey = banana'), isFalse);
      expect(secret('primaryKey: id'), isFalse);
    });

    test('코드 파일은 따옴표로 감싼 값만', () {
      expect(secret("const password = 'module-secret';", path: 'src/a.js'), isTrue);
      expect(secret('final password = TextEditingController();', path: 'lib/a.dart'), isFalse);
      expect(secret('const token = process.env.TOKEN;', path: 'src/a.js'), isFalse);
      expect(secret("token = os.environ['TOKEN']", path: 'app.py'), isFalse);
      expect(secret('if (password == input) {', path: 'src/a.js'), isFalse);
      expect(secret("password: ''", path: 'src/a.ts'), isFalse);
    });

    test('모양만으로 알 수 있는 키와 주소 안 비밀번호', () {
      expect(secret('-----BEGIN RSA PRIVATE KEY-----', path: 'id_rsa'), isTrue);
      expect(secret('key: AIzaSyA1234567890abcdefghijklmnopqrstu'), isTrue);
      expect(secret('ghp_abcdefghijklmnopqrstuvwxyz0123', path: 'notes.txt'), isTrue);
      expect(secret('Authorization: Bearer abcdefgh12345678'), isTrue);
      expect(secret('url: jdbc:mysql://shop:pa55word@localhost/shop'), isTrue);
      expect(secret(r'url: mysql://shop:${DB_PASSWORD}@localhost/shop'), isFalse);
      expect(secret('url: jdbc:mysql://localhost:3306/shop'), isFalse);
    });

    test('ai/ 보내기 전 가리기와 같은 키 모양도 이름 없이 센다', () {
      expect(secret('sk-abcdefghijklmnopqrstuvwx', path: 'notes.txt'), isTrue); // OpenAI 류
      expect(secret('AQ.abcdefghijklmnopqrstuvwx', path: 'notes.txt'), isTrue); // Google 새 모양
      expect(secret('eyJhbGciOiJI.eyJzdWIiOiIx.c2lnbmF0dXJl', path: 'notes.txt'), isTrue); // JWT
      expect(secret('AKIAABCDEFGHIJKLMNOP', path: 'notes.txt'), isTrue); // AWS 접근 키
    });

    test('키 모양과 비슷하지만 짧거나 다른 글자는 아니다', () {
      expect(secret('pip install scikit-learn sk-short', path: 'README.md'), isFalse);
      expect(secret('AKIAabcdefghijklmnop', path: 'notes.txt'), isFalse); // AWS 키는 대문자·숫자만
      expect(secret('eyJhbGciOiJI', path: 'notes.txt'), isFalse); // 점으로 나뉜 세 조각이 아님
    });
  });
}

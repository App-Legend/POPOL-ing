import 'dart:async';
import 'dart:io';

import 'package:popoling_core/contracts.dart';

import 'failure_reason.dart';

/// [HttpProbe] 진짜 구현. GET 을 한 번 보내고 응답 코드만 본다(본문은 읽고 버린다).
///
/// 리다이렉트는 따라가지 않는다. 모든 실패는 예외 대신 `ok: false` 결과로 돌려준다.
/// 결과의 `target` 에는 [maskUrlSecrets] 로 비밀값을 가린 주소를 남긴다. 요청은 원래 주소로 보낸다.
class SystemHttpProbe implements HttpProbe {
  @override
  Future<ProbeResult> get(String url, {int? expectStatus, Duration timeout = HttpProbe.defaultTimeout}) async {
    final target = 'GET ${maskUrlSecrets(url)}';
    ProbeResult fail(String reason) => ProbeResult(target: target, ok: false, failureReason: reason);

    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.isScheme('http') || uri.isScheme('https')) || uri.host.isEmpty) {
      return fail('주소 형식이 잘못됐어요');
    }

    final client = HttpClient()..connectionTimeout = timeout;
    final watch = Stopwatch()..start();
    try {
      final status = await _send(client, uri).timeout(timeout);
      final elapsed = watch.elapsed;
      final ok = expectStatus == null ? status >= 200 && status < 400 : status == expectStatus;
      return ProbeResult(
        target: target,
        ok: ok,
        statusCode: status,
        elapsed: elapsed,
        failureReason: ok ? null : '기대 ${expectStatus ?? '200~399'}, 받은 $status',
      );
    } on TimeoutException {
      return fail(timedOutReason(timeout));
    } on SocketException catch (e) {
      return fail(connectFailureReason(e, watch.elapsed, timeout));
    } on HandshakeException {
      return fail('보안 연결(HTTPS) 실패');
    } on HttpException {
      return fail('HTTP 응답을 읽지 못함');
    } finally {
      client.close(force: true);
    }
  }

  Future<int> _send(HttpClient client, Uri uri) async {
    final request = await client.getUrl(uri);
    request.followRedirects = false;
    final response = await request.close();
    await response.drain<void>();
    return response.statusCode;
  }
}

const _mask = '••••••';

/// 주소 안의 `사용자:비밀번호@`·`토큰@`.
final _userInfo = RegExp(r'(://)[^/?#@\s]+@');

/// `?token=…`·`&api_key=…`·`#access_token=…` 처럼 이름이 비밀값을 뜻하는 값.
final _secretParam = RegExp(
  r'([?&;#])([^=&#;\s]*(?:token|key|secret|password|passwd|pwd|pass|auth|signature|sig|credential)[^=&#;\s]*)=([^&#;\s]*)',
  caseSensitive: false,
);

/// 화면·기록에 남길 주소. 사용자가 `popoling.yaml` 주소에 비밀값을 직접 적었어도
/// 원격 카드·헬스체크 칸·`qa-history.json` 에 평문으로 남지 않게 가린다(비밀값은 `.env` 로만, FR-18).
/// 넉넉하게 가린다. 평범한 값이 조금 더 가려지는 것은 괜찮지만 비밀값이 보이면 안 되기 때문이다.
String maskUrlSecrets(String url) => url
    .replaceAllMapped(_userInfo, (m) => '${m[1]}$_mask@')
    .replaceAllMapped(_secretParam, (m) => m[3]!.isEmpty ? m[0]! : '${m[1]}${m[2]}=$_mask');

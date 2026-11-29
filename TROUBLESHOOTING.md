# 문제 해결 기록

한 번 겪은 문제를 **문제 → 원인 → 해결** 순서로 남겨요. 비슷한 증상이 보이면 여기부터 확인하세요. 새로 겪으면 맨 위에 추가해요.

형식:

```md
## <증상을 사용자가 본 그대로 한 줄>

- **날짜:** YYYY-MM-DD
- **문제:** <무엇이 보였나, 오류 문구·코드 그대로>
- **원인:** <진짜 원인, 로그·예외 메시지 포함>
- **해결:** `<파일>`의 `<함수>`: <무엇을 바꿨나>
```

---

## macOS CI에서 "앱 쪽 파이프가 끊겨도 중계와 서비스는 계속 돈다"가 가끔 실패

- **날짜:** 2026-11-29
- **문제:** 코드와 상관없는 PR(#117 등)의 `macos 테스트 · 빌드`에서 `runner/test/relay_test.dart`의 이 테스트가 `Expected: <0> Actual: <1>`(reason: 중계가 살아 있다)로 가끔 실패한다. 다시 돌리면 통과한다. 로컬에서는 재현되지 않는다.
- **원인:** 테스트가 중계 PID를 `pgrep -P <셸> -f popoling-relay`로 찾고 맞는 것 중 마지막을 골랐다. 셸이 `중계 | head` 파이프의 자식을 막 복제한 순간에는 `head` 쪽 자식도 셸 명령줄(중계 경로 포함)을 달고 있어서, 느린 CI에서 그 순간에 걸리면 `head`의 PID를 골랐다. `head`는 1바이트를 읽고 끝나 "중계가 죽었다"로 보였다. 중계 자체는 로컬에서 부하를 걸고 80번 돌려도 죽지 않았다.
- **해결:** `runner/test/relay_test.dart`의 `relayPid`: 셸의 자식 중 명령줄이 중계 경로와 똑같은 것만 고른다. 명령줄에 중계 경로가 든 다른 자식을 두는 테스트로 매번 재현해 확인했다.

## `flutter analyze`가 "FormatException: Unterminated string"으로 멈춤

- **날짜:** 2026-11-14
- **문제:** `project/`에서 `flutter analyze`를 실행하면 결과 없이 `Unhandled exception: FormatException: Unterminated string (at character 644)` … `analysis server exited with code 255`가 나온다. 오류 위치에 퍼센트 인코딩된 폴더 경로(`...%E1%84%92...POPOL-ing/project/`)가 보인다.
- **원인:** 확인하지 못함. 저장소 경로의 한글 폴더명(`모바일 통합구현2`)이 분석 서버에 넘어가며 깨진 것으로 추정한다. 코드 문제는 아니다(`dart analyze`는 정상 동작).
- **해결:** 같은 폴더에서 `dart analyze`로 대신 검사한다. CI(영문 경로)에서는 `flutter analyze`가 그대로 돈다. 근본 해결은 저장소를 영문 경로로 옮기는 것(미확인).

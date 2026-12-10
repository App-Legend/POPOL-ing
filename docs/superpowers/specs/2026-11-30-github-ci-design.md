# GitHub 로그인·PR CI 결과 (#85 ②, FR-20) 설계

## 왜

PR의 테스트가 통과했는지 보려면 지금은 브라우저로 GitHub에 들어가야 한다. Git 탭에서 PR마다 CI 결과와 깨진 단계가 바로 보이면 된다. 이 화면은 #97 [원인 분석]과 #85 ③ [합치기]가 붙을 자리다.

## 목표

- Git 탭에 [GitHub로 로그인](OAuth 디바이스 로그인, 기획서 §16의 9번). 확인 창(§10): 넣을 코드·받을 권한(`repo`)·"브라우저에서 코드를 넣고 [허용]을 눌러 주세요", 버튼 [취소]·[코드 복사하고 브라우저 열기].
- 토큰은 OS 보안 저장소(`flutter_secure_storage`)에만 둔다. 화면·로그·설정 파일에 남기지 않는다(§8).
- '브랜치 흐름' 아래 'PR과 CI' 패널: 열린 PR 최근순 10개, PR마다 CI 결과(`통과`·`실패`·`도는 중`·`CI 없음`)와 걸린 시간, 단계(check run)마다 결과·시간, [GitHub에서 보기]. 패널 머리에 [새로고침], 로그인 상태면 [로그아웃].
- 결과를 볼 수 없으면 패널에 이유 한 줄: 로그인 안 함(+[GitHub로 로그인]), GitHub 저장소가 아님, 접근 권한 없음/로그인 만료, 인터넷 연결 안 됨. 그래프는 그대로 보인다(AT-30).

## 하지 않는 것

- PR이 없는 브랜치의 CI(내 판단: FR-20 "브랜치·PR마다" 중 PR만).
- job 안의 세부 step 펼치기. '단계' = GitHub check run(job).
- commit status API. check run 만 읽어서, status 로 결과를 올리는 외부 CI(예: 일부 Jenkins·CircleCI 설정)는 `CI 없음`으로 보인다(리뷰 반영, 한계).
- 자동 새로고침. 탭을 열 때 한 번, [새로고침]으로만 읽는다(사용자 결정).
- [원인 분석](#97), [합치기](③), 실패 로그 내려받기.

## 지킬 것

- 상태는 색만으로 구분하지 않고 글자를 같이 쓴다.
- 토큰을 예외 메시지·로그에 넣지 않는다.
- 내 컴퓨터 저장소는 바꾸지 않는다(읽기만: `git remote get-url origin`, 기존 `_safe` 경유).
- OAuth 앱 Client ID는 공개값이라 코드 상수로 둔다. 비어 있으면(등록 전) [GitHub로 로그인]을 숨기고 "GitHub 연결은 준비 중이에요"를 보인다.

## 방식

| 방식 | 장단점 | 결정 |
|---|---|---|
| A. `runner/` 안에서만 | 계약 변경 없음. 다른 화면에서 쓰려면 나중에 옮겨야 함 | |
| **B. `core/`에 `GitHubCi` 계약, `runner/`가 구현** | 다른 기능도 CI 결과를 읽을 수 있음. `core/` 추가라 1명 승인 | **선택(사용자)** |
| `gh` CLI | 설치·로그인이 필요해 §16의 9번에서 제외 | 제외 |

## 정한 것

- `core/lib/contracts/github_ci.dart`: `GitHubCi`
  - `Future<String?> account()`: 로그인한 GitHub 이름, 없으면 null.
  - `Future<DeviceLogin> startLogin()`: `userCode`, `verificationUri`, `expiresAt`, `interval`.
  - `Future<String> finishLogin(DeviceLogin login)`: 허용될 때까지 기다렸다가 이름을 돌려준다. 거절·만료·취소는 `GitHubLoginFailed(reason)`.
  - `void cancelLogin()`, `Future<void> logout()`.
  - `Future<CiReport> pullRequests(String folder)`: 예외 대신 결과(HttpProbe와 같은 약속).
- `core/lib/models/github_ci.dart`: `DeviceLogin`, `CiReport`(sealed: `CiPulls(pulls)`·`CiUnavailable(reason)`), `CiUnavailableReason`(notGitHub·loggedOut·noAccess·offline), `PullCi`(number, title, head, base, url, state, duration, jobs), `CiJob`(name, state, duration, url), `CiState`(passed·failed·running·none).
- 가짜: `core/lib/fakes/fake_github_ci.dart`, 약속 확인: `core/lib/testing/github_ci_contract.dart`.
- 진짜: `runner/lib/src/github/`. `dart:io HttpClient`, GitHub REST(`/login/device/code`, `/login/oauth/access_token`, `/user`, `/repos/{o}/{r}/pulls?state=open&per_page=10`, `/repos/{o}/{r}/commits/{sha}/check-runs`). 원격 주소는 `https://github.com/o/r(.git)`·`git@github.com:o/r(.git)`만 GitHub로 본다.
- 패키지: `runner/`에 `flutter_secure_storage: ^11.2.0`(사용자 승인).
- 데모 모드(`POPOLING_DEMO`)는 가짜를 등록한다.

## 빌더에게 맡기는 것

- 가짜 HTTP 서버로 테스트하는 방법, 패널 세부 배치, 로그인 확인 창 위젯 구성.
- PR 전체 상태 계산: 하나라도 실패면 `실패`, 하나라도 도는 중이면 `도는 중`, 모두 통과면 `통과`, check run이 없으면 `CI 없음`. 걸린 시간은 가장 이른 시작~가장 늦은 끝.

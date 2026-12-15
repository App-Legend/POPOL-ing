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

## 헬스체크가 [다시 검사]를 누르기 전까지 옛 결과로 보임

- **날짜:** 2026-12-11
- **문제:** [전체 실행]이나 항목 중지를 해도 결과가 안 바뀌었다. 앱을 다시 켜면 처음에는 "통과"로 보이다가 실행하면 "실패"로 바뀌었다.
- **원인:** `health_section.dart`는 열릴 때 저장해 둔 지난 기록만 읽고, 검사는 [다시 검사]·새로고침·검사 추가 때만 했다. 처음의 "통과"는 지난번 결과였다.
- **해결:** `health_section.dart`의 `_checkAfterRun`, `dashboard_screen.dart`의 `_changedAt`: 화면을 열 때와 항목 상태가 바뀐 뒤, 결과가 그보다 오래됐으면 다시 검사한다. 이 컴퓨터 밖으로 보내는 검사가 있으면 자동으로 하지 않는다(PR #342, 아직 dev에 없음).

## `runner` 테스트에서 Git 테스트가 가끔 실패하고, 실패하는 테스트가 매번 다름

- **날짜:** 2026-12-11
- **문제:** Windows에서 `flutter test`를 돌리면 `git_adapter_test.dart`가 1~3개 실패했다. 그 파일만 다시 돌리면 대개 통과했다.
- **원인:** `TimeoutException after 0:00:30.000000: Test timed out after 30 seconds`. 이 PC는 `git commit` 한 번에 약 0.33초가 걸려, Git을 많이 부르는 테스트가 다른 테스트·빌드와 같이 돌면 30초를 넘긴다.
- **해결:** 고치지 않았다. 실패하면 오류가 시간 초과인지 보고, 다른 작업이 없을 때 `flutter test test/git_adapter_test.dart`만 다시 돌린다.

## 검사를 지우면 `popoling.yaml`에 남은 다른 검사의 주석까지 사라짐

- **날짜:** 2026-12-11
- **문제:** 헬스체크 [삭제]를 만들며 확인: `checks` 목록에서 하나를 빼고 저장하면 목록 전체가 새로 써져 주석이 없어졌다.
- **원인:** `file_project_repository.dart`는 목록 항목을 `id`로만 짝 맞췄는데, 검사에는 `id`가 없어 목록을 통째로 다시 썼다.
- **해결:** `project/lib/src/file_project_repository.dart`: `id`가 없으면 `name`으로 짝을 맞춘다. 이름이 겹치면 예전처럼 통째로 쓴다(#308, PR #342, 아직 dev에 없음).

## 앱을 업데이트해도 시스템 아키텍처의 DB에 `timescaledb`가 안 나옴

- **날짜:** 2026-12-11
- **문제:** cleanroom-dashboard 구조 탭의 DB 칸에 compose의 `timescaledb`가 없었다.
- **원인:** 저장된 분석(`project-analysis.json`)이 그 규칙을 넣기(`9db57f9`) 전에 만든 것이었다. 앱은 저장본을 그대로 쓰고, 프로젝트를 등록하거나 [다시 분석]할 때만 새로 분석한다. AI 분석은 예전 저장본에 결과를 더할 뿐이라 갱신되지 않는다.
- **해결:** 코드는 고치지 않았다. 설정 탭 구조 패널의 [다시 분석]을 누른다(지금 규칙이 `timescaledb`를 찾는 것은 확인, 버튼을 누른 뒤 화면은 확인 안 함).

## 포폴링으로 켜면 웹 화면은 뜨는데 DB 데이터가 안 보임 (Docker 볼륨 이름이 달라서)

- **날짜:** 2026-12-09
- **문제:** cleanroom-dashboard를 포폴링으로 켜면 화면과 API는 정상인데 센서 데이터가 비어 있었다. 터미널에서 켰을 때는 보이던 데이터였다. Docker·DB 컨테이너는 모두 `Up`이었다. 터미널에서 `docker compose ps`를 쳐도 아무것도 안 나왔다.
- **원인:** 포폴링은 `docker compose -p popoling-<프로젝트ID>`로 띄운다. compose 볼륨 이름은 `<프로젝트 이름>_<볼륨>`이라, 터미널이 쓰는 `cleanroom-dashboard_timescale_data`(데이터 52,159건)와 다른 빈 볼륨 `popoling-cleanroom-dashboard_timescale_data`(0건)가 새로 만들어졌다. 컨테이너도 `popoling-…` 이름이라 이름표 없는 `docker compose ps`에는 안 보인다. 터미널과 포폴링 중 한쪽에서만 쌓은 데이터는 다른 쪽에서 안 보인다.
- **해결:** `compose/lib/src/volume_override.dart`의 `volumeOverrideFile`: 이름표 없이 `docker compose config`로 터미널이 쓰는 볼륨 이름을 알아내 볼륨 이름만 그 이름으로 덮어쓰는 파일을 만들고, `docker_item_launcher.dart`의 `_Compose.base`에 `-f`로 더한다(이미 있는 볼륨은 `external`). 컨테이너 이름과 `-p popoling-…` 규칙은 그대로다. 먼저 쓰던 `popoling-…` 볼륨의 데이터는 옛 볼륨을 읽기만 해서 한 번 복사해 옮겼다. 터미널에서 같은 compose가 켜져 있으면 포트 충돌로 포폴링이 따로 켜지지 못한다.
- **확인:** 포폴링으로 껐다 켠 뒤 `docker inspect`의 마운트가 `cleanroom-dashboard_timescale_data`이고 `sensor_data`가 52,159건이었다.

## Docker를 켰는데 환경 점검이 계속 "확인하지 못함"·"꺼져 있어요"

- **날짜:** 2026-12-08
- **문제:** Docker Desktop이 켜지는 중에 점검하면 "확인하지 못함"이, 꺼졌을 때 점검하면 "꺼져 있어요"가 남아 Docker를 켠 뒤에도 그대로였음(#273).
- **원인:** `env_tab.dart`는 탭을 열 때와 [환경 다시 점검]을 누를 때만 Docker를 확인함.
- **해결:** `env_tab.dart`의 `_checkDocker`: "확인하지 못함"이면 5초마다 Docker만 다시 확인(최대 6번), `_onResume`: 창으로 돌아올 때 Docker만 한 번 확인.

## 터미널에서 켜고 끈 항목·바꾼 브랜치가 F5 전에는 화면에 안 보임 (#268)

- **날짜:** 2026-12-08
- **문제:** 밖에서 한 일이 화면에 반영되지 않고, F5 직후에는 지난 `건너뜀`이 남았다. Git 탭은 F5로도 안 바뀌었다.
- **원인:** 다시 확인하는 시점이 화면 열기·F5뿐이었고 Docker 항목을 하나씩 확인했다. 앞 항목 때문에 `건너뜀`인 항목은 밖에서 켠 것을 아예 확인하지 않았다.
- **해결:** `dashboard_screen.dart`·`git_tab.dart`: `AppLifecycleListener(onResume:)`로 창 복귀 때 다시 읽는다. `runner_orchestrator.dart`의 `checkExternal`: Docker는 동시에 확인하고, 겹쳐 부르면 끝난 뒤 한 번 더, `건너뜀` 상태도 확인한다.

## Docker 항목을 [중지]했다가 다시 [시작]하면 DB 데이터가 사라짐 (#257)

- **날짜:** 2026-12-07
- **문제:** compose 파일에 이름 있는 볼륨을 적지 않은 DB는 중지 후 다시 켜면 데이터가 없었고, 안내도 없었다.
- **원인:** 중지가 컨테이너를 지웠다(`rm --stop --force -v`). 새 컨테이너는 옛 이름 없는 볼륨을 이어받지 못한다(`-v`를 빼도 같다).
- **해결:** `compose/lib/src/docker_item_launcher.dart`의 `stop`: `docker compose stop`으로 멈추기만 하고 컨테이너를 남긴다(PR #262).

## 직접 멈춘 항목이 `건너뜀`으로 보이고, 앞 항목을 멈췄는데 "실패해서 시작하지 않았어요"가 나옴 (#274)

- **날짜:** 2026-12-07
- **문제:** [시작 취소]·[전체 종료]로 안 켠 항목이 `건너뜀`이고, 이유 문장이 실제와 다르다.
- **원인:** `runner_orchestrator.dart`가 사용자가 멈춘 경우도 결과를 `skipped`로 두고, 앞 항목이 성공이 아니면 모두 "실패해서"라고 쓴다(코드를 읽어 확인, 화면 재현은 안 함).
- **해결:** 결과에 `stoppedByUser`를 남겨 `중지`로 보이고, 이유 문장은 누른 버튼과 앞 항목의 결과(실패·중지·건너뜀)를 구분한다(2026-12-07). `ItemOutcome`은 늘리지 않았다. 직접 멈춘 실행은 저장·표시하지 않기로 한 A의 수정(46e1ccc)을 따라서, `중지` 표시는 실패가 함께 난 실행에서 보인다.

## `.env`를 잘 빼 뒀는데 "`.gitignore`에 `.env`가 없어요" 경고가 나오고, 커밋한 `.env`는 놓침 (#260)

- **날짜:** 2026-12-07
- **문제:** `api/.gitignore`에만 `.env`를 적은 프로젝트에 틀린 경고. 커밋한 뒤 `.gitignore`에 적은 `.env`는 계속 올라가는데 알려 주지 않았다.
- **원인:** `gitignoreHasEnv`가 맨 위 `.gitignore`만 봤고, git이 추적 중인지는 보지 않았다.
- **해결:** 하위 `.gitignore`까지 보고 판단한다(PR #276). `git ls-files`로 추적 중인 `.env`를 찾아 알린다(2026-12-07, A 결정). 예전 커밋 기록은 보지 않는다.

## Docker 항목이 시작 성공으로 보이는데 적힌 포트가 안 열려 있음 (#243)

- **날짜:** 2026-12-06
- **문제:** `localhost:<포트>`로 접속하면 안 붙거나 다른 프로그램에 붙었다. `docker inspect`에서 `PortBindings`는 5432인데 `NetworkSettings.Ports`는 비어 있었다.
- **원인:** 포트 충돌로 `up`이 한 번 실패한 뒤 남은 컨테이너가 다음 시작에서 포트 연결 없이 켜졌다. 준비 조건 `compose-healthy`는 포트를 보지 않는다.
- **해결:** `docker_item_launcher.dart`: 시작 뒤 포트를 확인해 안 열렸으면 `up -d --force-recreate --no-deps`로 한 번 새로 만들고, 그래도 안 열리면 멈추고 실패로 알린다(볼륨은 이어받음).

## [전체 실행] 때 환경 점검 탭의 포트 상태·탭 숫자·"달라진 것"이 그대로임 (#218)

- **날짜:** 2026-12-04
- **문제:** 로그는 바로 나오는데 환경 점검은 예전 값이었다.
- **원인:** 환경 점검이 항목 상태 알림을 듣지 않았다. 성공 환경을 저장한 것도 화면에 알려지지 않았다.
- **해결:** `env_tab.dart`가 `ItemStateChanged`와 `system_env_diff.dart`의 `recorded`를 듣는다. 확인 중에 온 알림은 버리지 않고 끝난 뒤 한 번 더 본다.

## `.env` 값 뒤에 주석이 있으면 Docker 로그에 비밀값이 그대로 보임 (#192)

- **날짜:** 2026-12-02
- **문제:** `DB_PASSWORD=hunter22 # 로컬용`처럼 적으면 로그의 `hunter22`가 `****`로 가려지지 않았다.
- **원인:** `.env`를 읽을 때 값 뒤 ` # 주석`과 닫는 따옴표 뒤를 떼지 않아, 가릴 값이 주석까지 통째로 잡혔다.
- **해결:** `compose/lib/src/env_refs.dart`의 `readEnvMap`: `export`·닫는 따옴표·공백 뒤 `#` 주석을 `runner`의 `readEnvFile`과 같은 규칙으로 읽는다. `readEnvValues`도 이것을 쓴다.

## Windows에서 터미널로 켠 항목을 포폴링이 못 찾음 (CI 임시 폴더 `RUNNER~1`)

- **날짜:** 2026-12-02
- **문제:** Windows CI에서 `runner/test/windows_process_launcher_test.dart`의 `findRunning`·`usageOf`·`endOutside` 테스트 3개가 `Expected: <9868> Actual: <null>`(못 찾음)로 실패했다. 사용자 컴퓨터에서도 바로가기(링크) 폴더나 짧은 이름 경로로 켠 항목은 같은 이유로 못 찾는다.
- **원인:** 포폴링은 내 프로젝트 폴더를 `resolveSymbolicLinksSync()`로 긴 실제 경로(`C:\Users\runneradmin\…`)로 바꿔 두고 비교했다. 그런데 터미널에서 켠 프로세스 안(PEB)에는 켤 때 준 짧은 이름 경로(`C:\Users\RUNNER~1\…`)가 그대로 적혀 있어서, 같은 폴더인데 다른 폴더로 판단했다.
- **해결:** `runner/lib/src/process/windows_process_launcher.dart`의 `findRunning`: 프로세스의 작업 폴더도 같은 방식(`_longPath`)으로 긴 실제 경로로 바꿔 비교한다. 폴더 변환은 비싸서 명령이 맞는 프로세스만 변환한다.

## 포폴링 저장소를 `flutter run`으로 켠 포폴링이 자기 자신을 터미널 항목으로 보고, 끄면 포폴링도 같이 꺼짐

- **날짜:** 2026-12-02 (PR #206 코멘트, Windows 11 시험)
- **문제:** 이 저장소의 `app/`을 `flutter run`으로 켠 포폴링에 이 저장소를 등록하면, 그 `flutter run`이 `app` 항목과 같아서 포폴링이 자기 자신을 "터미널에서 켠 항목"으로 알아본다. 이때 [끄기]를 누르면 포폴링도 같이 꺼진다. 같은 시험에서, 밖에서 켠 항목의 사용량이 CPU 0%·메모리 약 10MB로 고정되어 보였다.
- **원인:** ① 끌 대상을 찾는 `findRunning`은 `flutter run`을 실행하는 프로세스를 잡는데, 포폴링은 그 프로세스의 자식이다. 끄기 전에 "이게 나를 켠 프로세스인가"를 확인하지 않았다. ② Windows는 사용량을 Job으로 못 재서 잡은 PID 하나만 쟀는데, 그것은 가벼운 `dart.exe`이고 실제 앱(`popoling.exe`, 450~530MB)은 그 아래 자식·손자라서 숫자가 쓸모없었다.
- **해결:** ① `ProcessLauncher.containsSelf(pid)`(macOS는 `ps`로, Windows는 부모 PID를 따라 위로)를 더하고, 끌 항목이 포폴링을 켠 프로세스면 확인 창에 "끄면 포폴링도 같이 꺼져요"를 먼저 알린다(`dashboard_screen.dart`의 `_endOutside`). 끄기는 막지 않는다. ② `windows_job.dart`의 `windowsProcessTreeUsage`: 그 PID와 자식·손자의 CPU 시간·메모리를 합친다(부모 번호 재사용을 피하려고 자식이 부모보다 늦게 만들어진 것만 따라간다).

## Windows CI에서 `project` 테스트가 가끔 `PathAccessException … being used by another process`로 실패

- **날짜:** 2026-12-02
- **문제:** `project/test/file_project_repository_test.dart`의 "앱 밖에서 바뀐 popoling.yaml (FR-13)" 테스트가 Windows CI에서만 가끔 실패했다. 오류: `PathAccessException: Deletion failed, path = 'C:\Users\RUNNER~1\AppData\Local\Temp\popoling_project_test…' (OS Error: The process cannot access the file because it is being used by another process, errno = 32)`. 다시 돌리면 통과했고 코드와 상관없는 PR(#203)에서도 났다.
- **원인:** 테스트가 폴더 감시(`Directory.watch`)를 끊자마자 `tearDown`에서 임시 폴더를 지운다. Windows는 감시 핸들을 비동기로 닫아서, 아주 잠깐 폴더가 "사용 중"으로 남는다. 앱 코드 문제가 아니라 테스트 정리 순서 문제다.
- **해결:** `project/test/file_project_repository_test.dart`의 `tearDown`: 폴더 삭제가 `FileSystemException`으로 실패하면 0.2초 간격으로 최대 10번 다시 시도한다(PR #207).

## Flutter 업그레이드(3.50) 뒤 `flutter run -d macos`가 실패하고, 빌드되면 첫 화면에 빨간 오류

- **날짜:** 2026-12-02
- **문제:** ① `** BUILD FAILED **`와 함께 `error: file '…/FlutterMacOS.framework/Headers/FlutterPluginRegistrarMacOS.h' has been modified since the module file '…/SwiftExplicitPrecompiledModules/FlutterMacOS-….pcm' was built`. ② 캐시를 지우고 빌드하면 앱은 뜨지만 콘솔에 `setState() or markNeedsBuild() called during build. This ValueListenableBuilder<String?> widget cannot be marked as needing to build`가 두 번 찍힌다.
- **원인:** ① 업그레이드로 FlutterMacOS 헤더가 바뀌었는데 Xcode가 예전 헤더로 만든 모듈 캐시(`app/build/macos`)를 그대로 쓰려 했다. ② `core/lib/ui/widgets.dart`의 `ShellObserver`가 Navigator 알림(`didPush`)을 받으면 "프레임을 그리는 중(`persistentCallbacks`)일 때만" 값 변경을 미뤘다. 3.50은 앱 첫 화면을 프레임 밖(`idle`)에서 그려 그 조건에 걸리지 않았고, 메뉴의 `ValueListenableBuilder`를 그리는 도중 다시 그리라고 했다.
- **해결:** ① `app/`에서 `flutter clean` 뒤 다시 실행. ② `ShellObserver`의 `_set`·`_popup`: 프레임 단계로 판단하지 않고 값 변경을 항상 `scheduleMicrotask`로 지금 일이 끝난 뒤에 한다. `core/test/ui_test.dart`에 프레임 밖에서 불릴 때 테스트 추가.

## 포폴링 저장소를 등록하면 `app`뿐 아니라 `ai`·`runner`·`project` 등 모든 폴더가 실행 항목으로 뜸

- **날짜:** 2026-12-02
- **문제:** 포폴링 저장소 자체를 등록하면 실행 항목이 9개(`ai`·`app`·`catalog`·`checks`·`compose`·`core`·`project`·`runner` 등) 생기고, 모두 `flutter run`이다. `app` 말고는 켜면 실패한다. 한 줄 설명에도 README 맨 위 HTML(`<p align="center"> <picture> …`)이 그대로 들어갔다.
- **원인:** 등록 분석이 `pubspec.yaml`에 `flutter` 의존성만 있으면 실행할 수 있는 앱으로 봤다. 이 저장소는 기능마다 Flutter 패키지로 나뉘어 있어 폴더마다 `pubspec.yaml`이 있지만, OS 폴더(`macos/`·`windows/` 등)가 있는 건 `app/`뿐이고 나머지는 라이브러리다. 한 줄 설명은 README 첫 줄을 HTML인지 보지 않고 가져왔다.
- **해결:** `project/lib/src/discovery/rules/parts_rule.dart`: OS 폴더가 있는 Flutter 폴더만 `PartRole.app`으로, 나머지는 `PartRole.other`로 분류하고, `services_rule.dart`는 `app`인 폴더에만 `flutter run` 항목을 만든다. README의 HTML 줄은 건너뛴다. 이미 저장된 `popoling.yaml`은 규칙을 바꿔도 그대로라, 이 저장소 것은 `app` 하나·README 문장으로 직접 고쳤다(옛 파일은 `popoling.yaml.bak`). 그 전에 등록한 다른 프로젝트도 다시 분석하거나 직접 고쳐야 한다.

## 터미널에서 직접 켠 Flutter 앱을 포폴링이 `중지`로 보이고 [시작]하면 하나 더 뜸

- **날짜:** 2026-12-02
- **문제:** 프로젝트 폴더(`app/`)에서 터미널로 `flutter run -d mac`을 켜 둔 채 포폴링을 보면 항목·머리·개발 홈 카드가 모두 `중지`다. [시작]·[전체 실행]을 누르면 같은 앱이 하나 더 뜬다.
- **원인:** 포폴링은 "이미 켜져 있다"를 포트로만 알았다(`PortProbe.whoUses`). Flutter 데스크톱 앱 항목은 포트가 없어 검사할 게 없었고, 포폴링이 띄운 프로세스(`_running`)만 켜진 것으로 셌다. 터미널에서 친 명령은 `ps`에 `dart … flutter_tools.snapshot run -d mac`처럼 보여 설정의 `flutter run`과 글자로 같지도 않다.
- **해결:** `runner/lib/src/process/posix_process_launcher.dart`의 `findRunning`: `ps -axo pid=,args=`에서 명령 이름이 들어 있고 설정의 나머지 인자가 순서대로 있는 프로세스를 고른 뒤(`looksLike`), `lsof -a -d cwd`로 작업 폴더가 항목 폴더와 같은 것만 남긴다. `runner_orchestrator.dart`가 포트 없는 항목을 시작하기 전과 `checkExternal`·`recheckOutside`(앱을 켤 때, 개발 홈·프로젝트 화면 새로고침 `Cmd R`·`F5`)에서 이를 불러, 찾으면 새로 띄우지 않고 `준비 완료`로 알린다(화면은 `이미 켜져 있음 · 터미널`과 PID, 끄는 버튼 없음). Windows는 처음엔 찾지 않았다가(12/2) `windows_job.dart`의 `windowsProcessInfo`로 프로세스 안의 PEB에서 명령줄·작업 폴더를 읽어 같은 규칙으로 찾는다(관리자·다른 사용자·32비트 프로세스는 건너뜀). 개발 홈 단축키는 `core/`의 `OutsideRunCheck`로 `catalog/`가 부른다.

## Windows에서 꺼진 포트가 "연결 거부" 대신 "응답 없음"으로 나옴

- **날짜:** 2026-11-30
- **문제:** 헬스체크 port 검사와 원격 항목에서, 아무것도 안 떠 있는 포트가 "응답 없음"으로 보였다.
- **원인:** Windows는 닫힌 포트도 약 2초 다시 시도한 뒤에 거부를 알리는데, 기본 대기 시간이 2초였다.
- **해결:** `qa/lib/src/system_qa_runner.dart`와 `compose/lib/src/docker_item_launcher.dart`의 port 확인만 3초로 늘렸다. `core` 기본값은 그대로다(PR #149).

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

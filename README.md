<p align="center">

  <picture>

    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/logo-lockup-dark.svg">

    <img src="docs/assets/logo-lockup.svg" alt="포폴링 로고" width="160">

  </picture>

</p>

# 포폴링 (POPOL-ing)

내 프로젝트를 한눈에 보고, 바로 실행하고, 계속 실행 가능한 상태로 관리하는 데스크톱 앱.

이름은 포트폴리오의 줄임말 '포폴'에 진행 중을 뜻하는 '-ing'를 붙인 것. 내 포트폴리오가 지금도 살아 있고 계속 쌓여 간다는 뜻.

![최신 버전](https://img.shields.io/github/v/release/App-Legend/POPOL-ing?label=%EC%B5%9C%EC%8B%A0%20%EB%B2%84%EC%A0%84)
![macOS 받기](https://img.shields.io/badge/macOS-%EB%B0%9B%EA%B8%B0-000000?logo=apple&logoColor=white)
![Windows 받기](https://img.shields.io/badge/Windows-%EB%B0%9B%EA%B8%B0-0078D4?logo=windows&logoColor=white)

> **지금 상태:** 첫 버전(v0.9.0) 내려받기 가능. 개발 중이라 기능이 바뀔 수 있음(최종 발표 2026-12-17).

## 화면

| 내 프로젝트(개발 홈) | 프로젝트 화면 |
|---|---|
| ![내 프로젝트 목록: 프로젝트마다 실행 상태와 [열기]·[전체 종료] 버튼](docs/assets/screenshots/home.png) | ![프로젝트 화면: 실행 흐름의 항목별 상태와 전체 종료 버튼](docs/assets/screenshots/project.png) |

화면의 프로젝트는 데모용 샘플 데이터.

## 설치하기

[릴리스 페이지](https://github.com/App-Legend/POPOL-ing/releases/latest)의 **Assets**에서 내 컴퓨터에 맞는 파일을 받는다.

### macOS (Apple 칩)

1. `popoling-v….-macos-apple-silicon.dmg`를 받아 연다.
2. 나타난 창에서 `popoling` 앱을 `Applications` 폴더로 끌어다 놓는다.
3. `Applications`에서 `popoling`을 연다.

처음 열면 "'popoling'을(를) 열지 않음 — 악성 코드가 없음을 확인할 수 없습니다" 창이 뜸. 앱에 Apple 서명을 아직 하지 않아서 생기는 경고이며 고장이 아님. 이 창에는 [휴지통으로 이동]과 [완료]만 있으니 **[완료]**를 누르고(휴지통으로 이동은 누르지 않음) 아래대로 허용한다.

1. **시스템 설정 → 개인정보 보호 및 보안**을 연다.
2. 아래쪽의 "Mac을 보호하기 위해 'popoling'을(를) 차단했습니다" 옆 **[그래도 열기]**를 누른다.
3. 안내에 따라 한 번 더 확인하면 다음부터는 그냥 열림.

### Windows

1. `popoling-v….-windows-setup.exe`를 받아 실행한다.
2. "Windows의 PC 보호" 창이 뜨면 **추가 정보 → 실행**을 누른다. 서명하지 않은 설치 파일이라 뜨는 경고.
3. 안내에 따라 설치하고, 시작 메뉴에서 `popoling`을 연다.

설치나 첫 실행이 안 되면 [이슈](https://github.com/App-Legend/POPOL-ing/issues)에 막힌 화면을 남긴다.

## 왜 만들었나

프로젝트가 많아지면 생기는 일.

- 예전 프로젝트가 무엇이었는지, 어떻게 실행하는지 잊어버림.
- 프론트·API·DB를 터미널 여러 개에서 하나씩 띄워야 함.
- 그사이 버전이 바뀌어서 다시 실행하면 안 돌아감.
- 여러 개를 함께 실행하면 포트가 겹침. 터미널(CLI)에서 어떤 프로그램이 포트를 쓰는지 찾아 끄고 다시 실행해야 함.

포폴링은 이런 프로젝트를 한곳에 모아 두고, 버튼 하나로 띄우고, 안 되면 이유를 알려 줌.

## 무엇을 할 수 있나

첫 버전은 **개발 프로젝트**가 대상. 아래 기능을 만들고 있음.


| 기능 | 하는 일 |
|---|---|
| 프로젝트 찾기·등록 | 이 PC의 프로젝트 후보를 찾아 보여 주고, 등록하면 기술 스택·구성·DB·실행 방법을 앱이 파악. 실행 방법은 확인을 받은 뒤 저장. `ppoling.yaml`을 직접 쓰지 않아도 됨 |
| 프로젝트 카탈로그 | 등록한 프로젝트를 목록으로 보고, 묶음·고정·검색, 설명·기술 스택·저장소 링크를 메모 |
| 전체 실행·종료 | 프론트·API·DB 같은 항목을 정해 둔 순서대로 한 번에 띄우고 끔. 포폴링이 띄운 것만 끔. 터미널에서 켠 항목도 확인 후 끌 수 있음 |
| 포트·환경 점검 | 실행 전에 포트가 비어 있는지, 필요한 도구(Node·Java·Docker 등)가 깔려 있는지 확인. 없거나 버전이 다른 도구는 확인 창을 거쳐 [설치하기]·[버전 바꾸기] |
| Docker Compose | 등록한 Compose 프로젝트를 띄우고 끄고, 상태와 로그를 표시 |
| 원격 연결 확인 | 클라우드의 서버·DB는 켜고 끄지 않고, 연결되는지만 확인 |
| 헬스체크 | 띄운 서버가 제대로 응답하는지 확인 |
| 실행 환경 기록·비교 | 마지막으로 성공했을 때와 지금 무엇이 달라졌는지(도구 버전 등) 표시 |
| 사용량 | 띄운 항목의 CPU·메모리를 프로젝트별로 표시 |
| 시스템 구조 | 프론트엔드 → 백엔드 → DB·외부 연결 구조를 그림으로 표시 |
| Git·GitHub | 현재 브랜치, 커밋하지 않은 변경, 원격보다 뒤처진 커밋 수와 브랜치 흐름 그래프를 표시. 실행 전에 최신 코드를 받음. GitHub 연동 시 PR의 CI 결과 확인·PR 합치기 |
| AI 검사 (Gemini) | 프로젝트 파악, 실행 실패 원인 분석, 헬스체크·QA 결과 요약, 코드 점검, CI 실패 원인 분석 |

설정은 프로젝트 폴더의 `ppoling.yaml` 하나에 적는다. 형식은 [개발기획서](docs/포폴링_개발기획서.md) 참고.

## 안전하게 만들려고 지키는 것

- `.env`의 값(비밀번호·키)은 화면과 로그에 그대로 표시하지 않음.
- 다른 사람이 만든 `ppoling.yaml`은 처음 열 때 실행될 명령을 먼저 보여 주고, 확인을 받은 뒤 실행.
- AI 검사는 보낼 내용을 먼저 보여 주고, \[보내기\]를 눌러야 Google로 전송. `.env` 값과 API 키는 보내지 않음. API 키는 각자 자기 키를 입력.
- 프로젝트를 지워도 앱 목록에서만 빠짐. 폴더와 설정 파일은 그대로.

## 기술 스택

- **Flutter 데스크톱** (macOS·Windows)
- Windows 프로세스 제어는 Dart FFI로 Win32 API 호출
- AI는 **Gemini API** (`gemini-flash-latest`)

## 개발 시작하기

앱을 쓰기만 한다면 위 [설치하기](#설치하기)로 충분. 코드를 고치려는 경우에만 아래를 따른다.

```sh
git clone https://github.com/App-Legend/POPOL-ing.git
cd POPOL-ing
git switch dev
cd app
flutter pub get
flutter run -d macos     # Windows는 -d windows
```

필요한 도구와 테스트 방법은 [위키의 개발 환경 설치](https://github.com/App-Legend/POPOL-ing/wiki/개발-환경-설치) 참고.

## 저장소 구조

기능마다 폴더(패키지)를 나누고, 기능끼리는 `core/`에 정해 둔 계약으로만 주고받음.


| 폴더         | 하는 일                                 |
| ---------- | ------------------------------------ |
| `app/`     | 앱 시작점. 기능을 모아 화면을 조립                 |
| `core/`    | 기능 사이에 주고받는 데이터·계약·이벤트, 공통 UI, 가짜 구현 |
| `runner/`  | 실행·종료·로그·실행 기록·복구                    |
| `project/` | 프로젝트 등록, 설정 파일, 메모                   |
| `checks/`  | 포트·HTTP 확인, 환경 점검, 환경 기록·비교          |
| `compose/` | Docker Compose 제어, 원격 연결 항목          |
| `catalog/` | 카테고리 선택, 프로젝트 카탈로그                   |
| `ai/`      | AI 검사(Gemini API)                    |
| `docs/`    | 기획서·일정·역할분담                          |


## 문서

- [개발기획서](docs/포폴링_개발기획서.md): 무엇을 왜 만드는지, 기능 목록, 인수 테스트
- [6주 개발일정](docs/포폴링_6주_개발일정.md)
- [역할분담](docs/포폴링_역할분담.md): 4명이 A~D 역할로 나눠 맡음
- [위키](https://github.com/App-Legend/POPOL-ing/wiki): 처음 온 사람을 위한 안내
- [문제 해결 기록](TROUBLESHOOTING.md)

브랜치는 `feat/<기능명>` → `dev` → `main` 순서로 PR을 통해 합침. 자세한 규칙은 [위키의 브랜치와 PR 규칙](https://github.com/App-Legend/POPOL-ing/wiki/브랜치와-PR-규칙) 참고.
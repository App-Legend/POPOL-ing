# 프로젝트 찾기·등록 분석(구조 파악) 설계

- 날짜: 2026-11-30
- 상태: 초안(승인 대기)
- 관련: 기획서 v1.5 FR-22·23, AI-01. 기획서의 MVP 이후 후보 "시스템 아키텍처 탭"과 겹치는 부분 중 **구조 목록**은 여기서 MVP로 들이고, **구조도 그리기**만 MVP 이후로 남긴다.

## 1. 왜 필요한가

지금은 프로젝트를 등록해도 폴더에 `popoling.yaml`이 없으면 실행 항목이 0개다. 대시보드에는 "실행 항목이 아직 없어요. popoling.yaml 에 실행 방법을 적어 주세요."만 뜨고, 설정 탭도 아직 실행 항목을 편집하지 못한다(#92). 사용자는 YAML을 손으로 써야 한다.

포폴링의 취지는 "등록만 하면 이 프로젝트가 어떻게 생겼는지(기술 스택, 프론트·백엔드 구성, DB, 외부 클라우드, API)를 앱이 알아서 파악하고, 바로 실행할 수 있게 해 주는 것"이다. 실행 방법은 그 파악의 결과 중 하나다. 사용자가 설정 파일을 직접 쓰게 하면 이 취지와 맞지 않고, 터미널이 익숙하지 않은 팀원은 여기서 멈춘다.

그리고 `popoling.yaml`은 포폴링이 만드는 파일이라, 처음 등록하는 프로젝트에 이 파일이 있을 리 없다(있는 경우는 목록에서 뺐다가 다시 등록할 때와 `samples/`뿐).

## 2. 목표 / 비목표 / 실패 조건

**목표**
- 프로젝트 추가 화면에서 이 PC의 프로젝트 후보를 찾아 보여 주고, 골라서 한 번에 등록한다(FR-22). 폴더 직접 고르기도 남긴다.
- 등록하면 앱이 **구조를 파악**한다(FR-23): 기술 스택, 구성(프론트엔드·백엔드가 따로 있는지), DB, 외부 연결(클라우드), API, 실행 방법. 각 항목에 근거(어느 파일에서 찾았는지)를 붙인다.
- 파악한 구조는 프로젝트 화면 머리에 한 줄 요약, 설정 탭에 자세히 보여 준다. 개발 홈 카드에는 분석 상태와 스택만.
- 실행 방법은 사용자 확인을 받은 뒤 `popoling.yaml`에 저장한다.
- 규칙으로 못 찾은 것(실행 방법, OpenAPI 파일이 없는 API)은 AI-01로 보충한다.

**비목표**
- 구조도(그림) 그리기. MVP 이후 "시스템 아키텍처 탭"에서.
- 팀원 간 `popoling.yaml` 공유. 설정은 각자 컴퓨터에만 생긴다.
- 규칙으로 모든 언어·프레임워크 지원. 실행 방법 규칙은 5가지 유형, API는 OpenAPI 파일만 규칙으로 읽는다.
- 코드에서 API 주소를 규칙으로 뽑기(Express·Spring 애노테이션 등). AI-01에 맡긴다.
- 실행 항목 편집 화면(#92 범위).

**실패 조건(동작해도 실패로 본다)**
- 사용자 확인 없이 추측한 명령을 저장·실행한다.
- 사용자 저장소에 git 변경(새 파일·`.gitignore` 수정)이 생긴다.
- 홈 폴더 밖, 시스템 폴더를 훑거나 찾기·분석 중 화면이 멈춘다.
- `.env` 값이나 API 키가 화면·로그·Gemini로 나간다. (`.env.example`의 변수 **이름**만 읽는다)

## 3. 사용자 흐름

**① 프로젝트 추가 화면.** 화면을 열면 찾기가 바로 시작된다. 직접 고르기와 후보 목록이 함께 보인다.

```
프로젝트 추가
┌────────────────────────────────────────────────┐
│ [폴더 직접 고르기]                               │
├────────────────────────────────────────────────┤
│ 이 PC에서 프로젝트로 보이는 폴더 5건             │
│ 바탕화면·문서 폴더를 살펴봐요 (macOS가 권한을 물을 수 있어요) │
│  ☐ HUR      ~/Desktop/hur                       │
│  ☐ blog     ~/dev/blog                          │
│  ⓘ shop     ~/dev/shop  (이미 등록됨)            │
│  (찾는 중이면 "찾는 중… 3건" + [멈추기])          │
│                         [선택한 2개 등록]         │
└────────────────────────────────────────────────┘
```

**② 등록 → 바로 개발 홈.** 상세 화면으로 들어가지 않는다. 카드에서 분석 진행을 보여 주고, 그동안 다른 프로젝트는 평소처럼 쓴다.

```
 │ HUR   ⟳ 분석 중… 구조 파악      │   ← 상태는 색 + 글자
```

**③ 분석(규칙, 내 컴퓨터 안에서).** 단계: 기술 스택 → 구조 → 실행 방법. 끝나면:

```
 │ HUR   실행 방법 확인 필요                      │
 │ React · Spring Boot · MySQL · AWS             │
 │ [실행 방법 확인]                               │
```
- 실행 방법을 못 찾으면 `실행 방법 못 찾음` + [AI로 파악하기](AI-01) / [직접 적기](설정 탭).

**④ 실행 방법 확인.** [실행 방법 확인] → 확인 창: 찾은 구조 요약 + 항목별 명령·작업 폴더·포트 + 찾은 방법(규칙·AI). [확인하고 저장] → `popoling.yaml`(about + services) 저장, `.git/info/exclude` 추가. **확인 전에는 [시작]을 막는다**(실행 항목이 없으므로 자연히 막힌다). 여러 개를 한꺼번에 등록해도 창이 연달아 뜨지 않고 카드마다 기다린다.

**⑤ 구조 보기.** 프로젝트 화면 머리: `React · Spring Boot · MySQL · AWS · API 12개` 한 줄. 설정 탭 "프로젝트 구조" 패널:

```
프로젝트 구조                        분석: 11/30 14:02 · 규칙   [다시 분석] [AI로 더 파악하기]
 구성      프론트엔드  frontend/   React, Vite          근거 frontend/package.json
           백엔드      backend/    Spring Boot          근거 backend/build.gradle
 DB        MySQL                                         근거 docker-compose.yml (mysql:8)
 외부 연결 AWS                                           근거 backend/build.gradle (aws-sdk), .env.example (AWS_ACCESS_KEY_ID)
 API       GET /api/users, POST /api/orders … 12개       근거 backend/openapi.yaml
           (OpenAPI 파일이 없으면 "API 목록은 [AI로 더 파악하기]로 찾을 수 있어요")
```

**예외**
- `popoling.yaml`이 이미 있는 폴더: 실행 방법은 그 파일을 쓰고(지금처럼 등록 전 명령 확인 창), 구조 파악(스택·구성·DB·외부 연결·API)은 똑같이 한다.
- 대시보드 빈 상태 자리에는 카드와 같은 분석 상태·버튼을 보여 준다.

## 4. 동작 규칙

### 4-1. 프로젝트 찾기

- **범위:** 홈 폴더 아래만. 홈은 `HOME`, 없으면 `USERPROFILE` 환경변수.
- **건너뛰는 폴더(이름 기준, OS 분기 없음):** `.`으로 시작하는 폴더, `node_modules`, `Library`, `AppData`, `build`, `dist`, `target`, `vendor`, `venv`, `Pods`, `Applications`.
- **프로젝트 기준:** 폴더에 `.git` 또는 표지 파일(`package.json`, `pubspec.yaml`, `pom.xml`, `build.gradle`, `build.gradle.kts`, `pyproject.toml`, `requirements.txt`, `docker-compose.yml`, `docker-compose.yaml`, `compose.yaml`)이 있으면 프로젝트. 찾으면 그 안으로는 더 내려가지 않는다.
- **깊이:** 홈 기준 6단계까지.
- **이미 등록된 폴더:** `registeredId`를 채워 "이미 등록됨", 체크 불가.
- **시작·중단:** 추가 화면을 열면 시작, 닫거나 [멈추기]를 누르면 멈춘다(구독 취소). 찾는 대로 하나씩 내보낸다.
- 비동기 폴더 읽기(`Directory.list`)로 화면을 막지 않는다. 읽을 수 없는 폴더는 조용히 건너뛴다.

### 4-2. 구조 파악(규칙)

프로젝트 루트와 하위 폴더를 **부분(part)**으로 본다. 표지 파일이 있는 폴더 하나가 부분 하나다. 바로 아래 폴더에 표지 파일이 없으면(`Frontend`, `apps` 등) 그 폴더의 바로 아래까지 한 번 더 본다(두 단계, `Frontend/hur_app`). 부분인 폴더 안은 더 내려가지 않고, `docs`·`examples`·`test`·`scripts` 같은 폴더 안은 보지 않는다. 읽기만 하고 명령은 실행하지 않는다.

**기술 스택·역할**

| 파일 | 스택 | 역할 |
|---|---|---|
| `package.json` | Node.js + 의존성: `react`→React, `next`→Next.js, `vue`→Vue, `vite`→Vite, `express`→Express, `@nestjs/core`→NestJS | React·Next·Vue·Vite면 프론트엔드, Express·NestJS면 백엔드 |
| `pubspec.yaml` | Flutter(의존성에 `flutter`) 또는 Dart | 앱 |
| `pyproject.toml`·`requirements.txt` | Python + `django`→Django, `fastapi`→FastAPI, `flask`→Flask | 백엔드 |
| `build.gradle(.kts)`·`pom.xml` | Java + `spring-boot`→Spring Boot | 백엔드 |
| Compose 파일 | Docker | (부분이 아니라 DB·서비스 근거로만 씀) |

부분이 둘 이상이고 역할이 프론트엔드와 백엔드로 나뉘면 "프론트엔드·백엔드가 따로 있음".

**DB**

| 근거 | DB |
|---|---|
| Compose 서비스 `image`에 `mysql`·`mariadb`·`postgres`·`mongo`·`redis` | MySQL·MariaDB·PostgreSQL·MongoDB·Redis |
| 의존성 `mysql2`·`mysql-connector`→MySQL, `pg`·`postgresql`→PostgreSQL, `mongoose`·`mongodb`→MongoDB, `redis`·`ioredis`→Redis, `sqlite3`·`sqlite`→SQLite | 같음 |
| 의존성 `prisma`·`typeorm`·`sequelize`·`spring-boot-starter-data-jpa`·`sqlalchemy` | "DB 사용(종류 모름)" — 다른 근거로 종류를 알면 합친다 |

**외부 연결(클라우드)**

| 근거 | 이름 |
|---|---|
| 의존성 `aws-sdk`·`@aws-sdk/*`·`boto3`·`software.amazon.awssdk` | AWS |
| 의존성 `firebase`·`firebase-admin` | Firebase |
| 의존성 `@supabase/supabase-js`·`supabase` | Supabase |
| 의존성 `@google-cloud/*`·`google-cloud-*` | Google Cloud |
| 의존성 `@azure/*` | Azure |
| `.env.example`·`.env.sample`의 변수 **이름** `AWS_*`·`FIREBASE_*`·`SUPABASE_*` | 같은 이름. `.env`·`.env.local` 등은 읽지 않는다 |

**API**
- 부분 폴더나 그 `docs/`·`src/main/resources/`에 `openapi.yaml`·`openapi.yml`·`openapi.json`·`swagger.yaml`·`swagger.json`이 있으면 `paths`의 각 경로·메서드를 API 하나로 읽는다(최대 200개).
- 없으면 빈 목록 + "API 목록은 [AI로 더 파악하기]로 찾을 수 있어요".

**실행 방법**

| 파일 | 실행 항목 |
|---|---|
| `package.json` | `scripts.dev` 있으면 `[<pm>,"run","dev"]`, 없고 `start`면 `[<pm>,"start"]`(`<pm>`: `pnpm-lock.yaml`→pnpm, `yarn.lock`→yarn, 아니면 npm). 둘 다 없으면 없음 |
| Compose 파일 | `ComposeService(file: ./<파일>)`, 준비 조건 `ComposeHealthyReady` |
| `pubspec.yaml`(Flutter) | `["flutter","run"]` |
| Python | `manage.py`→`["python","manage.py","runserver"]`, 아니면 `main.py`/`app.py`→`["python","<파일>"]` |
| Spring | `gradlew`→`["./gradlew","bootRun"]`, `mvnw`→`["./mvnw","spring-boot:run"]` |

- `cwd`는 부분 폴더(루트면 `.`). `id`는 부분 폴더 이름(루트면 역할 이름 `web`/`api`/`app`, Compose는 `db`). 겹치면 `-2`, `-3`.
- 포트는 확실할 때만: Vite 5173, Next.js 3000, Django 8000, Spring Boot 8080, 스크립트의 `--port N`. 포트가 있으면 `PortReady(port)`, 없으면 기본 준비 조건.
- Compose 항목이 있으면 나머지 항목의 `dependsOn`에 넣는다.
- 결과 `ProjectConfig`는 `ConfigValidator`로 검사하고, 문제가 있는 항목은 빼고 나머지만 쓴다.
- 명령은 인자 배열로만. 셸 문자열은 만들지 않는다.

**한 줄 설명:** `package.json`의 `description`, 없으면 README 첫 문단 한 줄(120자까지).

### 4-3. AI로 더 파악하기(AI-01)

- 버튼 위치: 카드의 `실행 방법 못 찾음` 상태, 설정 탭 구조 패널의 [AI로 더 파악하기].
- 보낼 파일(README, 부분마다 설정·의존성 파일, 라우트로 보이는 코드 파일, 합쳐 최대 5개)과 내용을 보여 주고 **[보내기]를 누른 뒤에만** 보낸다. `.env`·`.env.*`(예시 파일 빼고)·`.gitignore` 대상은 고르지 않고, 비밀값처럼 보이는 줄은 `●●●`로 가린다(AI-04와 같은 규칙).
- 받는 것: 규칙 결과에 더할 구조(빠진 스택·DB·외부 연결, **API 목록**, 실행 방법 초안). 규칙 결과와 합칠 때 같은 이름은 하나로, 근거에 "AI"를 붙인다.
- 실행 방법 초안은 규칙 결과와 똑같이 검증 → [실행 방법 확인]을 거친다.
- 구현은 D(`ai/`). 이 설계에서는 계약(6장)과 가짜 구현까지만.

### 4-4. 저장

- **분석 결과(구조)** → 앱 데이터 `project-analysis.json`에 프로젝트마다 마지막 하나(규칙·AI 합친 것, 분석 시각, 출처). 화면을 열 때마다 다시 분석하지 않고 이 값을 보여 준다. [다시 분석]으로 새로 한다. 사용자 폴더의 `popoling.yaml`에는 넣지 않는다(사용자 파일을 깨끗하게, AI 결과는 다시 받으려면 비용이 들어서).
- **확인한 실행 방법** → `popoling.yaml`. 확인 전 초안은 분석 결과 안에만 있다.
  1. [확인하고 저장] → 기존 `about`이 비어 있으면 스택·한 줄 설명을 채우고, `services`를 넣어 `updateProject`.
  2. 폴더에 `.git` **폴더**가 있고 `popoling.yaml`을 이번에 새로 만들었으면 `.git/info/exclude`에 `popoling.yaml` 한 줄 추가(이미 있으면 그대로). `.gitignore`는 바꾸지 않는다(바꾸면 그 자체가 변경으로 보여서). `.git`이 파일(서브모듈·worktree)이면 건너뛴다.
  3. 실패하면 "실행 방법을 저장하지 못했어요" + 다시 시도. 등록은 유지.

## 5. 만드는 방법(Approaches)

1. **`core/` 계약 + `project/` 구현 + `ai/` AI-01 (채택)**: 계약만 `core/`에 추가하고, 찾기·분석·화면은 등록과 `popoling.yaml` 쓰기를 이미 하는 `project/`에 새 파일로 둔다. 다른 기능(카탈로그 카드, 대시보드 머리)은 `core/`의 끼울 자리로 받는다.
2. **새 `discover/` 패키지**: 패키지·CI 설정이 늘고 결과는 결국 `project/`가 써야 한다.
3. **`checks/` `scanFolder` 재사용**: AI-04 전용 동작과 섞여 둘 다 복잡해진다.

1번(건우 결정). 담당: 찾기·분석·화면은 A, AI-01은 D. B에게는 새 일을 주지 않는다.

## 6. 계약(core, 추가만)

```dart
// models/project_analysis.dart
enum PartRole { frontend, backend, app, other }
enum AnalysisSource { rules, ai }
enum AnalysisStep { stack, structure, services, done }

class Evidence { final String path; final String? detail; }        // 'docker-compose.yml', 'mysql:8'
class ProjectPart { final String path; final PartRole role; final List<String> stack; final Evidence evidence; }
class FoundThing { final String name; final List<Evidence> evidence; } // DB·외부 연결 공통
class ApiRoute { final String method; final String path; final Evidence evidence; }

class ProjectAnalysis {
  final String? summary;
  final List<String> stack;
  final List<ProjectPart> parts;
  final List<FoundThing> databases;
  final List<FoundThing> externals;
  final List<ApiRoute> apis;
  final List<ServiceConfig> services;   // 확인 전 초안. 못 찾으면 빈 목록
  final Set<AnalysisSource> sources;
  final DateTime analyzedAt;
  bool get hasFrontAndBack;             // 역할이 frontend·backend 둘 다
  Map<String, Object?> toMap(); factory ProjectAnalysis.fromMap(Map<String, Object?>);
}

// models/discovered_project.dart
class DiscoveredProject { final String folderPath; final String name; final List<String> markers; final String? registeredId; }

// contracts
abstract interface class ProjectDiscovery { Stream<DiscoveredProject> discover(List<String> roots); }
abstract interface class ProjectAnalyzer {
  Future<ProjectAnalysis> analyze(String folderPath, {void Function(AnalysisStep)? onStep});
}
abstract interface class ProjectAnalysisStore {           // 앱 데이터 project-analysis.json
  Future<ProjectAnalysis?> get(String projectId);
  Future<void> save(String projectId, ProjectAnalysis analysis);
  Stream<String> get changes;                               // 바뀐 프로젝트 ID
}
abstract interface class AiProjectAnalyzer {               // D(ai/). 확인 창을 띄우므로 context 를 받는다
  /// [보내기] 를 누르지 않으면 null. [base] 에 AI 결과를 합친 것을 돌려준다.
  Future<ProjectAnalysis?> analyze(BuildContext context, String folderPath, ProjectAnalysis base);
}

// 끼울 자리(ProjectPanels 와 같은 방식)
class ProjectSetupPanels {
  final Widget Function(BuildContext, Project)? setup;     // 카드·대시보드 빈 자리: 분석 상태·[실행 방법 확인]
  final Widget Function(BuildContext, Project)? headline;  // 프로젝트 화면 머리 한 줄 요약
}
```

- 다른 기능(환경 점검·AI 점검 등)도 구조가 필요하면 `ProjectAnalysisStore`를 읽는다.
- 이름·필드는 builder가 기존 계약 스타일에 맞춰 다듬어도 된다. 가짜 구현(`core/fakes`)과 계약 테스트(`core/testing`)를 함께 둔다.

## 7. 바뀌는 곳과 담당

| 곳 | 내용 | 담당 |
|---|---|---|
| `core/` | 위 모델·계약·끼울 자리, 가짜, 계약 테스트 | A |
| `project/` | 찾기, 규칙 분석, 분석 저장소, 분석 진행 관리, 카드용 분석 상태 위젯, 확인 창, `.git/info/exclude`, 추가 화면 후보 목록·등록 뒤 개발 홈 이동, 설정 탭 "프로젝트 구조" 패널. **새 파일 위주**, `add_project_screen.dart`·`settings_tab.dart`는 끼우는 줄만 수정 | A (B 패키지라 B에게 알림) |
| `catalog/` | 카드: 실행 항목이 없으면 `ProjectSetupPanels.setup` 위젯을 보여 줌 | A (D 코드, PR로 D 승인) |
| `runner/` | 대시보드 빈 상태에 `setup`, 머리에 `headline` | A |
| `ai/` | AI-01: `AiProjectAnalyzer` 진짜 구현 | D |
| `app/` | 데모 모드 가짜 연결 | A |

## 8. 시험(인수 테스트)

- **AT-37 찾기:** 홈 아래 `~/dev/a`(`package.json`)·`~/dev/b`(Compose)·`~/dev/c`(`.git`만) → 후보 3건(이름·경로). `node_modules` 안은 없음, 등록된 폴더는 "이미 등록됨", [멈추기] 뒤 그때까지 찾은 것만.
- **AT-38 등록 분석·확인:** `frontend/`(React, Vite)·`backend/`(Spring Boot, `gradlew`, `aws-sdk`, `openapi.yaml` 경로 3개)·`docker-compose.yml`(mysql) 폴더를 등록 → 개발 홈으로 가고 카드가 `분석 중` → `실행 방법 확인 필요`, 스택 `React · Vite · Spring Boot · MySQL · AWS`. 확인 전 [시작] 불가. [실행 방법 확인] → db·frontend·backend 세 항목(db 먼저) → 저장 후 `popoling.yaml` 생김, `git status` 변경 없음. 설정 탭 구조 패널에 프론트·백 구성, DB MySQL, 외부 연결 AWS, API 3개와 근거 파일.
- **AT-39 AI 파악:** 규칙으로 실행 방법·API를 못 찾은 프로젝트에서 [AI로 더 파악하기] → 보낼 파일(5개 이하)·가린 비밀값 수가 먼저 보이고 [보내기] 전 요청 0건. 받은 실행 방법은 [실행 방법 확인]을 거쳐야 저장, 보낸 내용에 `.env` 값 없음.
- 단위: 규칙 표의 유형별 예시 폴더 → 기대 분석 결과.

## 9. 한계

- 규칙에 없는 유형·OpenAPI 파일이 없는 API는 AI-01이나 직접 입력에 맡긴다. 포트는 확실할 때만.
- 의존성 이름으로 판단하므로 설치만 하고 안 쓰는 라이브러리도 잡힌다(근거를 보여 줘 사용자가 판단).
- 처음 찾을 때 macOS가 문서·데스크톱·다운로드 접근 권한 창을 띄운다.
- 설정은 각자 컴퓨터에만 생긴다.
- 일정: 동결 12/4(금). 우선순위는 규칙 분석+확인 저장 → 구조 패널·머리 요약 → 찾기 화면 → AI-01.

## 10. builder에게 맡기는 것

- 건너뛸 폴더·의존성 이름 목록의 세부, 스택 표기.
- 화면 세부 배치(기존 `core/ui`·목업 v2 톤).
- 계약 이름·필드 다듬기(추가만, 기존 계약 변경 금지).

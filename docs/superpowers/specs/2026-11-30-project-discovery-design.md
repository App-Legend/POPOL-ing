# 프로젝트 찾기·실행 방법 자동 채우기 설계

- 날짜: 2026-11-30
- 상태: 초안(승인 대기)
- 관련: 기획서 비목표 "실행 명령 자동 감지·추천", AI-01 프로젝트 파악(둘 다 MVP 직후 → MVP로 올림)

## 1. 왜 필요한가

지금은 프로젝트를 등록해도 폴더에 `popoling.yaml`이 없으면 실행 항목이 0개다. 대시보드에는 "실행 항목이 아직 없어요. popoling.yaml 에 실행 방법을 적어 주세요."만 뜨고, 설정 탭도 아직 실행 항목을 편집하지 못한다(#92). 사용자는 YAML을 손으로 써야 한다.

포폴링의 취지는 "등록만 하면 알아서 기술 스택·실행 방법을 파악해 실행해 주는 것"이다. 사용자가 설정 파일을 직접 쓰게 하면 이 취지와 맞지 않고, 터미널이 익숙하지 않은 팀원은 여기서 멈춘다.

그리고 `popoling.yaml`은 포폴링이 만드는 파일이라, 처음 등록하는 프로젝트에 이 파일이 있을 리 없다. 지금 흐름에서는 사실상 모든 신규 등록이 빈 상태에서 시작한다.

## 2. 목표 / 비목표 / 실패 조건

**목표**
- 내 컴퓨터에서 프로젝트로 보이는 폴더를 찾아 "프로젝트로 보이는 것이 N건 있어요" 목록으로 보여 주고, 골라서 한 번에 등록한다.
- 등록할 때 앱이 기술 스택(`about.stack`)과 실행 항목(`services`)을 채운다. 먼저 규칙으로, 안 되면 AI(AI-01)로.
- 폴더를 직접 골라 등록하는 기존 방법도 남긴다. 이 경우에도 같은 자동 채우기를 쓴다.

**비목표**
- 팀원 간 `popoling.yaml` 공유. 설정은 각자 컴퓨터에만 생기고, 각자 등록할 때 각자 찾는다.
- 규칙으로 모든 언어·프레임워크 지원. 규칙은 아래 5가지 유형만, 나머지는 AI-01 또는 직접 입력.
- 실행 항목 편집 화면(#92 범위).

**실패 조건(동작해도 실패로 본다)**
- 사용자 확인 없이 추측한 명령을 실행한다.
- 사용자 저장소에 git 변경(새 파일·`.gitignore` 수정)이 생긴다.
- 홈 폴더 밖, 시스템 폴더를 훑거나 스캔 중 화면이 멈춘다.
- `.env` 값이나 API 키가 Gemini로 나간다.

## 3. 사용자 흐름

**① 프로젝트 추가 화면.** 화면을 열면 찾기가 바로 시작된다(버튼을 누를 필요 없음). 직접 고르기와 후보 목록이 함께 보인다.

```
프로젝트 추가
┌────────────────────────────────────────────────┐
│ [폴더 직접 고르기]                               │
├────────────────────────────────────────────────┤
│ 이 PC에서 프로젝트로 보이는 폴더 5건             │
│ 바탕화면·문서 폴더를 살펴봐요 (macOS가 권한을 물을 수 있어요) │
│  ☐ HUR      ~/Desktop/hur                       │
│  ☐ blog     ~/dev/blog                          │
│  ☐ thesis   ~/Documents/thesis                  │
│  ⓘ shop     ~/dev/shop  (이미 등록됨)            │
│  (찾는 중이면 "찾는 중… 3건" + [멈추기])          │
│                         [선택한 2개 등록]         │
└────────────────────────────────────────────────┘
```

**② 등록 → 바로 개발 홈 목록으로.** 지금처럼 상세 화면으로 들어가지 않는다. 분석에 시간이 걸리므로 목록에서 진행 상태를 보여 주고, 그동안 다른 프로젝트는 평소처럼 쓴다.

```
개발 홈
 │ HUR   ⟳ 분석 중… 기술 스택 확인          │   ← 상태는 색 + 글자
 │ blog  ● 실행 중                          │
```

**③ 분석(규칙, 내 컴퓨터 안에서).** 기술 스택 → 폴더 구조 → 실행 방법 순서로 진행 단계를 카드에 보여 준다. 결과의 스택·한 줄 설명은 바로 `about`에 반영돼 카드·프로젝트 화면에 보인다.

**④ 실행 방법 확인.** 분석이 끝나면 카드에 `실행 방법 확인 필요` + [실행 방법 확인]. 누르면 실행될 명령 목록 확인 창(기존 `summarizeCommands` + 확인 창 재사용). 확인하면 `popoling.yaml` 저장 + `.git/info/exclude` 추가. **확인 전에는 [시작]을 막는다.** 여러 개를 한꺼번에 등록해도 확인 창이 연달아 뜨지 않고 카드마다 기다린다.
- 규칙으로 실행 항목을 못 찾으면 카드에 `실행 방법 못 찾음` + [AI로 파악하기](AI-01) / [직접 적기](설정 탭, #92).

**예외**
- `popoling.yaml`이 이미 있는 폴더(목록에서 뺐다가 다시 등록, `samples/`)는 분석 중 실행 방법 찾기를 건너뛰고 그 파일을 쓴다. 지금처럼 등록 전에 명령 확인 창을 띄운다(기존 흐름 유지).
- 대시보드 빈 상태 문구는 "실행 방법을 아직 못 찾았어요." + [실행 방법 찾기](분석 다시 → AI-01) 버튼으로 바꾼다.

## 4. 동작 규칙

### 4-1. 프로젝트 찾기(스캔)

- **훑는 범위:** 홈 폴더 아래만. 컴퓨터 전체는 몇 분씩 걸리고 쓸데없는 결과가 많다.
- **건너뛰는 폴더(이름 기준, OS 분기 없음):** 숨김 폴더(`.`으로 시작), `node_modules`, `Library`, `AppData`, `.Trash`, `build`, `dist`, `target`, `vendor`, `venv`, `.venv`, `Pods`, `Applications`.
- **프로젝트로 보는 기준:** 폴더에 아래 중 하나가 있으면 프로젝트다. 프로젝트를 찾으면 그 안으로는 더 내려가지 않는다(모노레포는 저장소 하나로 묶임).
  - `.git` 폴더
  - `package.json`, `pubspec.yaml`, `pom.xml`, `build.gradle`, `build.gradle.kts`, `pyproject.toml`, `requirements.txt`, `docker-compose.yml`, `docker-compose.yaml`, `compose.yaml`
- **깊이 제한:** 홈 기준 6단계까지(builder가 조정 가능).
- **이미 등록된 폴더**는 결과에 "이미 등록됨"으로 표시하고 체크할 수 없다.
- **시작 시점:** 프로젝트 추가 화면을 열 때 자동으로. 화면을 닫으면 멈춘다.
- **진행·중단:** 찾는 대로 하나씩 목록에 흘려보낸다(Stream). [멈추기]를 누르면 그때까지 찾은 것으로 끝낸다. 무거운 일은 isolate에서 돌려 화면이 멈추지 않게 한다(`checks/` `SystemProjectScan`과 같은 방식).
- 읽을 수 없는 폴더는 조용히 건너뛴다.

### 4-2. 분석(규칙으로 채우기)

분석 결과는 세 곳에 쓴다(건우 결정): 실행 방법 찾는 재료, 프로젝트 화면 소개, 다른 기능(환경 점검·AI 코드 점검 등)의 재료.
- 기술 스택·한 줄 설명 → `about.stack`·`about.summary`(기존 필드).
- 폴더 구조(맨 위 폴더·주요 설정 파일 목록) → **저장하지 않는다.** 필요한 기능이 분석 계약(6장)을 불러 그때 계산한다. 다시 계산이 싸고, 저장해 두면 폴더가 바뀔 때 낡는다(내 판단).

폴더 맨 위(프로젝트 루트)와 한 단계 아래 하위 폴더(예: `frontend/`, `backend/`, `api/`)의 파일을 본다. 찾은 것마다 `ProcessService`/`ComposeService` 하나.

| 보이는 파일 | 스택 태그 | 실행 항목 |
|---|---|---|
| `package.json` | Node.js + 의존성에 따라 React·Next.js·Vue·Vite·Express | `scripts`에 `dev`가 있으면 `["npm","run","dev"]`, 없고 `start`가 있으면 `["npm","start"]`. 둘 다 없으면 항목 없음. `pnpm-lock.yaml`/`yarn.lock`이 있으면 `pnpm`/`yarn` |
| `docker-compose.yml` 등 | Docker | `type: compose`, `file: ./<파일명>` |
| `pubspec.yaml` | Flutter(또는 Dart) | Flutter면 `["flutter","run"]` |
| `pyproject.toml`/`requirements.txt` | Python + Django·FastAPI·Flask | `manage.py` → `["python","manage.py","runserver"]`, `main.py`/`app.py` → `["python","<파일>"]` |
| `build.gradle(.kts)`/`pom.xml` | Java/Kotlin + Spring Boot | `gradlew` 있으면 `["./gradlew","bootRun"]`, `mvnw`면 `["./mvnw","spring-boot:run"]` |

- `cwd`는 그 파일이 있는 폴더(프로젝트 루트 기준 상대 경로).
- `id`는 하위 폴더 이름(루트면 스택 이름 소문자, 예: `web`). 겹치면 뒤에 숫자.
- **포트**는 확실할 때만: Vite 5173, Next.js 3000, Django 8000, Spring Boot 8080. `package.json` 스크립트에 `--port N`이 있으면 N. 모르면 비운다.
- `ready`는 포트가 있으면 포트 열림, 없으면 기본값.
- Compose와 다른 항목이 함께 있으면 Compose를 먼저 띄우도록 `dependsOn`을 건다.
- `about.summary`는 `package.json`의 `description` 또는 README 첫 문단 한 줄(있으면).
- 결과는 `ConfigValidator`로 검증하고, 실패하면 그 항목은 빼고 나머지만 쓴다.

명령은 인자 배열로만 만든다. 셸 문자열(`npm run dev && ...`)은 만들지 않는다.

### 4-3. AI로 파악하기(AI-01)

- 규칙으로 실행 항목을 하나도 못 찾았거나, 사용자가 대시보드에서 [실행 방법 찾기]를 눌렀을 때 버튼이 나온다.
- 보낼 파일 목록(README, 설정 파일, 의존성 파일, 최대 5개)과 내용을 보여 주고 **[보내기]를 누른 뒤에만** Gemini로 보낸다. `.env`·`.env.*`와 `.gitignore`에 적힌 파일은 고르지 않는다. 비밀값처럼 보이는 줄은 `●●●`로 가린다(AI-04와 같은 방식).
- Gemini에게 `about`(summary·stack)과 `services` 초안을 정해 둔 YAML 모양으로 받는다. 받은 초안은 규칙 결과와 똑같이 `ConfigValidator`를 거친 뒤 확인 창으로 간다.
- AI 결과도 "남이 만든 설정"과 같이 취급한다. 확인 없이 저장·실행하지 않는다.

### 4-4. 확인 후 저장

1. 등록(`addProject`)은 분석 전에 끝난다. 이때 `popoling.yaml`은 아직 쓰지 않는다. 초안은 확인 전까지 앱 메모리에만 둔다(앱을 껐다 켜면 다시 분석).
2. 카드의 [실행 방법 확인] → 실행될 명령 목록 확인 창(기존 `summarizeCommands` + 확인 창 재사용).
3. 확인하면 초안을 넣어 `updateProject`로 폴더에 `popoling.yaml`을 쓴다.
4. 폴더가 git 저장소(`.git` 폴더가 있음)이고 `popoling.yaml`이 추적되지 않은 새 파일이면 `.git/info/exclude`에 `popoling.yaml` 한 줄을 추가한다(이미 있으면 그대로). `.gitignore`는 건드리지 않는다. 저장소 파일이라 바꾸면 그 자체가 변경으로 보이기 때문이다.
5. 확인 전 상태에서는 [시작]·[전체 실행] 대상에서 뺀다(실행 항목이 아직 없으므로 자연히 빠진다).
6. 쓰기에 실패하면 등록은 유지하고 "실행 방법을 저장하지 못했어요" 안내 + 다시 시도.

## 5. 만드는 방법(Approaches)

1. **`core/` 계약 + `project/` 구현 + `ai/` AI-01 (채택)**: 계약만 `core/`에 추가하고, 찾기·규칙·화면은 등록과 `popoling.yaml` 쓰기를 이미 하는 `project/`에 새 파일로 둔다. AI-01은 같은 "초안" 계약을 `ai/`에서 구현한다. 지금 구조와 모듈 경계를 그대로 쓰고 사람별로 동시에 만들 수 있다.
2. **새 `discover/` 패키지**: 담당 경계는 깔끔하지만 패키지·CI·import 검사 설정이 늘고, 결과는 결국 `project/`가 써야 해서 이점이 작다. 1.5주 일정에 부담.
3. **`checks/` `scanFolder` 재사용**: 시작은 빠르지만 AI-04 전용 동작(보낼 파일 고르기·비밀값 세기)과 "프로젝트를 찾으면 멈추기"가 섞여 둘 다 복잡해진다.

1번을 골랐다(건우 결정).

## 6. 계약(core, 추가만)

```dart
/// 프로젝트로 보이는 폴더 하나.
class DiscoveredProject {
  final String folderPath;
  final String name;              // 폴더 이름
  final List<String> markers;     // 찾은 근거 파일 이름. 예: ['.git','package.json']
  final String? registeredId;     // 이미 등록돼 있으면 그 ID
}

/// 내 컴퓨터에서 프로젝트 폴더를 찾는다. 읽기만 하고 아무 데도 보내지 않는다.
abstract interface class ProjectDiscovery {
  /// [roots] 아래를 훑으며 찾는 대로 내보낸다. 구독을 취소하면 멈춘다.
  Stream<DiscoveredProject> discover(List<String> roots);
}

/// 분석 진행 단계. 카드에 "분석 중… 기술 스택 확인"처럼 보여 준다.
enum AnalysisStep { stack, structure, services, done }

/// 폴더 분석 결과. 규칙 구현(project/)과 AI 구현(ai/)이 같은 모양을 돌려준다.
class ProjectAnalysis {
  final About about;                    // stack·summary
  final List<String> topFolders;        // 폴더 구조: 맨 위 폴더. 예: ['frontend','backend']
  final List<String> configFiles;       // 찾은 설정 파일 상대 경로. 예: ['frontend/package.json']
  final List<ServiceConfig> services;   // 실행 항목 초안. 못 찾으면 빈 목록
  final String source;                  // 'rules' | 'ai'
}

abstract interface class ProjectAnalyzer {
  /// 명령을 실행하지 않는다. 폴더 밖은 읽지 않는다. 아무 데도 보내지 않는다.
  /// [onStep] 으로 진행 단계를 알린다.
  Future<ProjectAnalysis> analyze(String folderPath, {void Function(AnalysisStep)? onStep});
}
```

- 다른 기능(환경 점검·AI 점검 등)도 폴더 구조가 필요하면 `ProjectAnalyzer`를 불러 쓴다.
- 등록한 프로젝트의 분석 상태(`분석 중`·`확인 필요`·`못 찾음`)를 카드가 알 수 있게 하는 방법(이벤트 또는 조회 계약)은 builder가 기존 `events` 방식에 맞춰 정한다.
- 이름·필드는 builder가 기존 계약 스타일에 맞춰 다듬어도 된다. 가짜 구현(`core/fakes`)과 계약 테스트(`core/testing`)를 함께 둔다.
- AI-01은 [보내기] 확인을 받아야 하므로 `ProjectAnalyzer`를 바로 부르지 않고, D가 확인 창 → `LlmClient` → 초안 순으로 감싼다. 화면 연결 방식은 D와 A가 정한다.

## 7. 바뀌는 곳과 담당

| 곳 | 내용 | 담당 |
|---|---|---|
| `core/` | 위 계약·모델 추가, 가짜, 계약 테스트 | A |
| `project/` | 스캔 구현, 분석(규칙) 구현, 추가 화면의 후보 목록, 확인 창, `.git/info/exclude` 쓰기. **새 파일 위주**, `add_project_screen.dart`는 후보 목록 배치·등록 뒤 개발 홈으로 이동(지금은 `/dashboard`)만 수정 | A (B 패키지라 B에게 알림) |
| `catalog/` | 개발 홈 카드에 `분석 중`·`실행 방법 확인 필요`·`실행 방법 못 찾음` 상태와 버튼 | A (다른 담당 코드면 고치기 전에 물음) |
| `ai/` | AI-01: 보낼 파일 확인 → Gemini → `ProjectAnalysis`(`source: 'ai'`) | D |
| `runner/` | 대시보드 빈 상태 문구·[실행 방법 찾기] 버튼 | A |
| `app/` | 진짜 구현 연결(`provide`) | A |
| 문서 | 기획서: 비목표에서 "실행 명령 자동 감지"·AI-01 제거, FR(프로젝트 찾기·자동 채우기)·AT 추가. 역할분담·일정 | A(PM) |

B에게는 새 일을 주지 않는다.

## 8. 시험(인수 테스트 후보)

- 홈 아래 `~/dev/a`(`package.json`에 `dev` 스크립트), `~/dev/b`(compose), `~/dev/c`(설정 파일 없음, `.git`만)를 두고 추가 화면을 열면 → 후보 3건(이름 + 경로).
- 셋을 등록 → 상세 화면이 아니라 개발 홈으로 간다. 카드가 `분석 중` → a·b는 `실행 방법 확인 필요`, c는 `실행 방법 못 찾음`+[AI로 파악하기].
- 확인 전 a의 [시작]은 막혀 있다. [실행 방법 확인] → 확인 창 → 확인 후 `popoling.yaml`이 생기고 [시작]이 열린다.
- `node_modules` 안의 `package.json`은 찾지 않는다. 이미 등록된 폴더는 "이미 등록됨".
- [멈추기] 후 그때까지 찾은 것만 남는다. 스캔 중에도 화면이 반응한다.
- 등록 후 `git status`에 변경이 없다(`.git/info/exclude`에 `popoling.yaml`).
- 확인 창에서 [취소]하면 아무것도 등록·저장되지 않는다.
- AI-01: [보내기] 전에는 네트워크 호출이 없다. 보낸 내용에 `.env` 값이 없다.
- 규칙 단위 테스트: 표의 유형별 예시 폴더 → 기대 초안.

## 9. 한계

- 규칙에 없는 유형은 AI-01이나 직접 입력에 맡긴다. 포트는 확실할 때만 채운다.
- 처음 훑을 때 macOS가 문서·데스크톱·다운로드 접근 권한 창을 띄운다.
- 추측한 명령은 틀릴 수 있다. 반드시 확인 창을 거친다.
- 설정은 각자 컴퓨터에만 생긴다(팀 공유 없음).
- 일정: 개발 마감 12/11까지 약 1.5주, A의 남은 이슈가 13개라 부담이 크다. 우선순위는 규칙 채우기(폴더 직접 등록에도 효과) → 찾기 화면 → AI-01.

## 10. builder에게 맡기는 것

- 깊이 제한·건너뛸 폴더 목록 세부, 스택 태그 이름 표기.
- 후보 목록 화면의 세부 배치(기존 `core/ui` 컴포넌트와 목업 v2 톤을 따른다).
- 계약 이름·필드 다듬기(추가만, 기존 계약 변경 금지).
- 분석 상태를 카드에 전달하는 방식(이벤트·조회 계약).

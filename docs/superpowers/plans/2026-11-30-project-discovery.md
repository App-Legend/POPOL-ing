# 프로젝트 찾기·등록 분석(구조 파악) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 프로젝트를 등록하면 앱이 구조(스택·구성·DB·외부 연결·API·실행 방법)를 규칙으로 파악해 보여 주고, 확인받은 실행 방법을 `popoling.yaml`에 저장한다. 추가 화면에서 이 PC의 프로젝트 후보도 찾아 준다.

**Architecture:** `core/`에 모델·계약·끼울 자리(`ProjectSetupPanels`)를 **추가만** 한다. 구현은 전부 `project/`의 새 파일(`lib/src/discovery/`)에 두고 `register()`에서 `provide`한다. 카탈로그 카드와 대시보드는 `core`의 끼울 자리로만 위젯을 받는다(서로 import 금지). AI-01 진짜 구현은 D 몫이라 이 계획은 계약과 가짜까지만.

**Tech Stack:** Flutter 데스크톱(Dart 3), `yaml` 패키지(이미 `project/`에 있음), `flutter_test`. 새 패키지 추가 없음.

**Spec:** `docs/superpowers/specs/2026-11-30-project-discovery-design.md` (기획서 v1.5 FR-22·23, AT-37~39)

## Global Constraints

- 기능 패키지는 `core/`만 import한다. `.github/scripts/check-imports.sh`가 통과해야 한다.
- `core/` 계약·모델은 추가만. 기존 클래스·시그니처를 바꾸지 않는다. `core/` 변경 PR은 1명 승인.
- 찾기·분석은 읽기만 한다. 명령을 실행하지 않는다. 홈 폴더 밖을 읽지 않는다.
- `.env`·`.env.*`는 읽지 않는다. 예외는 `.env.example`·`.env.sample`이고, 그것도 변수 **이름**만 쓴다(값은 버림).
- 실행 명령은 인자 배열로만 만든다. 셸 문자열 금지.
- 확인 전에는 `popoling.yaml`을 쓰지 않는다. 확인 후 새로 만든 경우에만 `.git/info/exclude`에 `popoling.yaml` 추가. `.gitignore`는 건드리지 않는다.
- 화면 문구는 간결한 존댓말, 상태는 색 + 글자(`StatusChip`). 문구는 스펙 3장 그대로: `분석 중…`, `실행 방법 확인 필요`, `실행 방법 못 찾음`, `[실행 방법 확인]`, `[AI로 파악하기]`, `[AI로 더 파악하기]`, `[다시 분석]`, `[직접 적기]`, `[확인하고 저장]`, `이 PC에서 프로젝트로 보이는 폴더 N건`, `찾는 중… N건`, `[멈추기]`, `이미 등록됨`, `[선택한 N개 등록]`, `바탕화면·문서 폴더를 살펴봐요 (macOS가 권한을 물을 수 있어요)`.
- OS 분기 코드를 쓰지 않는다(홈은 `HOME` → `USERPROFILE` 순으로 환경변수).
- 명령은 해당 패키지 폴더에서 실행한다(`cd project && flutter test`).
- 테스트 실행은 test-runner 에이전트에 맡겨도 된다.

## Review Focus

1. **심볼릭 링크·아주 큰 홈 폴더** — 링크를 따라가 무한히 돌거나 홈 밖으로 나가면 안 된다. `followLinks: false`, 깊이 6. → Task 6에 테스트.
2. **깨진 설정 파일**(잘못된 JSON의 `package.json`, 깨진 YAML의 compose·openapi) — 분석 전체가 실패하지 않고 그 파일만 건너뛴 부분 결과를 내야 한다. → Task 2·3에 테스트.
3. **분석 뒤 폴더가 지워지거나 옮겨짐** — [확인하고 저장]에서 앱이 죽지 않고 "실행 방법을 저장하지 못했어요"를 보여야 한다. → Task 7에 테스트.
4. **후보 여러 개를 한 번에 등록하다 하나가 실패**(이미 등록됨·폴더 없음) — 나머지는 등록되고 실패한 것만 알려야 한다. → Task 9에 테스트.
5. **`.git`이 파일이거나 `.git/info/`가 없음** — 파일이면 건너뛰고, `info/`가 없으면 만들어서 쓴다. 기존 exclude 내용은 지우지 않는다. → Task 7에 테스트.

---

## File Structure

| 파일 | 하는 일 |
|---|---|
| `core/lib/models/project_analysis.dart` | `ProjectAnalysis`·부분·근거·API 모델, `toMap`/`fromMap` |
| `core/lib/models/discovered_project.dart` | 찾기 결과 한 건 |
| `core/lib/contracts/project_discovery.dart` | `ProjectDiscovery` |
| `core/lib/contracts/project_analyzer.dart` | `ProjectAnalyzer` |
| `core/lib/contracts/project_analysis_store.dart` | `ProjectAnalysisStore` |
| `core/lib/contracts/ai_project_analyzer.dart` | `AiProjectAnalyzer`(D 구현) |
| `core/lib/contracts/project_setup_panels.dart` | 끼울 자리 `ProjectSetupPanels` |
| `core/lib/fakes/fake_project_discovery.dart` 등 4개 | 가짜 |
| `project/lib/src/discovery/rules/*.dart` | 규칙(스택·DB·외부·API·실행) — 파일 하나에 한 종류 |
| `project/lib/src/discovery/rule_project_analyzer.dart` | 규칙을 모아 `ProjectAnalyzer` 구현 |
| `project/lib/src/discovery/file_project_discovery.dart` | `ProjectDiscovery` 구현 |
| `project/lib/src/discovery/file_analysis_store.dart` | `ProjectAnalysisStore` 구현(`project-analysis.json`) |
| `project/lib/src/discovery/setup_controller.dart` | 프로젝트별 분석 상태·확인 저장 |
| `project/lib/src/discovery/git_exclude.dart` | `.git/info/exclude` 추가 |
| `project/lib/src/discovery/widgets/*.dart` | 카드 상태 위젯, 확인 창, 머리 요약, 설정 탭 구조 패널, 후보 목록 |

---

### Task 1: core 모델·계약·끼울 자리·가짜

**Files:**
- Create: `core/lib/models/project_analysis.dart`, `core/lib/models/discovered_project.dart`
- Create: `core/lib/contracts/project_discovery.dart`, `project_analyzer.dart`, `project_analysis_store.dart`, `ai_project_analyzer.dart`, `project_setup_panels.dart`
- Create: `core/lib/fakes/fake_project_discovery.dart`, `fake_project_analyzer.dart`, `fake_project_analysis_store.dart`, `fake_ai_project_analyzer.dart`
- Modify: `core/lib/models.dart`, `core/lib/contracts.dart`, `core/lib/fakes.dart` (export 줄 추가만)
- Test: `core/test/project_analysis_test.dart`

**Interfaces:**
- Produces (모두 `const` 생성자, 필드 `final`, 목록 기본값 `const []`):
  - `enum PartRole { frontend, backend, app, other }`, `enum AnalysisSource { rules, ai }`, `enum AnalysisStep { stack, structure, services, done }`
  - `Evidence({required String path, String? detail})`, `toString()` → `'path (detail)'` 또는 `'path'`
  - `ProjectPart({required String path, required PartRole role, List<String> stack, required Evidence evidence})` — `path`는 루트면 `'.'`
  - `FoundThing({required String name, List<Evidence> evidence})`
  - `ApiRoute({required String method, required String path, required Evidence evidence})` — method 대문자
  - `ProjectAnalysis({String? summary, List<String> stack, List<ProjectPart> parts, List<FoundThing> databases, List<FoundThing> externals, List<ApiRoute> apis, List<ServiceConfig> services, Set<AnalysisSource> sources, required DateTime analyzedAt})`, `bool get hasFrontAndBack`, `String get headline`(스택 + `API n개`를 ` · `로, API 0개면 생략), `Map<String, Object?> toMap()`, `factory ProjectAnalysis.fromMap(Map<String, Object?>)` — services는 `ServiceConfig.toMap()`과 `ProjectConfig.fromMap({'version':1,'services':[...]}).services`로 왕복
  - `DiscoveredProject({required String folderPath, required String name, List<String> markers, String? registeredId})`
  - `abstract interface class ProjectDiscovery { Stream<DiscoveredProject> discover(List<String> roots); }`
  - `abstract interface class ProjectAnalyzer { Future<ProjectAnalysis> analyze(String folderPath, {void Function(AnalysisStep)? onStep}); }`
  - `abstract interface class ProjectAnalysisStore { Future<ProjectAnalysis?> get(String projectId); Future<void> save(String projectId, ProjectAnalysis a); Stream<String> get changes; }`
  - `abstract interface class AiProjectAnalyzer { Future<ProjectAnalysis?> analyze(BuildContext context, String folderPath, ProjectAnalysis base); }`
  - `class ProjectSetupPanels { const ProjectSetupPanels({this.setup, this.headline}); final Widget Function(BuildContext, Project)? setup; final Widget Function(BuildContext, Project)? headline; }`
  - 가짜: `FakeProjectDiscovery(List<DiscoveredProject> found)` — 넣어 둔 것을 차례로 내보냄. `FakeProjectAnalyzer({Map<String, ProjectAnalysis> byFolder})` — 없으면 빈 분석. `FakeProjectAnalysisStore()` — 메모리 Map. `FakeAiProjectAnalyzer({ProjectAnalysis? result})` — `result` 없으면 null(보내기 취소와 같음).
- 계약 문서 주석에 지켜야 할 약속을 스펙 6장대로 적는다(읽기만, `.env` 값 안 읽음, 등).

- [ ] **Step 1: 실패하는 테스트**

```dart
test('ProjectAnalysis 는 toMap/fromMap 으로 그대로 돌아온다', () {
  final a = ProjectAnalysis(
    summary: '쇼핑몰', stack: ['React', 'Spring Boot'],
    parts: [ProjectPart(path: 'frontend', role: PartRole.frontend, stack: ['React'], evidence: Evidence(path: 'frontend/package.json'))],
    databases: [FoundThing(name: 'MySQL', evidence: [Evidence(path: 'docker-compose.yml', detail: 'mysql:8')])],
    externals: [FoundThing(name: 'AWS', evidence: [Evidence(path: 'backend/build.gradle', detail: 'aws-sdk')])],
    apis: [ApiRoute(method: 'GET', path: '/api/users', evidence: Evidence(path: 'backend/openapi.yaml'))],
    services: [ProcessService(id: 'frontend', command: ['npm', 'run', 'dev'], cwd: 'frontend', ports: [5173])],
    sources: {AnalysisSource.rules}, analyzedAt: DateTime(2026, 11, 30, 14, 2));
  final b = ProjectAnalysis.fromMap(a.toMap());
  expect(b.toMap(), a.toMap());
});
test('headline 은 스택과 API 개수를 잇고 API 가 없으면 뺀다', () {
  expect(ProjectAnalysis(stack: ['React', 'MySQL'], apis: [ApiRoute(method: 'GET', path: '/a', evidence: Evidence(path: 'o.yaml'))], analyzedAt: DateTime(2026)).headline, 'React · MySQL · API 1개');
  expect(ProjectAnalysis(stack: ['React'], analyzedAt: DateTime(2026)).headline, 'React');
});
test('hasFrontAndBack 은 frontend·backend 부분이 둘 다 있을 때만 true', () { /* parts 로 두 경우 */ });
test('FakeProjectAnalysisStore 는 저장하면 changes 로 ID 를 알린다', () async { /* save → expect(changes, emits('p1')), get == 저장한 것 */ });
```

- [ ] **Step 2: 실패 확인** — Run: `cd core && flutter test test/project_analysis_test.dart` → 컴파일 실패(없는 클래스).
- [ ] **Step 3: 위 Interfaces대로 구현**, export 줄 추가.
- [ ] **Step 4: 통과 확인** — 같은 명령 PASS, `cd core && flutter analyze` 문제 0.
- [ ] **Step 5: 커밋** — `git commit -m "feat(core): 등록 분석 모델·계약·끼울 자리와 가짜 (FR-22·23)"`

---

### Task 2: 규칙 — 부분(구성)·스택·한 줄 설명

**Files:**
- Create: `project/lib/src/discovery/rules/folder_reader.dart` — 안전한 파일 읽기 도우미
- Create: `project/lib/src/discovery/rules/parts_rule.dart`
- Test: `project/test/discovery/parts_rule_test.dart`

**Interfaces:**
- Consumes: Task 1 모델
- Produces:
  - `class FolderReader { FolderReader(String root); Future<String?> text(String rel); Future<Map<String, Object?>?> json(String rel); Future<Object?> yaml(String rel); Future<bool> exists(String rel); Future<List<String>> childDirs(); }` — 실패·깨진 파일은 예외 없이 null. `.env`·`.env.*`(`.env.example`·`.env.sample` 빼고)를 요청하면 항상 null. 1MB 넘는 파일은 null.
  - `const markerFiles = ['package.json','pubspec.yaml','pom.xml','build.gradle','build.gradle.kts','pyproject.toml','requirements.txt']` (Compose 파일은 부분 표지가 아님)
  - `Future<List<ProjectPart>> findParts(FolderReader r)` — 루트 + `childDirs()`(숨김·`node_modules` 등 Task 6 건너뛰기 목록 제외) 중 표지 파일이 있는 폴더. 역할·스택은 스펙 4-2 표.
  - `Future<String?> findSummary(FolderReader r)` — `package.json` `description` → README 첫 문단(제목·빈 줄 건너뜀, 120자 자름)
  - `Set<String> dependencyNames(...)` 류 도우미는 이 파일 안 private로. 의존성 이름 읽기: `package.json`의 `dependencies`+`devDependencies` 키, `requirements.txt` 줄의 이름 부분, `pyproject.toml`은 텍스트 포함 검사, gradle·pom은 텍스트 포함 검사.

- [ ] **Step 1: 실패하는 테스트** (임시 폴더에 파일을 쓰고 확인)

```dart
test('frontend(React+Vite)·backend(Spring) 를 부분 둘로, 역할과 스택을 붙인다', () async {
  // frontend/package.json {"dependencies":{"react":"18"},"devDependencies":{"vite":"5"}}
  // backend/build.gradle  "implementation 'org.springframework.boot:spring-boot-starter-web'"
  final parts = await findParts(FolderReader(dir.path));
  expect(parts.map((p) => (p.path, p.role, p.stack)), [
    ('backend', PartRole.backend, ['Java', 'Spring Boot']),
    ('frontend', PartRole.frontend, ['Node.js', 'React', 'Vite']),
  ]);
  expect(parts.first.evidence.path, 'backend/build.gradle');
});
test('루트에만 package.json(express) 이면 부분 하나, path 는 "."', ...);
test('pubspec.yaml 에 flutter 가 있으면 app 역할 Flutter', ...);
test('깨진 package.json 은 건너뛰고 나머지 부분은 찾는다', ...);   // Review Focus 2
test('node_modules·.git 하위 폴더는 부분으로 보지 않는다', ...);
test('한 줄 설명: description 우선, 없으면 README 첫 문단 120자', ...);
test('FolderReader 는 .env 를 읽지 않고 .env.example 은 읽는다', ...);
```

- [ ] **Step 2: 실패 확인** — `cd project && flutter test test/discovery/parts_rule_test.dart` → FAIL
- [ ] **Step 3: 구현** — 부분은 path 사전순 정렬. 스택 이름 표기는 스펙 4-2 표 그대로.
- [ ] **Step 4: 통과 확인** — PASS
- [ ] **Step 5: 커밋** — `feat(project): 등록 분석 규칙 — 구성·스택·한 줄 설명`

---

### Task 3: 규칙 — DB·외부 연결·API

**Files:**
- Create: `project/lib/src/discovery/rules/database_rule.dart`, `external_rule.dart`, `api_rule.dart`
- Test: `project/test/discovery/structure_rules_test.dart`

**Interfaces:**
- Consumes: `FolderReader`, `ProjectPart`(Task 2)
- Produces:
  - `Future<List<FoundThing>> findDatabases(FolderReader r, List<ProjectPart> parts)` — Compose 파일(`docker-compose.yml`·`docker-compose.yaml`·`compose.yaml`, 루트와 부분 폴더)의 `services.*.image` 앞부분 + 부분의 의존성. 매핑은 스펙 4-2 DB 표. 같은 이름은 하나로 합치고 근거를 모은다. ORM만 있고 종류를 모르면 `name: 'DB 사용(종류 모름)'`, 다른 근거로 종류가 나오면 이 항목은 빼고 근거를 그 종류에 붙인다.
  - `Future<List<FoundThing>> findExternals(FolderReader r, List<ProjectPart> parts)` — 스펙 4-2 외부 연결 표. `.env.example`·`.env.sample`은 `=` 앞 이름만 본다.
  - `Future<List<ApiRoute>> findApis(FolderReader r, List<ProjectPart> parts)` — 부분 폴더·그 `docs/`·`src/main/resources/`의 `openapi.yaml|yml|json`, `swagger.yaml|json`. `paths` 키 × HTTP 메서드(get·post·put·patch·delete). 최대 200개, path 사전순 → 메서드순.

- [ ] **Step 1: 실패하는 테스트**

```dart
test('compose 의 mysql:8 이미지와 의존성 mysql2 를 MySQL 하나로 합친다', () async {
  // docker-compose.yml: services: { db: { image: mysql:8 } } / api/package.json deps mysql2
  final dbs = await findDatabases(r, parts);
  expect(dbs.single.name, 'MySQL');
  expect(dbs.single.evidence.map((e) => e.path), containsAll(['docker-compose.yml', 'api/package.json']));
});
test('prisma 만 있으면 "DB 사용(종류 모름)", pg 가 함께 있으면 PostgreSQL 하나', ...);
test('aws-sdk 의존성과 .env.example 의 AWS_ACCESS_KEY_ID 를 AWS 하나로', ...);
test('.env 의 AWS_SECRET 은 읽지 않는다 — .env 만 있으면 외부 연결 0개', ...); // Global Constraint
test('.env.example 의 값은 근거에 남기지 않는다(이름만)', () async {
  // .env.example: AWS_ACCESS_KEY_ID=AKIAEXAMPLE
  final ext = await findExternals(r, parts);
  expect(ext.single.evidence.single.toString(), isNot(contains('AKIAEXAMPLE')));
});
test('backend/openapi.yaml 의 paths 3개를 ApiRoute 3개로', ...);
test('깨진 openapi.yaml 은 API 0개로, 예외 없음', ...);         // Review Focus 2
test('API 는 200개까지만', ...);
```

- [ ] **Step 2: 실패 확인** — `flutter test test/discovery/structure_rules_test.dart` → FAIL
- [ ] **Step 3: 구현**
- [ ] **Step 4: 통과 확인**
- [ ] **Step 5: 커밋** — `feat(project): 등록 분석 규칙 — DB·외부 연결·OpenAPI`

---

### Task 4: 규칙 — 실행 방법, 그리고 `RuleProjectAnalyzer`로 모으기

**Files:**
- Create: `project/lib/src/discovery/rules/services_rule.dart`
- Create: `project/lib/src/discovery/rule_project_analyzer.dart`
- Test: `project/test/discovery/rule_project_analyzer_test.dart`

**Interfaces:**
- Consumes: Task 2·3 함수, `ConfigValidator`(core 계약)
- Produces:
  - `Future<List<ServiceConfig>> findServices(FolderReader r, List<ProjectPart> parts)` — 스펙 4-2 실행 방법 표(id·cwd·포트·준비 조건·Compose `dependsOn` 규칙 포함).
  - `class RuleProjectAnalyzer implements ProjectAnalyzer { RuleProjectAnalyzer(this.validator, {DateTime Function()? clock}); }` — `onStep` 순서 `stack → structure → services → done`. `stack`은 부분 스택 + DB + 외부 연결 이름을 중복 없이 순서대로(부분 스택 → DB → 외부). `services`는 `validator.validate(ProjectConfig(services: s))`의 문제 경로 `services[i]`에 해당하는 항목을 뺀다. `sources: {AnalysisSource.rules}`.

- [ ] **Step 1: 실패하는 테스트**

```dart
test('AT-38 샘플: db(compose) → frontend(npm run dev, 5173) · backend(./gradlew bootRun, 8080)', () async {
  // frontend/package.json scripts.dev, vite / backend/build.gradle spring-boot + gradlew / docker-compose.yml mysql
  final a = await RuleProjectAnalyzer(const SchemaConfigValidator()).analyze(dir.path);
  expect(a.services.map((s) => s.id), ['db', 'backend', 'frontend']);
  final fe = a.services.whereType<ProcessService>().firstWhere((s) => s.id == 'frontend');
  expect((fe.command, fe.cwd, fe.ports, fe.dependsOn), (['npm', 'run', 'dev'], 'frontend', [5173], ['db']));
  final be = a.services.whereType<ProcessService>().firstWhere((s) => s.id == 'backend');
  expect((be.command, be.ports), (['./gradlew', 'bootRun'], [8080]));
  expect(a.stack, ['Java', 'Spring Boot', 'Node.js', 'React', 'Vite', 'MySQL']);
});
test('pnpm-lock.yaml 이 있으면 pnpm, scripts 에 dev 가 없고 start 만 있으면 [pm, start]', ...);
test('scripts 의 --port 3001 을 포트로', ...);
test('manage.py 면 python manage.py runserver, 포트 8000', ...);
test('.git 만 있는 폴더는 services 0개(실행 방법 못 찾음)', ...);
test('onStep 은 stack, structure, services, done 순서', ...);
test('id 가 겹치면 -2 를 붙인다', ...);
```

- [ ] **Step 2: 실패 확인** — FAIL
- [ ] **Step 3: 구현**
- [ ] **Step 4: 통과 확인** — `cd project && flutter test test/discovery/` 전부 PASS
- [ ] **Step 5: 커밋** — `feat(project): 등록 분석 규칙 — 실행 방법과 RuleProjectAnalyzer`

---

### Task 5: 분석 저장소 `FileAnalysisStore`

**Files:**
- Create: `project/lib/src/discovery/file_analysis_store.dart`
- Test: `project/test/discovery/file_analysis_store_test.dart`

**Interfaces:**
- Consumes: `ProjectAnalysis.toMap/fromMap`
- Produces: `class FileAnalysisStore implements ProjectAnalysisStore { FileAnalysisStore(Future<File> Function() file); }` — JSON `{ "<projectId>": <analysis map> }`. 원자적 저장(임시 파일 → rename, `FileProjectRepository._saveConfig`와 같은 방식). 깨진 파일은 빈 것으로 보고 `.bak`으로 옮긴 뒤 계속(AI 분석 기록과 같은 방식).

- [ ] **Step 1: 실패하는 테스트** — `저장하고 새 인스턴스로 읽으면 같다`, `다른 프로젝트 것은 남는다`, `save 하면 changes 로 ID`, `깨진 JSON 이면 null 을 주고 .bak 으로 옮긴다`.
- [ ] **Step 2~4:** 실패 확인 → 구현 → 통과
- [ ] **Step 5: 커밋** — `feat(project): 분석 결과 저장소(project-analysis.json)`

---

### Task 6: 프로젝트 찾기 `FileProjectDiscovery`

**Files:**
- Create: `project/lib/src/discovery/file_project_discovery.dart`
- Test: `project/test/discovery/file_project_discovery_test.dart`

**Interfaces:**
- Consumes: `ProjectRepository.listProjects()`(이미 등록됨 판정), `markerFiles`(Task 2)
- Produces:
  - `class FileProjectDiscovery implements ProjectDiscovery { FileProjectDiscovery(this.projects, {this.maxDepth = 6}); }`
  - `const skipDirNames = {'node_modules','Library','AppData','build','dist','target','vendor','venv','Pods','Applications'}` + `.`으로 시작하는 이름
  - `String? homeFolder()` — `Platform.environment['HOME'] ?? Platform.environment['USERPROFILE']`
  - 폴더에 `.git`(폴더든 파일이든) 또는 표지 파일 또는 Compose 파일이 있으면 내보내고 그 아래로 안 내려감. `Directory.list(followLinks: false)`. 같은 경로 두 번 내보내지 않음. 구독 취소 시 즉시 멈춤(`async*` + `await for`면 자연히 멈춤). 등록 판정은 경로 비교(끝 구분자 제거).
  - `// shortcut: isolate 없이 비동기 Directory.list 로 화면을 막지 않는다. 홈이 아주 크면 느릴 수 있다 — 체감되면 isolate 로.`

- [ ] **Step 1: 실패하는 테스트** (가짜 홈 = 임시 폴더)

```dart
test('AT-37: a(package.json)·b(compose)·c(.git) 3건, node_modules 안은 없음', ...);
test('프로젝트 폴더 안으로는 더 내려가지 않는다(a/sub/package.json 은 따로 안 나옴)', ...);
test('이미 등록된 폴더는 registeredId 를 채운다', ...);
test('깊이 7 에 있는 프로젝트는 찾지 않는다', ...);
test('심볼릭 링크는 따라가지 않는다(자기 자신을 가리키는 링크로 무한 반복 없음)', ...); // Review Focus 1
test('구독을 취소하면 더 내보내지 않는다', ...);
```

- [ ] **Step 2~4:** 실패 확인 → 구현 → 통과
- [ ] **Step 5: 커밋** — `feat(project): 이 PC의 프로젝트 후보 찾기 (FR-22)`

---

### Task 7: 분석 진행 관리 `SetupController`와 `.git/info/exclude`

**Files:**
- Create: `project/lib/src/discovery/git_exclude.dart`
- Create: `project/lib/src/discovery/setup_controller.dart`
- Test: `project/test/discovery/setup_controller_test.dart`, `project/test/discovery/git_exclude_test.dart`

**Interfaces:**
- Consumes: `ProjectAnalyzer`, `ProjectAnalysisStore`, `ProjectRepository`
- Produces:
  - `Future<void> addGitExclude(String folderPath, String fileName)` — `.git`이 폴더일 때만. `info/` 없으면 만들고, 줄이 이미 있으면 그대로, 기존 내용 뒤에 줄바꿈 맞춰 추가.
  - `sealed class SetupState` — `Analyzing(AnalysisStep step)`, `NeedsConfirm(ProjectAnalysis a)`, `NotFound(ProjectAnalysis a)`, `Configured`, `Failed(String message)`
  - `class SetupController extends ChangeNotifier { SetupController({required ProjectAnalyzer analyzer, required ProjectAnalysisStore store, required ProjectRepository projects}); SetupState? stateOf(Project p); Future<void> analyze(Project p); Future<void> confirm(Project p); Future<void> merge(Project p, ProjectAnalysis a); }`
    - `stateOf`: `p.config?.services`가 있으면 `Configured`. 아니면 메모리 상태, 없으면 저장소의 마지막 분석으로 `NeedsConfirm`/`NotFound`, 그것도 없으면 `null`(위젯이 `analyze` 시작).
    - `analyze`: `Analyzing(step)` 알림 → 끝나면 `store.save` → `NeedsConfirm`(services 있음) 또는 `NotFound`. 예외 → `Failed('분석하지 못했어요: …')`. 같은 프로젝트를 동시에 두 번 돌리지 않는다.
    - `confirm`: `popoling.yaml`이 없었는지 기억 → `about`이 비어 있으면 스택·한 줄 설명을 채운 `ProjectConfig(about, services)`로 `projects.updateProject` → 새로 만들었으면 `addGitExclude(folder, 'popoling.yaml')` → `Configured`. 실패하면 `Failed('실행 방법을 저장하지 못했어요. 다시 시도해 주세요.')`, 등록은 유지.
    - `merge`: AI 결과를 저장소에 저장하고 상태 갱신(Task 8의 AI 버튼이 씀).

- [ ] **Step 1: 실패하는 테스트**

```dart
test('analyze → NeedsConfirm, 저장소에 저장', ...);
test('services 가 없으면 NotFound', ...);
test('confirm 하면 popoling.yaml 이 생기고 .git/info/exclude 에 popoling.yaml 한 줄', ...);  // FileProjectRepository + 임시 폴더
test('confirm: about 이 이미 있으면 덮어쓰지 않는다', ...);
test('confirm 전에는 popoling.yaml 이 없다', ...);
test('분석 뒤 폴더가 지워지면 confirm 은 Failed(실행 방법을 저장하지 못했어요…), 예외 없음', ...); // Review Focus 3
test('git_exclude: .git 이 파일이면 아무것도 안 함', ...);                    // Review Focus 5
test('git_exclude: info/ 가 없으면 만들고, 기존 줄은 남기고, 두 번 불러도 한 줄', ...); // Review Focus 5
```

- [ ] **Step 2~4:** 실패 확인 → 구현 → 통과
- [ ] **Step 5: 커밋** — `feat(project): 분석 진행 관리와 확인 후 저장, .git/info/exclude`

---

### Task 8: 카드·대시보드 상태 위젯, 확인 창, 머리 요약

**Files:**
- Create: `project/lib/src/discovery/widgets/setup_status.dart` — `ProjectSetupPanels.setup`에 들어갈 위젯
- Create: `project/lib/src/discovery/widgets/confirm_services_dialog.dart`
- Create: `project/lib/src/discovery/widgets/analysis_headline.dart` — `ProjectSetupPanels.headline`
- Test: `project/test/discovery/setup_widgets_test.dart`

**Interfaces:**
- Consumes: `SetupController`(Task 7), `summarizeCommands`(기존 `project/lib/src/command_summary.dart`), `AiProjectAnalyzer?`(없으면 AI 버튼 숨김)
- Produces:
  - `SetupStatus({required Project project, required SetupController controller, AiProjectAnalyzer? ai, required VoidCallback onEdit})` — 상태별: `null`이면 첫 빌드 뒤 `analyze` 시작. `Analyzing` → `StatusChip('분석 중…')` + 단계 글자(`기술 스택 확인`/`구조 파악`/`실행 방법 찾기`). `NeedsConfirm` → `StatusChip('실행 방법 확인 필요')` + `headline` + `[실행 방법 확인]`. `NotFound` → `StatusChip('실행 방법 못 찾음')` + `[AI로 파악하기]`(ai 있을 때) + `[직접 적기]`(→ `onEdit`). `Failed` → 메시지 + `[다시 분석]`. `Configured` → `SizedBox.shrink()`.
  - `Future<bool> showConfirmServicesDialog(BuildContext, ProjectAnalysis)` — 제목 `실행 방법 확인`, 구조 요약 한 줄, `summarizeCommands(services)`, 찾은 방법(`규칙으로 찾았어요`/`AI가 찾았어요`), 버튼 `[취소]`·`[확인하고 저장]`.
  - `AnalysisHeadline({required Project project, required ProjectAnalysisStore store})` — 저장된 분석의 `headline`, 없으면 아무것도 안 그림. `store.changes`로 갱신.

- [ ] **Step 1: 실패하는 테스트** (가짜 분석기·저장소·저장소 계약 가짜로)

```dart
testWidgets('처음 그리면 분석을 시작하고 "분석 중…" 을 보인다', ...);
testWidgets('끝나면 "실행 방법 확인 필요" 와 [실행 방법 확인]', ...);
testWidgets('[실행 방법 확인] → 창에 명령 목록, [취소] 하면 저장 안 됨', ...);
testWidgets('[확인하고 저장] 하면 updateProject 가 services 와 함께 불린다', ...);
testWidgets('못 찾으면 "실행 방법 못 찾음", ai 가 없으면 [AI로 파악하기] 를 숨긴다', ...);
testWidgets('[AI로 파악하기] 에서 null(보내기 취소) 이면 아무것도 바뀌지 않는다', ...);
testWidgets('AnalysisHeadline 은 저장된 headline 을 보이고 저장소가 바뀌면 갱신', ...);
```

- [ ] **Step 2~4:** 실패 확인 → 구현 → 통과
- [ ] **Step 5: 커밋** — `feat(project): 카드 분석 상태·실행 방법 확인 창·머리 요약 위젯`

---

### Task 9: 프로젝트 추가 화면 — 후보 목록, 여러 개 등록, 개발 홈으로

**Files:**
- Create: `project/lib/src/discovery/widgets/candidate_list.dart`
- Modify: `project/lib/src/screens/add_project_screen.dart` — 생성자에 `ProjectDiscovery? discovery`, `List<String> roots`, `SetupController? setup` 추가(기본값으로 기존 호출 유지), 등록 성공 후 이동을 `/dashboard` → `/home`으로, 후보 목록 배치
- Modify: `project/test/add_project_screen_test.dart` — `/dashboard`로 가던 기대를 `/home`으로
- Test: `project/test/discovery/candidate_list_test.dart`

**Interfaces:**
- Consumes: `ProjectDiscovery`(Task 6), `SetupController.analyze`(Task 7)
- Produces: `CandidateList({required Stream<DiscoveredProject> found, required void Function(List<DiscoveredProject>) onRegister})` — 제목 `이 PC에서 프로젝트로 보이는 폴더 N건`, 안내 줄, 찾는 중이면 `찾는 중… N건` + `[멈추기]`(구독 취소), 이미 등록됨은 체크 불가, 버튼 `[선택한 N개 등록]`(0개면 꺼짐). 경로는 홈을 `~`로 줄여 보인다.
- 등록 흐름: 후보 n개를 차례로 `addProject` → 성공한 것마다 `setup.analyze` 시작(기다리지 않음) → 실패한 것은 이름과 이유를 모아 한 줄로 → 하나라도 성공하면 `/home`으로. 폴더 직접 고르기 흐름은 그대로(`popoling.yaml`이 있으면 등록 전 명령 확인 창 유지), 이동만 `/home`.

- [ ] **Step 1: 실패하는 테스트**

```dart
testWidgets('후보 3건이 이름·경로와 함께 보이고 이미 등록됨은 체크할 수 없다', ...);
testWidgets('[멈추기] 를 누르면 그 뒤 후보는 더해지지 않는다', ...);
testWidgets('두 개를 골라 등록하면 둘 다 등록되고 개발 홈(/home) 으로 간다', ...);
testWidgets('하나가 실패해도 나머지는 등록되고 실패한 이름과 이유를 알린다', ...);   // Review Focus 4
testWidgets('명령이 없는 폴더를 직접 골라 등록하면 개발 홈으로 간다', ...);       // 기존 테스트 기대 변경
```

- [ ] **Step 2: 실패 확인** — `flutter test test/discovery/candidate_list_test.dart test/add_project_screen_test.dart` → FAIL
- [ ] **Step 3: 구현**
- [ ] **Step 4: 통과 확인** — `cd project && flutter test` 전체 PASS
- [ ] **Step 5: 커밋** — `feat(project): 프로젝트 추가 화면 후보 목록과 등록 뒤 개발 홈 이동 (FR-22·23)`

---

### Task 10: 설정 탭 "프로젝트 구조" 패널과 `register()` 연결

**Files:**
- Create: `project/lib/src/discovery/widgets/structure_panel.dart`
- Modify: `project/lib/src/screens/settings_tab.dart` — 맨 위 패널 자리에 `StructurePanel` 한 줄 끼우기(생성자에 선택 인자 추가)
- Modify: `project/lib/project.dart` — `provide<ProjectDiscovery>`, `provide<ProjectAnalyzer>`, `provide<ProjectAnalysisStore>`(앱 데이터 `project-analysis.json`), `provide<ProjectSetupPanels>`, 추가 화면에 discovery·roots(`[homeFolder()]`, null이면 빈 목록)·setup 전달. `SetupController`는 앱 하나에 하나(`Expando`, 카탈로그 `_layout`과 같은 방식). `AiProjectAnalyzer`는 위젯을 그릴 때 `_tryRead`.
- Test: `project/test/discovery/structure_panel_test.dart`, `project/test/project_register_test.dart`(없으면 생성)

**Interfaces:**
- Consumes: Task 5·7·8
- Produces: `StructurePanel({required Project project, required ProjectAnalysisStore store, required SetupController controller, AiProjectAnalyzer? ai})` — 스펙 3장 ⑤ 배치: 분석 시각·출처, 구성(부분마다 역할 글자 `프론트엔드`/`백엔드`/`앱`/`기타`·폴더·스택·근거), DB, 외부 연결, API(최대 20줄 + `외 n개`), API 0개면 `API 목록은 [AI로 더 파악하기]로 찾을 수 있어요`, 버튼 `[다시 분석]`·`[AI로 더 파악하기]`(ai 있을 때). 분석이 없으면 `아직 분석하지 않았어요` + `[분석하기]`.

- [ ] **Step 1: 실패하는 테스트** — `구성·DB·외부 연결·API 와 근거 파일을 보인다`, `API 가 없으면 안내 문구`, `[다시 분석] 은 analyze 를 부른다`, `register 는 ProjectDiscovery·ProjectAnalyzer·ProjectAnalysisStore·ProjectSetupPanels 를 provide 한다`.
- [ ] **Step 2~4:** 실패 확인 → 구현 → 통과(`cd project && flutter test`, `flutter analyze`)
- [ ] **Step 5: 커밋** — `feat(project): 설정 탭 프로젝트 구조 패널과 등록 분석 연결`

---

### Task 11: 카드·대시보드에 끼우기, 데모 모드

**Files:**
- Modify: `catalog/lib/src/catalog_screen.dart` — 생성자에 `ProjectSetupPanels? setup`. `_card`에서 `!hasServices && issues == 0 && setup?.setup != null`이면 `'실행 방법 없음'` 칩·`'실행 항목이 아직 없어요'` 줄 대신 `setup.setup!(context, p)`. (D 코드 → PR에서 D 승인)
- Modify: `catalog/lib/catalog.dart` — `/home` 라우트에 `setup: _tryRead<ProjectSetupPanels>(app)`
- Modify: `runner/lib/src/screens/dashboard_screen.dart` — 생성자에 `ProjectSetupPanels setupPanels = const ProjectSetupPanels()`. `_services.isEmpty`이고 `setupPanels.setup != null`이면 요약 문장 자리 아래에 그 위젯, 문장은 `'실행 방법을 아직 못 찾았어요.'`로. 머리 스택 줄(317행 근처) 옆에 `setupPanels.headline?.call(context, project)`
- Modify: `runner/lib/runner.dart` — `_tryRead<ProjectSetupPanels>(app) ?? const ProjectSetupPanels()` 전달(69행의 `ProjectPanels`와 같은 방식)
- Modify: `app/lib/main.dart` — `_registerDemo`에 가짜 분석기·저장소·찾기 등록(실제 폴더를 훑지 않게)
- Test: `catalog/test/catalog_screen_test.dart`, `runner/test/screens_test.dart`에 케이스 추가

**Interfaces:**
- Consumes: `ProjectSetupPanels`(Task 1)

- [ ] **Step 1: 실패하는 테스트**

```dart
// catalog
testWidgets('실행 항목이 없고 setup 자리가 있으면 그 위젯을 보이고 "실행 방법 없음" 칩은 없다', ...);
testWidgets('setup 자리가 없으면 지금처럼 "실행 방법 없음"', ...);
// runner
testWidgets('실행 항목이 없으면 "실행 방법을 아직 못 찾았어요." 와 setup 위젯', ...);
testWidgets('머리에 headline 위젯이 보인다', ...);
```

- [ ] **Step 2~4:** 실패 확인 → 구현 → 통과(`cd catalog && flutter test`, `cd runner && flutter test`, `cd app && flutter test`)
- [ ] **Step 5: 커밋** — `feat: 개발 홈 카드·대시보드에 등록 분석 상태와 구조 요약 끼우기`

---

### Task 12: 전체 확인

- [ ] **Step 1:** `.github/scripts/check-imports.sh` → 통과
- [ ] **Step 2:** `core`·`project`·`catalog`·`runner`·`app`에서 `flutter analyze` 문제 0, `flutter test` 전부 PASS (test-runner 에이전트로)
- [ ] **Step 3: 실제 앱 확인(macOS)** — `cd app && flutter run -d macos`. 임시로 `~/popoling-at38/`에 AT-38 샘플 폴더를 만들고: 추가 화면에 후보로 보이는지(AT-37) → 등록 → 개발 홈 카드 `분석 중…` → `실행 방법 확인 필요` → 확인 → `popoling.yaml` 생성, `git status` 깨끗 → 프로젝트 화면 머리 요약·설정 탭 구조 패널(AT-38). 결과를 사용자에게 보고(화면 확인을 못 했으면 못 했다고).
- [ ] **Step 4:** `docs/내_역할.md` v1.5 체크박스 갱신(git에 안 올라가는 파일). 샘플 폴더 삭제는 사용자에게 맡긴다.

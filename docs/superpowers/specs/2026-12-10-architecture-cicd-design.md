# 구조 탭에 CI/CD 보여 주기 설계

- 날짜: 2026-12-10
- 상태: 진행(12/10 수연 승인, 시스템 아키텍처 담당). 기획서 FR-23·FR-24에 반영했다.
- 관련: 기획서 FR-23(등록 분석), FR-24(시스템 아키텍처 탭), FR-20(Git 탭 CI), AI-01
- 이번 범위: ① CI/CD 목록 ② 부분(프론트엔드·백엔드 폴더)과 잇기 ③ 배포 대상. 워크플로별 마지막 실행 결과는 [§9](#9-정한-것과-남은-것)으로 남긴다.

## 1. 왜 필요한가

구조 탭은 "내 컴퓨터에서 어떻게 실행하나"(실행 항목·DB·외부 연결)만 보여 준다. 졸업 프로젝트처럼 GitHub Actions로 테스트하고 서버에 배포하는 프로젝트는, 정작 "어디서 테스트하고 어디로 배포되나"가 구조도에 없다.

예: `habit_monster`에는 `.github/workflows/`에 워크플로가 3개 있다.

| 파일 | 하는 일 | 실행 조건 | 다루는 폴더 |
| --- | --- | --- | --- |
| `ci-backend.yml` (CI Backend) | 서버 테스트 | PR·push, `backend/server/**`가 바뀔 때 | `backend/server` |
| `ci-frontend.yml` (CI Frontend) | 앱 검사·테스트 | PR·push, `frontend/**`가 바뀔 때 | `frontend` |
| `cd-backend.yml` (CD Backend) | 서버 jar를 AWS EC2에 배포 | 수동 실행만 | `backend/server` |

지금 구조 탭에는 이 중 아무것도 안 나온다. 배포를 SSH로 하고 AWS SDK를 쓰지 않아서, 외부 연결 규칙(SDK 의존성·`.env.example` 이름)으로도 AWS가 잡히지 않는다. 새로 합류한 팀원이 이 프로젝트가 어디로 배포되는지 알려면 워크플로 파일을 직접 열어 읽어야 한다.

## 2. 목표 / 비목표 / 실패 조건

**목표**
- 등록 분석(FR-23)이 워크플로 파일을 읽어 CI/CD 목록을 만든다. 워크플로마다 이름, 종류(`CI`·`배포`), 실행 조건, 근거(파일·줄)를 붙인다.
- 워크플로가 다루는 폴더가 분석이 찾은 부분과 같으면 그 부분에 잇는다.
- 배포 워크플로는 배포 대상(AWS EC2·Vercel 등)을 **근거가 확실할 때만** 적는다.
- 구조 탭과 설정 탭 '프로젝트 구조'에 보여 준다.

**비목표**
- CI를 실행하거나 다시 돌리기. 워크플로 파일 고치기.
- GitHub에 묻기(인터넷). 이번 범위는 내 컴퓨터의 파일만 읽는다.
- GitHub Actions 말고 다른 CI(GitLab CI·Jenkins 등). 읽지도 알리지도 않는다(§9의 1번).
- 워크플로 안의 모든 배포 방식 알아보기. 정해 둔 단서만 본다.

**실패 조건(동작해도 실패로 본다)**
- 시크릿 값이나 `.env` 값이 화면·로그·Gemini로 나간다. 워크플로에는 `${{ secrets.X }}`처럼 이름만 있지만, 이름도 보여 줄 필요가 없어 보여 주지 않는다.
- 근거 없이 배포 대상을 단정한다. 예: 워크플로 이름에 `deploy`만 있는데 "AWS"라고 적기.
- 분석이 눈에 띄게 느려지거나, 워크플로 파일이 깨져 있다고 분석 전체가 실패한다.

## 3. 사용자가 보는 것

**① 구조 탭: 구조도 아래 `CI/CD` 줄**

구조도(프론트엔드 → 백엔드 → DB·외부 연결 세 줄)는 그대로 두고, 그 아래에 워크플로를 한 줄에 하나씩 둔다.

```
CI/CD · GitHub Actions 3개
  CI    CI Backend     PR·push 때    backend/server      ci-backend.yml
  CI    CI Frontend    PR·push 때    frontend            ci-frontend.yml
  배포  CD Backend     수동 실행     backend/server → AWS EC2 (SSH)    cd-backend.yml
```

- 종류는 색과 글자를 함께 쓴다(`CI`·`배포`). 색만으로 구분하지 않는다.
- 줄을 누르면 근거(파일·줄)를 보여 준다. 다른 상자의 근거 보기와 같다.
- 워크플로가 없으면 이 줄 자체를 두지 않는다. "없음"을 크게 보여 주지 않는다.

**② 부분 상자에 작은 표시**

워크플로가 다루는 부분 상자에 `CI`·`배포` 작은 표시를 단다. 예: `backend/server` 상자에 `CI · 배포`. 상자를 누르면 근거 창에 `CI/CD: CI Backend, CD Backend`처럼 그 폴더를 다루는 워크플로 이름이 나온다.

**③ 배포 대상: 상자와 점선 화살표**

배포 대상은 DB·외부 연결 줄(오른쪽)에 상자로 둔다. 예: `AWS EC2` 상자, 위치 `클라우드`, 근거 `cd-backend.yml 7줄 aws ec2 ...`.

- 배포 워크플로가 이은 부분 상자 → 배포 대상 상자로 **점선** 화살표를 긋고 `배포` 라벨을 단다. 실행할 때 부르는 연결(실선)과 구분하려고 점선이다.
- 배포 워크플로가 어느 부분에도 이어지지 않으면(저장소 전체) 상자만 두고 화살표는 긋지 않는다.
- 같은 대상이 외부 연결(FR-23, SDK·`.env.example`)로도 찾혔으면 상자를 하나로 합치고 근거를 모은다(예: `AWS`).
- ①의 줄에도 `→ AWS EC2 (SSH)`를 함께 적는다.

**④ 설정 탭 '프로젝트 구조'**

구성·DB·외부 연결·API 아래에 `CI/CD` 항목을 더해 ①과 같은 목록을 보여 준다. 워크플로가 없으면(12/10 이전에 저장한 분석도) 줄을 두지 않는다.

**⑤ 머리줄**

구조 탭 머리줄에는 분석 날짜만 둔다. 화살표 수와 "화살표는 근거가 확실한 곳만 그려요" 같은 안내 문장은 뺐다(12/10).

## 4. 찾는 방법(규칙)

모두 내 컴퓨터에서 파일을 읽기만 한다. 등록 분석의 다른 규칙과 같다.

**4-1. 워크플로 파일**
- 프로젝트 폴더 맨 위의 `.github/workflows/*.yml`·`*.yaml`만 읽는다. GitHub도 이 위치만 쓴다.
- 파일 수·크기 상한: 30개, 파일당 200KB(§9의 3번). 넘는 파일 수는 이름순 앞에서부터만, 넘는 크기의 파일은 건너뛴다.
- YAML로 읽지 못한 파일은 그 파일만 건너뛰고 "읽지 못한 워크플로 1개"로 남긴다.
- 다른 CI 파일(`.gitlab-ci.yml`, `Jenkinsfile` 등)은 읽지 않는다.

**4-2. 이름·실행 조건**
- 이름: `name:`이 있으면 그것, 없으면 파일 이름.
- 실행 조건(`on:`)을 사람 말로 바꾼다. `pull_request` → `PR 때`, `push` → `push 때`, `workflow_dispatch`만 있으면 → `수동 실행`, `schedule` → `정해진 시간마다`, `release` → `릴리스 때`. `on: push`(글자)·`on: [push, pull_request]`(목록)·맵 세 모양을 모두 읽는다.

**4-3. 종류: CI 와 배포**

아래 중 하나라도 있으면 `배포`, 아니면 `CI`로 본다.
- job에 `environment:`가 있다(GitHub의 배포 환경 기능).
- 4-5의 배포 대상 단서가 하나라도 있다.
- 워크플로나 job 이름에 `deploy`·`release`·`배포`가 들어 있고, `workflow_dispatch`나 `push`(태그·특정 브랜치) 조건이다.

이름만으로 정한 경우는 근거에 "이름으로 짐작"을 적는다.

**4-4. 부분과 잇기**

아래 근거가 분석이 찾은 부분 폴더(`ProjectPart.path`)와 같거나 그 안이면 잇는다.
- `defaults.run.working-directory` 또는 step의 `working-directory:`
- `on.push.paths`·`on.pull_request.paths`의 앞부분(예: `backend/server/**` → `backend/server`)

근거가 없으면 잇지 않고 "저장소 전체"로 둔다. 짐작하지 않는다(FR-24 "근거가 확실할 때만").

**4-5. 배포 대상**

정해 둔 단서만 본다. 처음 목록(초안):

| 대상 | 단서 |
| --- | --- |
| AWS | `uses: aws-actions/*`, 명령에 `aws ec2`·`aws s3`·`aws ecs`·`aws lambda`. `ec2`가 있으면 `AWS EC2` |
| 서버(SSH) | 명령에 `ssh`·`scp`·`rsync`, 또는 `uses: appleboy/ssh-action`. 같은 워크플로에 AWS 단서가 있으면 `AWS EC2 (SSH)`로 합친다 |
| Vercel | `uses: amondnet/vercel-action`, 명령에 `vercel deploy`·`vercel --prod` |
| Firebase | `uses: FirebaseExtended/action-hosting-deploy`, 명령에 `firebase deploy` |
| Netlify | `uses: nwtgck/actions-netlify`, 명령에 `netlify deploy` |
| Google Cloud | `uses: google-github-actions/deploy-*`, 명령에 `gcloud run deploy`·`gcloud app deploy` |
| Azure | `uses: azure/webapps-deploy` 등 `azure/*` 배포 액션 |
| Fly.io | 명령에 `flyctl deploy` |
| 컨테이너 레지스트리 | `uses: docker/build-push-action`이고 `push: true`, 명령에 `docker push` |

- 근거에는 파일과 줄 번호, 찾은 단서(예: `aws ec2 authorize-security-group-ingress`)를 적는다.
- 주소(`HEALTH_URL: https://api.habitmonster.me/...`)는 보여 주지 않는다(§9의 4번).
- `${{ secrets.* }}`·`${{ vars.* }}`는 이름도 값도 쓰지 않는다.

`habit_monster`에 대입하면: `cd-backend.yml`은 job에 `environment: production`, 명령에 `aws ec2 ...`와 `scp`가 있어서 `배포 → AWS EC2 (SSH)`. working-directory가 `backend/server`라서 `backend/server`에 잇는다.

## 5. 저장할 모양(`core/` 추가만)

`ProjectAnalysis`(FR-23 분석 결과)에 칸을 **더하기만** 한다. 기존 칸은 그대로다.

```dart
/// 워크플로 하나(GitHub Actions). 등록 분석이 찾는다.
class Pipeline {
  final String name;            // CI Backend
  final String file;            // .github/workflows/ci-backend.yml
  final PipelineKind kind;      // ci | deploy
  final List<String> triggers;  // ['PR 때', 'push 때']
  final List<String> partPaths; // ['backend/server'], 비면 저장소 전체
  final List<FoundThing> targets; // 배포 대상(이름 + 근거). CI 면 빈 목록
  final List<Evidence> evidence;
}

// ProjectAnalysis 에 추가
final List<Pipeline> pipelines;   // 없으면 빈 목록
```

- `project-analysis.json`의 예전 기록에는 이 칸이 없다. 빈 목록으로 읽고, [다시 분석]을 누르면 채워진다. 형식이 바뀌었다고 예전 기록을 버리지 않는다.
- 이름은 바뀔 수 있다. 계약 리뷰에서 정한다.

## 6. AI-01 과의 관계

AI-01([AI로 더 파악하기])에는 워크플로 파일을 보내지 않는다(§9의 5번). 배포 대상은 규칙 단서 표로만 찾고, 못 찾으면 상자 없이 `CI/CD` 줄에 종류만 보인다. 나중에 보내게 되면 지금처럼 확인 창을 거치고, `${{ secrets.* }}` 줄과 비밀값처럼 보이는 줄은 가린다.

## 7. 바뀌는 곳과 담당

| 곳 | 바뀌는 것 | 담당·승인 |
| --- | --- | --- |
| `core/lib/models/project_analysis.dart` | `Pipeline`, `pipelines` 칸 추가 | D 작성, `core/` 추가라 PR 1명 승인 |
| `project/lib/src/discovery/rules/` | 새 규칙 `pipeline_rule.dart`(4장) | D |
| `catalog/lib/src/architecture/` | 구조도 아래 `CI/CD` 줄, 부분 상자 표시 | D |
| `project/lib/src/discovery/widgets/structure_panel.dart`(설정 탭 '프로젝트 구조') | `CI/CD` 항목 | D |
| 기획서 FR-23·FR-24 | 승인되면 한두 문장 추가 | 팀 |

새 패키지는 없다. YAML은 이미 쓰는 `yaml` 패키지로 읽는다.

## 8. 테스트

- 규칙: `habit_monster`와 같은 모양의 워크플로 3개 → CI 2개(각각 `backend/server`·`frontend`), 배포 1개(`AWS EC2 (SSH)`, 수동 실행).
- `on:` 세 모양(글자·목록·맵), `name:` 없음, `paths:`만 있음, working-directory만 있음, 둘 다 없음(저장소 전체).
- 배포 단서 표의 줄마다 하나씩. 이름에만 `deploy`가 있는 경우는 "이름으로 짐작" 근거가 붙는지.
- 깨진 YAML 하나가 섞여도 나머지는 읽고, 분석 전체는 실패하지 않는다.
- `${{ secrets.EC2_SSH_KEY }}` 같은 줄의 이름·값이 결과 어디에도 들어가지 않는다.
- 예전 `project-analysis.json`(칸 없음)을 읽으면 빈 목록이고 다른 칸은 그대로다.
- 구조 탭: 워크플로가 없으면 `CI/CD` 줄이 없다. 있으면 종류가 글자로도 보이고, 좁은 창에서도 넘치지 않는다.
- 구조 탭: 배포 대상 상자가 DB·외부 연결 줄에 있고, 이어진 부분에서 점선 `배포` 화살표가 간다. 부분에 안 이어진 배포는 상자만 있다. 외부 연결로도 찾은 같은 대상은 상자가 하나다.

## 9. 정한 것과 남은 것

12/10 진행하면서 아래처럼 정했다. 바꾸려면 이 표와 기획서를 함께 고친다.

| 번호 | 정한 것 | 이유 |
| --- | --- | --- |
| 1 | GitLab CI·Jenkins 등은 넣지 않는다(알리지도 않음) | GitHub Actions 말고는 쓰는 프로젝트를 아직 못 봤다 |
| 2 | 배포 대상은 DB·외부 연결 줄에 상자로, 부분 → 대상은 `배포` 점선 화살표. FR-24 화살표 규칙에 "배포 워크플로의 working-directory·paths 근거"를 더한다 | 어디로 배포되는지 그림에서 바로 보이게. 근거는 워크플로 파일이라 "근거가 확실할 때만" 원칙은 지킨다 |
| 3 | 워크플로 30개, 파일당 200KB까지 | 보통 프로젝트는 10개 안쪽. 분석이 느려지지 않게 |
| 4 | 배포 주소는 보여 주지 않는다 | 화면에 꼭 필요하지 않고, 근거 파일·줄로 찾아갈 수 있다 |
| 5 | AI-01에 워크플로 파일을 보내지 않는다 | 보낼 파일 고르기(C의 `ProjectScan`)를 바꿔야 하고, 규칙 단서 표로 먼저 충분한지 본다 |
| 8 | `project/` 쪽(규칙·설정 탭 구조 패널)도 D가 한다 | 시스템 아키텍처는 D 담당이다 |

**남은 것**
- 6. **워크플로별 마지막 실행 결과.** GitHub 연동했을 때 `CI Backend · 통과(2시간 전)`처럼 보여 줄지. 지금 Git 탭 CI 계약(`GitHubCi`, A)은 PR 단위 결과만 주므로, 워크플로별 최근 실행을 묻는 계약을 A가 더해야 한다.
- 7. **MVP 일정.** 기획서 FR-24(필수)에 넣었다. 6주차 일정에 맞는지는 팀과 확인한다.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/models.dart';
import 'package:popoling_project/src/discovery/rules/folder_reader.dart';
import 'package:popoling_project/src/discovery/rules/parts_rule.dart';
import 'package:popoling_project/src/discovery/rules/pipeline_rule.dart';

import 'helpers.dart';

/// habit_monster 와 같은 모양: 서버(backend/server)·앱(frontend), 워크플로 CI 2개·배포 1개.
const _habit = {
  'backend/server/build.gradle': "plugins { id 'org.springframework.boot' version '3.2.0' }\n",
  'backend/server/gradlew': '#!/bin/sh\n',
  'frontend/package.json': '{"name":"web","scripts":{"dev":"vite"},"dependencies":{"react":"18"}}',
  '.github/workflows/ci-backend.yml': '''
name: CI Backend
on:
  pull_request:
  push:
    branches: [main]
    paths:
      - 'backend/server/**'
      - 'docs/db/**'
jobs:
  test:
    runs-on: ubuntu-latest
    defaults:
      run:
        working-directory: backend/server
    steps:
      - uses: actions/checkout@v4
      - run: ./gradlew test
''',
  '.github/workflows/ci-frontend.yml': '''
name: CI Frontend
on:
  pull_request:
  push:
    paths:
      - 'frontend/**'
jobs:
  check:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: npm test
''',
  '.github/workflows/cd-backend.yml': r'''
name: CD Backend
on:
  workflow_dispatch:
jobs:
  deploy:
    runs-on: ubuntu-latest
    environment: production
    env:
      HEALTH_URL: https://api.example.me/api/v1/status
    steps:
      - uses: actions/checkout@v4
      - run: ./gradlew bootJar
        working-directory: backend/server
      - env:
          SG_ID: ${{ vars.EC2_SECURITY_GROUP_ID }}
        run: aws ec2 authorize-security-group-ingress --group-id "$SG_ID"
      - env:
          EC2_SSH_KEY: ${{ secrets.EC2_SSH_KEY }}
        run: |
          printf '%s\n' "$EC2_SSH_KEY" > ~/.ssh/deploy_key
          scp -i ~/.ssh/deploy_key backend/server/deploy.jar "$EC2_USER@$EC2_HOST:~/app.jar"
''',
};

void main() {
  late Directory dir;
  late FolderReader r;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('popoling_pipeline');
    r = FolderReader(dir.path);
  });
  tearDown(() => dir.delete(recursive: true));

  Future<List<Pipeline>> find(Map<String, String> files) async {
    await writeFiles(dir, files);
    return findPipelines(r, await findParts(r));
  }

  Future<Pipeline> one(String workflow, {Map<String, String> more = const {}}) async =>
      (await find({...more, '.github/workflows/w.yml': workflow})).single;

  test('habit_monster 모양: CI 2개는 각 폴더에, 배포 1개는 backend/server → AWS EC2 (SSH)', () async {
    final ps = await find(_habit);
    final byName = {for (final p in ps) p.name: p};
    expect(byName.keys, unorderedEquals(['CI Backend', 'CI Frontend', 'CD Backend']));

    final be = byName['CI Backend']!;
    expect(be.kind, PipelineKind.ci);
    expect(be.triggers, ['PR 때', 'push 때']);
    expect(be.partPaths, ['backend/server'], reason: 'working-directory 가 먼저. paths 의 docs/db 는 부분이 아니다');
    expect(be.file, '.github/workflows/ci-backend.yml');

    final fe = byName['CI Frontend']!;
    expect(fe.partPaths, ['frontend'], reason: 'working-directory 가 없으면 paths 필터로 잇는다');

    final cd = byName['CD Backend']!;
    expect(cd.kind, PipelineKind.deploy);
    expect(cd.triggers, ['수동 실행']);
    expect(cd.partPaths, ['backend/server']);
    expect(cd.targets.map((t) => t.name), ['AWS EC2 (SSH)']);
    expect(cd.targets.single.evidence.map((e) => e.detail), ['16줄 aws ec2', '21줄 scp -i'], reason: '근거는 실제 명령 줄. printf 줄의 ~/.ssh 는 단서가 아니다');
    expect(cd.evidence.map((e) => e.detail), contains('13줄 working-directory: backend/server'));
    expect(cd.evidence.map((e) => e.detail), contains('7줄 environment: production'));
  });

  test('시크릿·변수 이름과 배포 주소는 결과 어디에도 남지 않는다', () async {
    final ps = await find(_habit);
    final all = ps.map((p) => p.toMap().toString()).join();
    for (final word in ['EC2_SSH_KEY', 'EC2_SECURITY_GROUP_ID', 'secrets.', 'vars.', 'api.example.me', 'HEALTH_URL', 'EC2_HOST']) {
      expect(all, isNot(contains(word)), reason: word);
    }
  });

  test('on: 는 글자·목록·맵 세 모양을 읽고, 없는 이벤트 이름은 버린다', () async {
    expect((await one('on: push\njobs: {}\n')).triggers, ['push 때']);
    await dir.delete(recursive: true);
    dir = await Directory.systemTemp.createTemp('popoling_pipeline');
    r = FolderReader(dir.path);
    expect((await one('on: [push, pull_request, repository_dispatch]\njobs: {}\n')).triggers, ['push 때', 'PR 때']);
    await dir.delete(recursive: true);
    dir = await Directory.systemTemp.createTemp('popoling_pipeline');
    r = FolderReader(dir.path);
    expect((await one('on:\n  schedule:\n    - cron: "0 0 * * *"\n  release:\njobs: {}\n')).triggers, ['정해진 시간마다', '릴리스 때']);
  });

  test('name: 이 없으면 파일 이름, 이은 근거가 없으면 저장소 전체(빈 목록)', () async {
    final p = await one('on: push\njobs:\n  a:\n    steps:\n      - run: echo hi\n', more: const {'frontend/package.json': '{"dependencies":{"react":"18"}}'});
    expect(p.name, 'w.yml');
    expect(p.partPaths, isEmpty);
    expect(p.kind, PipelineKind.ci);
  });

  test('working-directory 가 부분 폴더 안쪽이어도 그 부분에 잇는다, ./ 와 끝 / 는 무시한다', () async {
    final p = await one('on: push\njobs:\n  a:\n    steps:\n      - run: npm test\n        working-directory: ./frontend/src/\n',
        more: const {'frontend/package.json': '{"dependencies":{"react":"18"}}'});
    expect(p.partPaths, ['frontend']);
  });

  test('배포 단서 표: 줄마다 대상 이름이 맞다', () async {
    const cases = {
      '- run: npx vercel deploy --prod': 'Vercel',
      '- run: firebase deploy --only hosting': 'Firebase',
      '- run: netlify deploy --prod': 'Netlify',
      '- run: gcloud run deploy api': 'Google Cloud',
      '- uses: azure/webapps-deploy@v3': 'Azure',
      '- run: flyctl deploy': 'Fly.io',
      '- run: docker push ghcr.io/me/app': '컨테이너 레지스트리',
      '- uses: aws-actions/configure-aws-credentials@v4': 'AWS',
      '- uses: appleboy/ssh-action@v1': 'SSH 서버',
      '- run: aws ec2 describe-instances': 'AWS EC2',
    };
    for (final MapEntry(key: step, value: target) in cases.entries) {
      await dir.delete(recursive: true);
      dir = await Directory.systemTemp.createTemp('popoling_pipeline');
      r = FolderReader(dir.path);
      final p = await one('on: push\njobs:\n  a:\n    steps:\n      $step\n');
      expect(p.targets.map((t) => t.name), [target], reason: step);
      expect(p.kind, PipelineKind.deploy, reason: step);
    }
  });

  test('docker/build-push-action 은 push: true 일 때만 배포', () async {
    final p = await one('on: push\njobs:\n  a:\n    steps:\n      - uses: docker/build-push-action@v5\n        with:\n          push: false\n');
    expect(p.targets, isEmpty);
    expect(p.kind, PipelineKind.ci);
  });

  test('이름에만 deploy 가 있으면 배포로 보고 "이름으로 짐작" 근거를 단다, PR 때만이면 CI', () async {
    final p = await one('name: Deploy site\non: workflow_dispatch\njobs:\n  a:\n    steps:\n      - run: ./build.sh\n');
    expect(p.kind, PipelineKind.deploy);
    expect(p.targets, isEmpty, reason: '대상은 단서가 있을 때만');
    expect(p.evidence.map((e) => e.detail), contains('이름으로 짐작'));

    await dir.delete(recursive: true);
    dir = await Directory.systemTemp.createTemp('popoling_pipeline');
    r = FolderReader(dir.path);
    expect((await one('name: Deploy preview check\non: pull_request\njobs: {}\n')).kind, PipelineKind.ci);
  });

  test('aws-actions 와 aws ec2 가 함께 있으면 AWS EC2 하나로 합친다, 같은 근거는 한 번만', () async {
    final p = await one('on: push\njobs:\n  a:\n    steps:\n      - uses: aws-actions/configure-aws-credentials@v4\n      - run: aws ec2 start-instances\n      - run: aws ec2 start-instances\n');
    expect(p.targets.map((t) => t.name), ['AWS EC2']);
    expect(p.targets.single.evidence.map((e) => e.detail), ['5줄 aws-actions/configure-aws-credentials', '6줄 aws ec2']);
  });

  test('ssh 라는 글자가 낀 낱말(ssh-keygen, sshd)은 단서가 아니다', () async {
    final p = await one('on: push\njobs:\n  a:\n    steps:\n      - run: ssh-keygen -y -f key\n');
    expect(p.targets, isEmpty);
  });

  test('깨진 워크플로 하나는 건너뛰고 나머지는 읽는다, yml·yaml 만 본다', () async {
    final ps = await find({
      '.github/workflows/bad.yml': 'on: [push\n  : :',
      '.github/workflows/good.yaml': 'name: Good\non: push\njobs: {}\n',
      '.github/workflows/README.md': '# 설명',
    });
    expect(ps.map((p) => p.name), ['Good']);
  });

  test('워크플로 폴더가 없거나 다른 CI 파일만 있으면 빈 목록', () async {
    expect(await find({'.gitlab-ci.yml': 'test:\n  script: echo\n', 'Jenkinsfile': 'pipeline {}'}), isEmpty);
  });

  test('워크플로는 30개까지만 읽는다', () async {
    final ps = await find({for (var i = 0; i < 35; i++) '.github/workflows/w${i.toString().padLeft(2, '0')}.yml': 'on: push\njobs: {}\n'});
    expect(ps, hasLength(maxWorkflowFiles));
  });
}

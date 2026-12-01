import 'package:flutter_test/flutter_test.dart';
import 'package:popoling_core/contracts.dart';
import 'package:popoling_core/fakes.dart';

/// Compose 이미지 빌드 계약(#179, 기획서 v1.8 FR-08·§8): 빌드 필요 여부·다시 빌드·빌드/받기 실패.
void main() {
  const projectId = 'my-team-project';
  final db = SampleProjects.myTeamProject.config!.services.whereType<ComposeService>().single;

  test('가짜 needsBuild 는 지정한 항목만 true, 다시 빌드하면 false', () async {
    final launcher = FakeItemLauncher(FakeProjectRepository.withSamples(), needsBuild: {'db'});
    expect(await launcher.needsBuild(projectId, db), isTrue);
    expect(await launcher.rebuildAndStart(projectId, db), isA<ComposeStatus>());
    expect(await launcher.needsBuild(projectId, db), isFalse);
    expect((await launcher.status(projectId, db) as ComposeStatus).containers, isNotEmpty);
  });

  test('가짜 needsBuild 는 Docker 가 꺼져 있으면 DockerNotRunningException', () async {
    final launcher = FakeItemLauncher(FakeProjectRepository.withSamples(), dockerRunning: false);
    await expectLater(launcher.needsBuild(projectId, db), throwsA(isA<DockerNotRunningException>()));
    await expectLater(launcher.rebuildAndStart(projectId, db), throwsA(isA<DockerNotRunningException>()));
  });

  test('가짜 needsBuild 는 없는 프로젝트면 ProjectNotFoundException', () async {
    final launcher = FakeItemLauncher(FakeProjectRepository.withSamples());
    await expectLater(launcher.needsBuild('no-such-project', db), throwsA(isA<ProjectNotFoundException>()));
  });

  test('ImageBuildException 은 ComposeCommandException 으로도 잡히고 오류 줄을 담는다', () {
    final e = ImageBuildException(exitCode: 1, errorLines: const ['ERROR [backend 4/6] RUN gradle build']);
    expect(e, isA<ComposeCommandException>());
    expect(e.message, '이미지를 만들지 못했어요 (종료 코드 1).');
    expect(e.errorLines, ['ERROR [backend 4/6] RUN gradle build']);
    expect(ImageBuildFailed(evidence: e.errorLines).state, ItemState.startFailed);
  });

  test('ImagePullException 은 ComposeCommandException 으로도 잡힌다', () {
    final e = ImagePullException(exitCode: 1, output: 'pull access denied');
    expect(e, isA<ComposeCommandException>());
    expect(e.message, '이미지를 받지 못했어요 (종료 코드 1).');
    expect(const ImagePullFailed().state, ItemState.startFailed);
  });

  test('기존 ComposeCommandException 문구는 그대로', () {
    expect(ComposeCommandException(action: '시작하지', exitCode: 2).message, 'Compose 를 시작하지 못했어요 (종료 코드 2).');
  });
}

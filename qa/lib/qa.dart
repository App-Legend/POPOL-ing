/// 기본 QA(C). `app/` 은 [register] 하나만 부른다.
/// `import 'package:popoling_qa/qa.dart' as qa;`
library;

import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:popoling_core/contracts.dart';

import 'src/qa_history_store.dart';
import 'src/system_qa_runner.dart';

export 'src/system_qa_runner.dart' show SystemQaRunner;

/// 진짜 [QaRunner] 를 앱에 등록한다. 이력은 앱 데이터 폴더의 `qa-history.json` 에 남는다.
void register(AppRegistry app) {
  app.provide<QaRunner>(SystemQaRunner(
    // 쓸 때 꺼낸다. register 순서와 상관없이 진짜 프로젝트 저장소·확인 기능을 쓰게.
    projects: app.read<ProjectRepository>,
    http: app.read<HttpProbe>,
    ports: app.read<PortProbe>,
    store: QaHistoryStore(
      () async => File('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}qa-history.json'),
    ),
  ));
}

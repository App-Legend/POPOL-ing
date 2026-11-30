import 'dart:io';

/// 임시 폴더에 `상대 경로 → 내용` 파일들을 쓴다.
Future<void> writeFiles(Directory root, Map<String, String> files) async {
  for (final MapEntry(key: path, value: text) in files.entries) {
    final f = File('${root.path}/$path');
    await f.parent.create(recursive: true);
    await f.writeAsString(text);
  }
}

/// AT-38 샘플: frontend(React·Vite)·backend(Spring·gradlew·aws-sdk·openapi 3개)·compose(mysql).
const at38Files = {
  'frontend/package.json': '{"name":"web","scripts":{"dev":"vite"},"dependencies":{"react":"18"},"devDependencies":{"vite":"5"}}',
  'backend/build.gradle': "plugins { id 'org.springframework.boot' version '3.2.0' }\n"
      "dependencies {\n  implementation 'org.springframework.boot:spring-boot-starter-web'\n  implementation 'software.amazon.awssdk:s3:2.20.0'\n}\n",
  'backend/gradlew': '#!/bin/sh\n',
  'backend/src/main/resources/openapi.yaml': 'openapi: 3.0.0\npaths:\n  /api/users:\n    get: {}\n    post: {}\n  /api/orders:\n    get: {}\n',
  'docker-compose.yml': 'services:\n  db:\n    image: mysql:8\n',
};

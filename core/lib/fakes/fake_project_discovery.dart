import '../contracts/project_discovery.dart';
import '../models/discovered_project.dart';

/// [ProjectDiscovery] 의 가짜. 폴더를 읽지 않고 [found] 를 차례로 내보낸다.
class FakeProjectDiscovery implements ProjectDiscovery {
  const FakeProjectDiscovery([this.found = const []]);

  final List<DiscoveredProject> found;

  @override
  Stream<DiscoveredProject> discover(List<String> roots) => Stream.fromIterable(found);
}

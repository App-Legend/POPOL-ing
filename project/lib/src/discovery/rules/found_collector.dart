import 'package:popoling_core/models.dart';

/// 이름별로 근거를 모은다. 처음 나온 순서를 지키고 같은 근거는 한 번만.
class FoundCollector {
  final _byName = <String, List<Evidence>>{};

  void add(String name, Evidence e) {
    final list = _byName.putIfAbsent(name, () => []);
    if (!list.any((x) => x.toString() == e.toString())) list.add(e);
  }

  bool get isEmpty => _byName.isEmpty;
  Iterable<String> get names => _byName.keys;
  List<Evidence> operator [](String name) => _byName[name] ?? const [];

  List<FoundThing> toList() => [for (final MapEntry(:key, :value) in _byName.entries) FoundThing(name: key, evidence: List.unmodifiable(value))];
}

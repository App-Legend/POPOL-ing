import 'package:material_ui/material_ui.dart';
import 'package:popoling_core/models.dart';
import 'package:popoling_core/ui.dart';

import 'architecture.dart';

/// 워크플로 종류 표시(`CI`·`배포`). 색만으로 구분하지 않게 글자를 함께 쓴다.
class PipelineBadge extends StatelessWidget {
  const PipelineBadge(this.label, {super.key});
  final String label;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = label == deployBadge ? C.remote : C.idle;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
      child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: fg)),
    );
  }
}

/// 구조도 아래 `CI/CD` 목록(FR-24). 워크플로마다 한 줄, 누르면 근거(파일·줄)를 보여 준다.
class PipelineList extends StatefulWidget {
  const PipelineList(this.pipelines, {super.key});
  final List<Pipeline> pipelines;

  @override
  State<PipelineList> createState() => _PipelineListState();
}

class _PipelineListState extends State<PipelineList> {
  String? _open;

  @override
  Widget build(BuildContext context) {
    final ps = widget.pipelines;
    return Container(
      key: const Key('pipeline-list'),
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 10),
      decoration: BoxDecoration(color: C.surface, border: Border.all(color: C.border), borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('CI/CD · GitHub Actions ${ps.length}개', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        for (final (i, p) in ps.indexed) ...[
          if (i > 0) const Divider(height: 1),
          _Row(p, open: _open == p.file, onTap: () => setState(() => _open = _open == p.file ? null : p.file)),
        ],
      ]),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.p, {required this.open, required this.onTap});
  final Pipeline p;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final kind = p.kind == PipelineKind.deploy ? deployBadge : ciBadge;
    final where = p.partPaths.isEmpty ? '저장소 전체' : p.partPaths.join(', ');
    final evidence = [...p.evidence, for (final t in p.targets) ...t.evidence];
    const small = TextStyle(fontSize: 13, color: C.text2);
    return Semantics(
      button: true,
      expanded: open,
      label: '${p.name} 근거 보기',
      child: InkWell(
        key: ValueKey('pipeline-${p.file}'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 6, children: [
            Wrap(spacing: 12, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
              PipelineBadge(kind),
              Text(p.name, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
              if (p.triggers.isNotEmpty) Text(p.triggers.join(' · '), style: small),
              Text(p.targets.isEmpty ? where : '$where → ${p.targets.map((t) => t.name).join(', ')}', style: small),
              Text(p.file, style: mono.copyWith(fontSize: 12.5, color: C.muted)),
              Icon(open ? Icons.expand_less : Icons.expand_more, size: 18, color: C.muted),
            ]),
            if (open)
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
                  if (evidence.isEmpty) const Text('이 워크플로에서는 이은 폴더나 배포 대상을 찾지 못했어요.', style: TextStyle(fontSize: 13, color: C.muted)),
                  for (final e in evidence)
                    Wrap(spacing: 10, children: [
                      Text(e.path, style: mono.copyWith(fontSize: 13)),
                      if (e.detail case final d?) Text(d, style: mono.copyWith(fontSize: 13, color: C.muted)),
                    ]),
                ]),
              ),
          ]),
        ),
      ),
    );
  }
}

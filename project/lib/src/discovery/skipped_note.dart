import 'package:popoling_core/models.dart';

/// 등록 분석이 설정이 맞지 않아 뺀 실행 항목 안내(#315). 뺀 것이 없으면 null.
///
/// 예: `자동으로 찾은 항목 중 1개는 설정이 맞지 않아 뺐어요: backend(서로 기다리는 순환). 설정 탭에서 직접 적어 고칠 수 있어요.`
/// [fix] 는 어디서 고치는지(화면마다 다르다): 카드는 `[직접 적기]로 고칠 수 있어요.`
String? skippedNote(ProjectAnalysis a, {String fix = '설정 탭에서 직접 적어 고칠 수 있어요.'}) {
  if (a.skipped.isEmpty) return null;
  final list = a.skipped.map((s) => '${s.id}(${s.reason})').join(', ');
  return '자동으로 찾은 항목 중 ${a.skipped.length}개는 설정이 맞지 않아 뺐어요: $list. $fix';
}

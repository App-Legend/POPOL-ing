/// 두 자리 숫자. 예: `07`
String two(int n) => n.toString().padLeft(2, '0');

/// `월/일 시:분`. 예: `12/6 09:05`. AI 로 보내는 글의 시각에 쓴다(AI-02·03, #193).
String mdHm(DateTime t) => '${t.month}/${t.day} ${two(t.hour)}:${two(t.minute)}';

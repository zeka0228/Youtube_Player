import 'dart:math' as math;

/// 텍스트 → 벡터 임베딩 추상화. (추천 시스템 2단계)
///
/// 구현은 로컬 Ollama 서버(`OllamaEmbedder`, EmbeddingGemma). 순수 로직(키워드
/// 추출·관련도)은 이 인터페이스에만 의존해 가짜 임베더로 테스트한다.
abstract class TextEmbedder {
  /// 질의(현재 보고 있는 영상) 임베딩.
  Future<List<double>> embedQuery(String text);

  /// 문서(추천 후보) 여러 개를 한 번에 임베딩.
  Future<List<List<double>>> embedDocuments(List<String> texts);
}

/// 두 벡터의 코사인 유사도(-1..1). 길이 0/불일치면 0.
double cosineSimilarity(List<double> a, List<double> b) {
  if (a.isEmpty || a.length != b.length) return 0;
  var dot = 0.0, na = 0.0, nb = 0.0;
  for (var i = 0; i < a.length; i++) {
    dot += a[i] * b[i];
    na += a[i] * a[i];
    nb += b[i] * b[i];
  }
  if (na == 0 || nb == 0) return 0;
  return dot / (math.sqrt(na) * math.sqrt(nb));
}

/// 코사인 유사도(-1..1)를 0..1 점수로 변환. (가중 합산용)
double similarityScore(List<double> a, List<double> b) =>
    (cosineSimilarity(a, b) + 1) / 2;

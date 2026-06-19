import 'text_embedder.dart';

/// 제목/태그에서 검색용 핵심 키워드를 뽑는 추출기. (추천 시스템 v2)
///
/// 1단계 [SimpleKeywordExtractor](모델 없음) ↔ 2단계 [EmbeddingKeywordExtractor]
/// (온디바이스 임베딩, KeyBERT 방식)을 같은 인터페이스로 교체한다.
abstract class KeywordExtractor {
  /// [title] (+ [tags]) 에서 중요 키워드를 중요도 순으로 반환한다(비동기).
  Future<List<String>> extract(String title, {List<String> tags});
}

/// 검색 신호가 약한 흔한 단어들(영어 + 한국어 일부 + 유튜브 상투어).
const Set<String> kStopwords = {
  // English
  'the', 'a', 'an', 'and', 'or', 'of', 'to', 'in', 'on', 'for', 'with',
  'is', 'are', 'was', 'were', 'this', 'that', 'it', 'as', 'at', 'by',
  'from', 'how', 'what', 'why', 'you', 'your', 'my', 'we', 'i', 'official',
  'video', 'full', 'new', 'best', 'top', 'vs', 'ft', 'feat',
  // Korean (자주 의미 약함)
  '그리고', '그러나', '하지만', '영상', '공식', '풀버전', '최고', '브이로그',
  '이', '그', '저', '것', '수', '등', '및', '에', '의', '을', '를', '은', '는',
};

/// 제목을 소문자 토큰으로 분할(불용어/단문 제거는 호출 측에서).
Iterable<String> tokenizeWords(String s) => s
    .toLowerCase()
    .split(RegExp(r'[^0-9a-z가-힣]+'))
    .where((w) => w.isNotEmpty);

/// 제목에서 후보 단어(중복 제거, 불용어/1글자 제외)를 등장 순서로 반환.
List<String> candidateWords(String title) {
  final seen = <String>{};
  final out = <String>[];
  for (final t in tokenizeWords(title)) {
    if (t.length < 2 || kStopwords.contains(t)) continue;
    if (seen.add(t)) out.add(t);
  }
  return out;
}

/// 1단계 임시 구현 — 모델 없이 불용어 제거 + 태그 가중 + 빈도 기반.
///
/// 한국어는 공백/비단어 기준 단순 분할이라 정밀하지 않다(2단계 임베딩이 해결).
class SimpleKeywordExtractor implements KeywordExtractor {
  final int maxKeywords;

  const SimpleKeywordExtractor({this.maxKeywords = 5});

  @override
  Future<List<String>> extract(String title, {List<String> tags = const []}) async {
    final tagSet = tags.map((t) => t.toLowerCase().trim()).toSet();

    final scores = <String, double>{};
    for (final token in tokenizeWords(title)) {
      if (token.length < 2 || kStopwords.contains(token)) continue;
      var weight = 1.0;
      if (tagSet.contains(token)) weight += 1.5; // 태그에도 있으면 중요
      if (token.length >= 5) weight += 0.5; // 긴 단어 살짝 우대
      scores[token] = (scores[token] ?? 0) + weight;
    }

    final ranked = scores.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final keywords = ranked.take(maxKeywords).map((e) => e.key).toList();

    _appendTags(keywords, tags);
    if (keywords.isEmpty && title.trim().isNotEmpty) return [title.trim()];
    return keywords;
  }
}

/// 2단계 구현 — 온디바이스 임베딩(KeyBERT 방식).
///
/// 제목(문서) 벡터와 후보 단어 벡터의 코사인 유사도가 높은 단어를 핵심어로 본다.
/// 다국어 임베딩(EmbeddingGemma)이라 한국어 제목도 의미 기반으로 처리된다.
class EmbeddingKeywordExtractor implements KeywordExtractor {
  final TextEmbedder embedder;
  final int maxKeywords;

  /// 임베딩 비용 제한 — 후보 단어를 이 개수까지만 본다(등장 순서 우선).
  final int candidateLimit;

  const EmbeddingKeywordExtractor(
    this.embedder, {
    this.maxKeywords = 5,
    this.candidateLimit = 12,
  });

  @override
  Future<List<String>> extract(String title, {List<String> tags = const []}) async {
    final candidates = candidateWords(title).take(candidateLimit).toList();
    if (candidates.isEmpty) {
      final t = title.trim();
      return t.isEmpty ? const [] : [t];
    }

    final docVec = await embedder.embedQuery(title);
    final wordVecs = await embedder.embedDocuments(candidates);

    final scored = <_ScoredWord>[];
    for (var i = 0; i < candidates.length; i++) {
      scored.add(_ScoredWord(candidates[i], cosineSimilarity(wordVecs[i], docVec)));
    }
    scored.sort((a, b) => b.score.compareTo(a.score));

    final keywords =
        scored.take(maxKeywords).map((e) => e.word).toList();
    _appendTags(keywords, tags);
    return keywords;
  }
}

/// 상위 태그 1~2개를 구절 그대로 보강(검색 정확도↑).
void _appendTags(List<String> keywords, List<String> tags) {
  for (final tag in tags.take(2)) {
    final t = tag.trim();
    if (t.isNotEmpty && !keywords.contains(t.toLowerCase())) keywords.add(t);
  }
}

class _ScoredWord {
  final String word;
  final double score;
  const _ScoredWord(this.word, this.score);
}

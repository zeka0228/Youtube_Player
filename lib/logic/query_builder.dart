import 'keyword_extractor.dart';

/// 추천 검색·재랭킹 튜닝값 — "검색 강도"를 별도로 설정하는 곳. (변경 C10)
///
/// YouTube 검색 `q` 는 자유 텍스트라 단어별 가중치를 직접 못 보낸다. 대신
/// 임계값/개수/반복으로 강도를 근사하고, 클라이언트 재랭킹 가중치를 함께 둔다.
class SearchTuning {
  /// 이 점수(0..1) 미만 키워드는 쿼리에서 제외. (약한 단어 컷)
  final double minKeywordScore;

  /// 쿼리에 쓸 최대 키워드 수.
  final int maxKeywords;

  /// 가장 강한(score=1) 키워드의 반복 횟수. 1이면 반복 없음.
  /// 자유 텍스트에서 반복은 해당 단어의 검색 강도를 높이는 근사.
  final int maxRepeat;

  /// 재랭킹 가중치 — 관련도 vs 개인화(카테고리 추천도).
  final double relevanceWeight;
  final double affinityWeight;

  /// 추천 리스트 최대 개수.
  final int maxRecommendations;

  /// 현재 영상과 같은 채널 영상을 섞어 넣는 개수.
  final int sameChannelCount;

  const SearchTuning({
    this.minKeywordScore = 0.0,
    this.maxKeywords = 5,
    this.maxRepeat = 1,
    this.relevanceWeight = 0.6,
    this.affinityWeight = 0.4,
    this.maxRecommendations = 10,
    this.sameChannelCount = 2,
  });

  SearchTuning copyWith({
    double? minKeywordScore,
    int? maxKeywords,
    int? maxRepeat,
    double? relevanceWeight,
    double? affinityWeight,
    int? maxRecommendations,
    int? sameChannelCount,
  }) =>
      SearchTuning(
        minKeywordScore: minKeywordScore ?? this.minKeywordScore,
        maxKeywords: maxKeywords ?? this.maxKeywords,
        maxRepeat: maxRepeat ?? this.maxRepeat,
        relevanceWeight: relevanceWeight ?? this.relevanceWeight,
        affinityWeight: affinityWeight ?? this.affinityWeight,
        maxRecommendations: maxRecommendations ?? this.maxRecommendations,
        sameChannelCount: sameChannelCount ?? this.sameChannelCount,
      );
}

/// 점수 실린 키워드 → 검색 쿼리 문자열. (강도 = 임계값 + 개수 + 반복)
class QueryBuilder {
  final SearchTuning tuning;

  const QueryBuilder(this.tuning);

  String build(List<ScoredKeyword> keywords) {
    final kept = keywords
        .where((k) => k.score >= tuning.minKeywordScore)
        .take(tuning.maxKeywords)
        .toList();

    // 전부 컷되면 가장 강한 1개라도 사용.
    if (kept.isEmpty) {
      return keywords.isEmpty ? '' : keywords.first.word;
    }

    final terms = <String>[];
    for (final k in kept) {
      // score(0..1) 가 높을수록 더 많이 반복 → 검색 강도↑.
      final repeats = 1 + ((tuning.maxRepeat - 1) * k.score).round();
      for (var i = 0; i < repeats; i++) {
        terms.add(k.word);
      }
    }
    return terms.join(' ');
  }
}

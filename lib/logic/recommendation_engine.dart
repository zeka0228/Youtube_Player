import '../models/recommendations.dart';
import '../models/video.dart';
import '../services/youtube_api.dart';
import 'keyword_extractor.dart';
import 'text_embedder.dart';
import 'user_profile.dart';

/// 추천 엔진 v2 — 키워드 검색 + (선택)임베딩 관련도 + 카테고리 개인화. (C8/C9)
///
/// 흐름:
///   1) 현재 영상 시청을 [UserProfile] 에 기록(카테고리 추천도 갱신)
///   2) [KeywordExtractor] 로 제목/태그에서 핵심 키워드 추출 → 검색
///   3) 후보 카테고리 조회 → **관련도 × 카테고리 추천도** 로 재랭킹
///
/// 관련도: [embedder] 가 있으면 현재 영상 vs 후보 제목의 **임베딩 코사인 유사도**
/// (다국어), 없으면 **검색 순위**(1단계 폴백). 둘 다 0..1.
class RecommendationEngine {
  final YoutubeApi _api;
  final KeywordExtractor _keywords;
  final UserProfile _profile;

  /// 온디바이스 임베더(2단계). null 이면 검색 순위로 관련도 계산(폴백).
  final TextEmbedder? embedder;

  /// 점수 가중치 — 관련도 vs 개인화(카테고리 추천도).
  final double relevanceWeight;
  final double affinityWeight;

  RecommendationEngine(
    this._api,
    this._keywords,
    this._profile, {
    this.embedder,
    this.relevanceWeight = 0.6,
    this.affinityWeight = 0.4,
  });

  /// [current] 영상을 기준으로 개인화 추천을 생성한다.
  Future<Recommendations> build(VideoDetail current, {int poolSize = 25}) async {
    // 1) 시청 기록 → 카테고리 추천도 갱신.
    _profile.recordWatch(current.videoId, current.categoryId);

    // 2) 키워드 추출 → 검색.
    final keywords = await _keywords.extract(current.title, tags: current.tags);
    final query = keywords.join(' ').trim();
    if (query.isEmpty) return Recommendations.empty;

    final pool = await _api.search(query, maxResults: poolSize);
    final candidates =
        pool.where((v) => v.videoId != current.videoId).toList();
    if (candidates.isEmpty) return Recommendations.empty;

    // 3) 후보 카테고리 보강.
    final categories =
        await _api.fetchCategories(candidates.map((v) => v.videoId).toList());

    // 4) 관련도 계산 (임베딩 유사도 or 검색 순위).
    final relevances = await _relevances(current, candidates);

    // 5) 점수 = 관련도 × 카테고리 추천도 → 내림차순 정렬.
    final scored = <_Scored>[];
    for (var i = 0; i < candidates.length; i++) {
      final v = candidates[i];
      final affinity = _profile.affinity(categories[v.videoId]);
      final score = relevanceWeight * relevances[i] + affinityWeight * affinity;
      scored.add(_Scored(v, score));
    }
    scored.sort((a, b) => b.score.compareTo(a.score));

    return Recommendations(
      items: scored.map((e) => e.video).toList(growable: false),
    );
  }

  /// 후보별 관련도 0..1. embedder 가 있으면 임베딩 코사인 유사도, 없으면 검색 순위.
  /// 임베딩 실패 시 안전하게 검색 순위로 폴백.
  Future<List<double>> _relevances(
    VideoDetail current,
    List<VideoItem> candidates,
  ) async {
    final embed = embedder;
    if (embed != null) {
      try {
        final currentVec = await embed.embedQuery(current.title);
        final candVecs =
            await embed.embedDocuments(candidates.map((v) => v.title).toList());
        return [
          for (final v in candVecs) similarityScore(v, currentVec),
        ];
      } catch (_) {
        // 임베딩 실패 → 검색 순위 폴백.
      }
    }
    final n = candidates.length;
    return [for (var i = 0; i < n; i++) n == 1 ? 1.0 : 1.0 - (i / (n - 1))];
  }
}

class _Scored {
  final VideoItem video;
  final double score;
  const _Scored(this.video, this.score);
}

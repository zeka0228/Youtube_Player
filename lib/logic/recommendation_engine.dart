import 'package:flutter/foundation.dart';

import '../models/recommendations.dart';
import '../models/video.dart';
import '../services/youtube_api.dart';
import 'keyword_extractor.dart';
import 'query_builder.dart';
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

  /// 임베더(2단계, Ollama). null 이면 검색 순위로 관련도 계산(폴백).
  final TextEmbedder? embedder;

  /// 검색 강도/재랭킹 가중치 설정. (변경 C10)
  final SearchTuning tuning;

  RecommendationEngine(
    this._api,
    this._keywords,
    this._profile, {
    this.embedder,
    this.tuning = const SearchTuning(),
  });

  /// [current] 영상을 기준으로 개인화 추천을 생성한다.
  Future<Recommendations> build(VideoDetail current, {int poolSize = 25}) async {
    final sw = Stopwatch()..start();
    var t0 = 0;
    int lap() {
      final now = sw.elapsedMilliseconds;
      final d = now - t0;
      t0 = now;
      return d;
    }

    // 1) 시청 기록 → 카테고리 추천도 갱신.
    _profile.recordWatch(current.videoId, current.categoryId);

    // 2) 키워드 추출(점수 포함) → 강도 반영 쿼리 생성 → 검색.
    final keywords = await _keywords.extract(current.title, tags: current.tags);
    final tKeywords = lap(); // 키워드 추출(+임베딩)
    final title = current.title.trim();
    debugPrint('[rec] 제목: "$title"');
    debugPrint('[rec] 임베딩 키워드: ${_fmtKeywords(keywords)}');
    var query = QueryBuilder(tuning).build(keywords).trim();
    debugPrint('[rec] 검색 쿼리: "$query" (임베딩=${embedder != null})');
    if (query.isEmpty) query = title; // 키워드 0개 → 제목으로 폴백.
    if (query.isEmpty) {
      debugPrint('[rec] 빈 추천: 쿼리/제목 모두 비어있음 (id=${current.videoId})');
      return Recommendations.empty;
    }

    // 후보가 나올 때까지 강한 키워드만 남겨 점진적으로 넓힌다(약한 단어가 검색을
    // 과도하게 좁히는 문제 — BUG-003). 첫 비지 않는 결과에서 멈춘다.
    final sorted = [...keywords]..sort((a, b) => b.score.compareTo(a.score));
    String topN(int n) => sorted.take(n).map((e) => e.word).join(' ').trim();
    final tries = <String>[];
    for (final q in [query, topN(3), topN(2), topN(1), title]) {
      final t = q.trim();
      if (t.isNotEmpty && !tries.contains(t)) tries.add(t);
    }

    var candidates = <VideoItem>[];
    var usedQuery = query;
    var searchTries = 0;
    for (final q in tries) {
      candidates = await _searchExcluding(q, current.videoId, poolSize);
      usedQuery = q;
      searchTries++;
      if (candidates.isNotEmpty) break;
    }
    final tSearch = lap(); // 검색(폴백 포함)
    if (candidates.isEmpty) {
      debugPrint('[rec] 빈 추천: 모든 검색 0건 (시도=$tries)');
      return Recommendations.empty;
    }
    if (usedQuery != query) {
      debugPrint('[rec] 좁은 쿼리 0건 → 넓혀서 성공: "$usedQuery"');
    }

    // 3+4) 카테고리 조회 + 관련도 계산을 동시에 (서로 독립). 각각 따로 측정.
    final parStart = sw.elapsedMilliseconds;
    int catMs = -1, relMs = -1;
    final catFuture =
        _api.fetchCategories(candidates.map((v) => v.videoId).toList()).then((r) {
      catMs = sw.elapsedMilliseconds - parStart;
      return r;
    });
    final relFuture = _relevances(current, candidates).then((r) {
      relMs = sw.elapsedMilliseconds - parStart;
      return r;
    });
    final categories = await catFuture;
    final relevances = await relFuture;
    debugPrint('[rec] ⏱ 카테고리 ${catMs}ms / 관련도(임베딩) ${relMs}ms');
    final tRelevance = lap(); // 카테고리+관련도(+임베딩)

    // 5) 점수 = 관련도 × 카테고리 추천도 → 내림차순 정렬.
    final scored = <_Scored>[];
    for (var i = 0; i < candidates.length; i++) {
      final v = candidates[i];
      final affinity = _profile.affinity(categories[v.videoId]);
      final score = tuning.relevanceWeight * relevances[i] +
          tuning.affinityWeight * affinity;
      scored.add(_Scored(v, relevances[i], affinity, score));
    }
    scored.sort((a, b) => b.score.compareTo(a.score));

    // 임베딩 관련도 + 점수 랭킹(상위 5) 로그.
    debugPrint('[rec] 랭킹 top5:\n${_fmtRanking(scored)}');

    // 6) 동일 채널 영상 N개를 섞고 최대 M개로 컷. (사용자 요청)
    final ranked = scored.map((e) => e.video).toList();
    final sameChannel = await _pickSameChannel(current, ranked);
    final others =
        ranked.where((v) => v.channelId != current.channelId).toList();

    final items = _composeMixed(
      others,
      sameChannel,
      tuning.maxRecommendations,
    );
    final tChannel = lap(); // 동일채널 보충 검색 + 구성
    debugPrint('[rec] 최종 ${items.length}개 (동일채널 ${sameChannel.length}개 섞음)');
    debugPrint('[rec] ⏱ 지연(ms): 키워드$tKeywords '
        '검색$tSearch($searchTries회) 카테고리+관련도$tRelevance '
        '채널+구성$tChannel → 총${sw.elapsedMilliseconds}');
    return Recommendations(items: items);
  }

  /// 현재 영상과 같은 채널 영상을 [SearchTuning.sameChannelCount]개 확보한다.
  /// 후보에 부족하면 채널 검색으로 보충(+100유닛).
  Future<List<VideoItem>> _pickSameChannel(
    VideoDetail current,
    List<VideoItem> ranked,
  ) async {
    final target = tuning.sameChannelCount;
    if (target <= 0 || current.channelId.isEmpty) return const [];

    final picks = ranked
        .where((v) => v.channelId == current.channelId)
        .take(target)
        .toList();
    if (picks.length >= target) return picks;

    final extra =
        await _api.searchChannel(current.channelId, maxResults: target + 4);
    final have = picks.map((v) => v.videoId).toSet()..add(current.videoId);
    for (final v in extra) {
      if (picks.length >= target) break;
      if (v.channelId != current.channelId) continue; // 동일 채널만.
      if (have.add(v.videoId)) picks.add(v);
    }
    return picks;
  }

  /// [same] 영상을 [others] 사이에 섞어 최대 [maxItems]개로 만든다.
  /// (4칸마다 1개씩 동일 채널을 끼워 한쪽에 몰리지 않게)
  List<VideoItem> _composeMixed(
    List<VideoItem> others,
    List<VideoItem> same,
    int maxItems,
  ) {
    final result = <VideoItem>[];
    var oi = 0, si = 0;
    for (var i = 0; i < maxItems; i++) {
      final wantSame = i % 4 == 1 && si < same.length;
      if (wantSame) {
        result.add(same[si++]);
      } else if (oi < others.length) {
        result.add(others[oi++]);
      } else if (si < same.length) {
        result.add(same[si++]);
      } else {
        break;
      }
    }
    return result;
  }

  /// 키워드(+강도) 로그 포맷: `word(0.92) word(0.71) ...`
  String _fmtKeywords(List<ScoredKeyword> keywords) => keywords.isEmpty
      ? '(없음)'
      : keywords
          .map((k) => '${k.word}(${k.score.toStringAsFixed(2)})')
          .join(' ');

  /// 상위 5개 후보의 관련도/추천도/최종점수 로그.
  String _fmtRanking(List<_Scored> scored) => scored
      .take(5)
      .map((e) {
        final t = e.video.title;
        final short = t.length > 30 ? '${t.substring(0, 30)}…' : t;
        return '  $short  rel=${e.relevance.toStringAsFixed(2)} '
            'aff=${e.affinity.toStringAsFixed(2)} → ${e.score.toStringAsFixed(2)}';
      })
      .join('\n');

  /// 검색 후 현재 영상을 제외한 후보 목록.
  Future<List<VideoItem>> _searchExcluding(
    String query,
    String excludeId,
    int poolSize,
  ) async {
    final pool = await _api.search(query, maxResults: poolSize);
    return pool.where((v) => v.videoId != excludeId).toList();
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
  final double relevance;
  final double affinity;
  final double score;
  const _Scored(this.video, this.relevance, this.affinity, this.score);
}

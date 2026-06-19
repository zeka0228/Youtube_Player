import 'dart:math';

import '../models/recommendations.dart';
import '../models/video.dart';
import '../services/youtube_api.dart';

/// 추천 엔진 — 이 앱의 핵심 차별점. (기술명세서 §4.3)
///
/// `search.list` 의 `relatedToVideoId` 는 2023-06-12 deprecated 되었으므로,
/// 키워드 검색 1회(100유닛) 결과를 채널 기준으로 분류해 근사한다:
///   1) 같은 채널의 다른 영상       → [Recommendations.sameChannel]
///   2) 등장 빈도 상위 N개 타 채널   → [Recommendations.related] (셔플)
class RecommendationEngine {
  final YoutubeApi _api;
  final Random _random;

  RecommendationEngine(this._api, {Random? random})
      : _random = random ?? Random();

  /// [current] 영상을 기준으로 추천 묶음을 생성한다.
  ///
  /// 흐름: 키워드(제목+상위 태그) → 검색 30개 풀 → 동일/관련 채널 분류.
  /// [relatedChannelCount] 만큼 등장 빈도 상위 타 채널을 선택한다.
  Future<Recommendations> build(
    VideoDetail current, {
    int relatedChannelCount = 2,
    int sameChannelLimit = 6,
    int searchPoolSize = 30,
  }) async {
    final query = _extractKeywords(current);
    if (query.isEmpty) return Recommendations.empty;

    final pool = await _api.search(query, maxResults: searchPoolSize);

    // 현재 재생 중인 영상은 추천에서 제외.
    final candidates =
        pool.where((v) => v.videoId != current.videoId).toList();

    final sameChannel = candidates
        .where((v) => v.channelId == current.channelId)
        .take(sameChannelLimit)
        .toList(growable: false);

    final related = _pickRelated(
      candidates,
      excludeChannelId: current.channelId,
      channelCount: relatedChannelCount,
    );

    return Recommendations(sameChannel: sameChannel, related: related);
  }

  /// 제목 + 상위 태그 2개를 검색 키워드로 합친다.
  /// 태그가 없으면(§8.1 A4) 제목으로 폴백.
  String _extractKeywords(VideoDetail v) {
    final parts = <String>[];
    if (v.title.isNotEmpty) parts.add(v.title);
    parts.addAll(v.tags.take(2));
    return parts.join(' ').trim();
  }

  /// 동일 채널을 제외한 후보를 채널별 등장 빈도로 집계,
  /// 상위 [channelCount]개 채널의 영상을 모아 셔플한다.
  List<VideoItem> _pickRelated(
    List<VideoItem> candidates, {
    required String excludeChannelId,
    required int channelCount,
  }) {
    final others = candidates
        .where((v) => v.channelId != excludeChannelId && v.channelId.isNotEmpty)
        .toList();

    // 채널별 등장 빈도 집계.
    final counts = <String, int>{};
    for (final v in others) {
      counts[v.channelId] = (counts[v.channelId] ?? 0) + 1;
    }

    // 빈도 상위 channelCount개 채널 선정.
    final topChannels = (counts.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value)))
        .take(channelCount)
        .map((e) => e.key)
        .toSet();

    final related =
        others.where((v) => topChannels.contains(v.channelId)).toList()
          ..shuffle(_random); // 랜덤 출력 (명세서 §4.3)

    return related;
  }
}

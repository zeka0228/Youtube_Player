import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/api_config.dart';
import '../models/video.dart';

/// 영상 분류용 메타 — 길이 + 종횡비(width/height). 둘 다 null 가능.
typedef VideoMeta = ({Duration? duration, double? aspectRatio});

/// API 호출 실패를 표현하는 예외.
class YoutubeApiException implements Exception {
  final String message;
  final int? statusCode;

  YoutubeApiException(this.message, {this.statusCode});

  @override
  String toString() => 'YoutubeApiException($statusCode): $message';
}

/// YouTube Data API v3 얇은 클라이언트.
///
/// 재생 자체는 키가 필요 없지만(`youtube_player_iframe`), 검색/추천 파싱에는
/// API 키가 필요하다. 키는 [ApiConfig] 를 통해 런타임 주입된다.
class YoutubeApi {
  final http.Client _client;

  /// 세션 메모리 응답 캐시 (명세서 §6.2, §11 — 범위: 세션 메모리).
  ///
  /// `search.list` 가 100유닛/호출이라, 같은 영상 재진입·같은 검색어 반복 시
  /// 재호출을 막아 쿼터 소진을 방지한다. [enableCache] 로 끌 수 있다.
  final bool enableCache;
  final Map<String, List<VideoItem>> _searchCache = {};
  final Map<String, VideoDetail?> _detailCache = {};
  final Map<String, VideoMeta> _metaCache = {};
  final Map<String, String> _categoryCache = {};

  YoutubeApi({http.Client? client, this.enableCache = true})
      : _client = client ?? http.Client();

  /// videoId 의 상세(snippet + statistics)를 조회. 비용 1유닛/호출. (명세서 §4.2)
  ///
  /// 추천 키워드 추출(title + tags)의 입력이 된다.
  /// 해당 영상이 없으면 null. 캐시 히트 시 네트워크 호출 없음.
  Future<VideoDetail?> fetchVideoDetail(String id) async {
    if (enableCache && _detailCache.containsKey(id)) {
      return _detailCache[id];
    }

    final json = await _get('videos', {
      'part': 'snippet,statistics',
      'id': id,
    });

    final items = json['items'];
    VideoDetail? detail;
    if (items is List && items.isNotEmpty) {
      final first = items.first;
      if (first is Map<String, dynamic>) detail = VideoDetail.fromJson(first);
    }

    if (enableCache) _detailCache[id] = detail;
    return detail;
  }

  /// 키워드 검색. 비용 100유닛/호출 → 추천 1세트의 기반이 된다.
  ///
  /// [maxResults] 상한 50 (API 제약). 캐시 히트 시 100유닛을 아낀다.
  Future<List<VideoItem>> search(
    String query, {
    int maxResults = 25,
  }) async {
    final cacheKey = '$query|$maxResults';
    final cached = _searchCache[cacheKey];
    if (enableCache && cached != null) return cached;

    final json = await _get('search', {
      'part': 'snippet',
      'q': query,
      'type': 'video',
      'maxResults': '$maxResults',
    });

    final items = json['items'];
    final results = items is! List
        ? const <VideoItem>[]
        : items
            .whereType<Map<String, dynamic>>()
            .map(VideoItem.fromSearchJson)
            .whereType<VideoItem>()
            .toList(growable: false);

    if (enableCache) _searchCache[cacheKey] = results;
    return results;
  }

  /// videoId 목록의 메타(길이 + 종횡비)를 일괄 조회. 비용 1유닛/호출.
  ///
  /// 쇼츠/동영상 분류에 쓰인다. 길이는 `contentDetails.duration`,
  /// 종횡비는 `player.embedHtml`(maxWidth 지정 시 실제 비율로 계산됨)의
  /// width/height 에서 파싱한다. id→[VideoMeta] 맵 반환.
  /// 캐시된 id 는 호출에서 제외. [ids] 는 한 번에 최대 50개.
  Future<Map<String, VideoMeta>> fetchVideoMeta(List<String> ids) async {
    final result = <String, VideoMeta>{};
    final missing = <String>[];
    for (final id in ids) {
      final cached = _metaCache[id];
      if (enableCache && cached != null) {
        result[id] = cached;
      } else {
        missing.add(id);
      }
    }
    if (missing.isEmpty) return result;

    final json = await _get('videos', {
      // videos.list 는 part 수와 무관하게 1유닛 → player 를 묶어도 추가 비용 없음.
      'part': 'contentDetails,player',
      'id': missing.take(50).join(','),
      'maxWidth': '320', // 실제 종횡비로 embed 크기를 계산하게 하는 트리거.
      'maxResults': '50',
    });

    final items = json['items'];
    if (items is List) {
      for (final it in items.whereType<Map<String, dynamic>>()) {
        final id = it['id'] as String?;
        if (id == null) continue;
        final iso = (it['contentDetails'] as Map?)?['duration'] as String?;
        final embed = (it['player'] as Map?)?['embedHtml'] as String?;
        final meta = (
          duration: VideoItem.parseIsoDuration(iso),
          aspectRatio: _aspectRatioFromEmbed(embed),
        );
        result[id] = meta;
        if (enableCache) _metaCache[id] = meta;
      }
    }
    return result;
  }

  /// embedHtml 의 `width="W" height="H"` 를 파싱해 W/H 비율을 구한다.
  static double? _aspectRatioFromEmbed(String? embedHtml) {
    if (embedHtml == null) return null;
    final w = RegExp(r'width="(\d+)"').firstMatch(embedHtml);
    final h = RegExp(r'height="(\d+)"').firstMatch(embedHtml);
    final width = double.tryParse(w?.group(1) ?? '');
    final height = double.tryParse(h?.group(1) ?? '');
    if (width == null || height == null || height == 0) return null;
    return width / height;
  }

  /// 특정 채널의 최신 영상을 조회. 비용 100유닛/호출.
  ///
  /// 추천에 "현재 영상 채널" 영상을 섞기 위함. 캐시 적용.
  Future<List<VideoItem>> searchChannel(
    String channelId, {
    int maxResults = 6,
  }) async {
    if (channelId.isEmpty) return const [];
    final cacheKey = 'ch:$channelId|$maxResults';
    final cached = _searchCache[cacheKey];
    if (enableCache && cached != null) return cached;

    final json = await _get('search', {
      'part': 'snippet',
      'channelId': channelId,
      'type': 'video',
      'order': 'date',
      'maxResults': '$maxResults',
    });

    final items = json['items'];
    final results = items is! List
        ? const <VideoItem>[]
        : items
            .whereType<Map<String, dynamic>>()
            .map(VideoItem.fromSearchJson)
            .whereType<VideoItem>()
            .toList(growable: false);

    if (enableCache) _searchCache[cacheKey] = results;
    return results;
  }

  /// videoId 목록의 카테고리 ID 를 일괄 조회. 비용 1유닛/호출.
  ///
  /// 개인화 재랭킹(카테고리 추천도)에 쓰인다. id→categoryId 맵 반환.
  /// 캐시된 id 는 호출에서 제외. [ids] 는 한 번에 최대 50개.
  Future<Map<String, String>> fetchCategories(List<String> ids) async {
    final result = <String, String>{};
    final missing = <String>[];
    for (final id in ids) {
      final cached = _categoryCache[id];
      if (enableCache && cached != null) {
        result[id] = cached;
      } else {
        missing.add(id);
      }
    }
    if (missing.isEmpty) return result;

    final json = await _get('videos', {
      'part': 'snippet',
      'id': missing.take(50).join(','),
      'maxResults': '50',
    });

    final items = json['items'];
    if (items is List) {
      for (final it in items.whereType<Map<String, dynamic>>()) {
        final id = it['id'] as String?;
        final cat = (it['snippet'] as Map?)?['categoryId'] as String?;
        if (id != null && cat != null) {
          result[id] = cat;
          if (enableCache) _categoryCache[id] = cat;
        }
      }
    }
    return result;
  }

  /// 캐시를 비운다. (예: 사용자 수동 새로고침)
  void clearCache() {
    _searchCache.clear();
    _detailCache.clear();
    _metaCache.clear();
    _categoryCache.clear();
  }

  /// 공통 GET. 키 주입, URL 조립, 상태/파싱 에러 처리를 일원화한다.
  Future<Map<String, dynamic>> _get(
    String endpoint,
    Map<String, String> params,
  ) async {
    if (!ApiConfig.hasApiKey) {
      throw YoutubeApiException(
        'YT_API_KEY 가 주입되지 않았습니다. '
        '--dart-define=YT_API_KEY=<KEY> 로 실행하세요.',
      );
    }

    final uri = Uri.parse('${ApiConfig.youtubeApiBaseUrl}/$endpoint').replace(
      queryParameters: {...params, 'key': ApiConfig.youtubeApiKey},
    );

    final http.Response response;
    try {
      response = await _client.get(uri);
    } catch (e) {
      throw YoutubeApiException('네트워크 오류: $e');
    }

    if (response.statusCode != 200) {
      throw YoutubeApiException(
        _extractApiError(response.body) ?? 'API 요청 실패',
        statusCode: response.statusCode,
      );
    }

    try {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } catch (e) {
      throw YoutubeApiException('응답 파싱 실패: $e');
    }
  }

  /// 에러 응답 body 에서 사람이 읽을 메시지를 뽑는다.
  String? _extractApiError(String body) {
    try {
      final json = jsonDecode(body) as Map<String, dynamic>;
      final error = json['error'];
      if (error is Map && error['message'] is String) {
        return error['message'] as String;
      }
    } catch (_) {
      // 무시하고 기본 메시지 사용
    }
    return null;
  }

  void dispose() => _client.close();
}

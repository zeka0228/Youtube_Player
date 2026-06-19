import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/api_config.dart';
import '../models/video.dart';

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

  YoutubeApi({http.Client? client}) : _client = client ?? http.Client();

  /// videoId 의 상세(snippet + statistics)를 조회. 비용 1유닛/호출. (명세서 §4.2)
  ///
  /// 추천 키워드 추출(title + tags)의 입력이 된다.
  /// 해당 영상이 없으면 null.
  Future<VideoDetail?> fetchVideoDetail(String id) async {
    final json = await _get('videos', {
      'part': 'snippet,statistics',
      'id': id,
    });

    final items = json['items'];
    if (items is! List || items.isEmpty) return null;

    final first = items.first;
    if (first is! Map<String, dynamic>) return null;
    return VideoDetail.fromJson(first);
  }

  /// 키워드 검색. 비용 100유닛/호출 → 추천 1세트의 기반이 된다.
  ///
  /// [maxResults] 상한 50 (API 제약).
  Future<List<VideoItem>> search(
    String query, {
    int maxResults = 25,
  }) async {
    final json = await _get('search', {
      'part': 'snippet',
      'q': query,
      'type': 'video',
      'maxResults': '$maxResults',
    });

    final items = json['items'];
    if (items is! List) return const [];

    return items
        .whereType<Map<String, dynamic>>()
        .map(VideoItem.fromSearchJson)
        .whereType<VideoItem>()
        .toList(growable: false);
  }

  /// videoId 목록의 상세를 조회. 비용 1유닛/호출.
  ///
  /// [ids] 는 한 번에 최대 50개.
  Future<List<VideoItem>> videosByIds(List<String> ids) async {
    if (ids.isEmpty) return const [];

    final json = await _get('videos', {
      'part': 'snippet',
      'id': ids.take(50).join(','),
      'maxResults': '50',
    });

    final items = json['items'];
    if (items is! List) return const [];

    return items
        .whereType<Map<String, dynamic>>()
        .map(VideoItem.fromVideoJson)
        .whereType<VideoItem>()
        .toList(growable: false);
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

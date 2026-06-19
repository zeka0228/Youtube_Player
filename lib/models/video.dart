/// 검색/리스트 결과 1건을 나타내는 경량 모델.
///
/// `search.list` 또는 `videos.list` 응답의 item 에서 파싱한다.
class VideoItem {
  final String videoId;
  final String title;
  final String channelId;
  final String channelTitle;
  final String thumbnailUrl;
  final DateTime? publishedAt;

  const VideoItem({
    required this.videoId,
    required this.title,
    required this.channelId,
    required this.channelTitle,
    required this.thumbnailUrl,
    this.publishedAt,
  });

  /// `search.list` 응답의 item 1건을 파싱한다.
  /// item.id.videoId 가 없는 경우(채널/재생목록 결과) null 을 반환한다.
  static VideoItem? fromSearchJson(Map<String, dynamic> json) {
    final id = json['id'];
    final videoId = id is Map ? id['videoId'] as String? : null;
    if (videoId == null) return null;

    final snippet = json['snippet'] as Map<String, dynamic>? ?? const {};
    return VideoItem(
      videoId: videoId,
      title: decodeHtml(snippet['title'] as String? ?? ''),
      channelId: snippet['channelId'] as String? ?? '',
      channelTitle: decodeHtml(snippet['channelTitle'] as String? ?? ''),
      thumbnailUrl: thumbnailFrom(snippet['thumbnails']),
      publishedAt: parseDate(snippet['publishedAt'] as String?),
    );
  }

  /// `videos.list` 응답의 item 1건을 파싱한다. (id 가 문자열)
  static VideoItem? fromVideoJson(Map<String, dynamic> json) {
    final videoId = json['id'] as String?;
    if (videoId == null) return null;

    final snippet = json['snippet'] as Map<String, dynamic>? ?? const {};
    return VideoItem(
      videoId: videoId,
      title: decodeHtml(snippet['title'] as String? ?? ''),
      channelId: snippet['channelId'] as String? ?? '',
      channelTitle: decodeHtml(snippet['channelTitle'] as String? ?? ''),
      thumbnailUrl: thumbnailFrom(snippet['thumbnails']),
      publishedAt: parseDate(snippet['publishedAt'] as String?),
    );
  }

  /// thumbnails 맵에서 가용한 최선 해상도 URL 을 고른다.
  static String thumbnailFrom(dynamic thumbnails) {
    if (thumbnails is! Map) return '';
    for (final key in const ['medium', 'high', 'default', 'standard']) {
      final t = thumbnails[key];
      if (t is Map && t['url'] is String) return t['url'] as String;
    }
    return '';
  }

  static DateTime? parseDate(String? raw) =>
      raw == null ? null : DateTime.tryParse(raw);

  /// YouTube 가 HTML 엔티티로 인코딩하는 제목/채널명을 디코딩한다.
  static String decodeHtml(String s) => s
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>');

  @override
  bool operator ==(Object other) =>
      other is VideoItem && other.videoId == videoId;

  @override
  int get hashCode => videoId.hashCode;
}

/// `videos.list?part=snippet,statistics` 한 건의 상세 모델.
///
/// 추천 키워드 추출( [tags] )과 인기 정렬( [viewCount] )의 근거가 된다.
class VideoDetail extends VideoItem {
  /// 업로더가 단 태그. 키워드 추출에 사용. (없을 수 있음)
  final List<String> tags;

  /// 조회수. statistics 가 비공개면 0.
  final int viewCount;

  const VideoDetail({
    required super.videoId,
    required super.title,
    required super.channelId,
    required super.channelTitle,
    required super.thumbnailUrl,
    super.publishedAt,
    this.tags = const [],
    this.viewCount = 0,
  });

  /// `videos.list` item(snippet + statistics) 1건을 파싱한다.
  static VideoDetail? fromJson(Map<String, dynamic> json) {
    final videoId = json['id'] as String?;
    if (videoId == null) return null;

    final snippet = json['snippet'] as Map<String, dynamic>? ?? const {};
    final statistics = json['statistics'] as Map<String, dynamic>? ?? const {};

    final rawTags = snippet['tags'];
    final tags = rawTags is List
        ? rawTags.whereType<String>().toList(growable: false)
        : const <String>[];

    return VideoDetail(
      videoId: videoId,
      title: VideoItem.decodeHtml(snippet['title'] as String? ?? ''),
      channelId: snippet['channelId'] as String? ?? '',
      channelTitle:
          VideoItem.decodeHtml(snippet['channelTitle'] as String? ?? ''),
      thumbnailUrl: VideoItem.thumbnailFrom(snippet['thumbnails']),
      publishedAt: VideoItem.parseDate(snippet['publishedAt'] as String?),
      tags: tags,
      viewCount: int.tryParse(statistics['viewCount'] as String? ?? '') ?? 0,
    );
  }
}

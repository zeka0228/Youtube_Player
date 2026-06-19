import 'video.dart';

/// 한 영상에 대한 추천 묶음. (기술명세서 §5)
///
/// 검색 1회(100유닛) 결과에서 파생한다:
/// - [sameChannel]: 현재 영상과 같은 채널의 다른 영상들
/// - [related]    : 관련 타 채널(등장 빈도 상위 2개)의 영상들, 셔플됨
class Recommendations {
  /// 같은 채널의 다른 영상.
  final List<VideoItem> sameChannel;

  /// 관련 타 채널 영상 (셔플됨).
  final List<VideoItem> related;

  const Recommendations({
    this.sameChannel = const [],
    this.related = const [],
  });

  static const Recommendations empty = Recommendations();

  bool get isEmpty => sameChannel.isEmpty && related.isEmpty;

  int get totalCount => sameChannel.length + related.length;
}

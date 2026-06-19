import 'video.dart';

/// 한 영상에 대한 추천 묶음. (기술명세서 §5 + 변경 C3)
///
/// 검색 1회(100유닛) 결과에서 파생한다. 엔진 내부에서는 여전히
/// "동일 채널" / "관련 타 채널(빈도 상위 2개)"로 분류하지만(차별점 유지),
/// 화면에는 둘을 하나로 병합한 [items] 단일 리스트로 노출한다.
class Recommendations {
  /// 동일 채널 + 관련 채널 영상을 합쳐 재배열한 추천 리스트.
  final List<VideoItem> items;

  const Recommendations({this.items = const []});

  static const Recommendations empty = Recommendations();

  bool get isEmpty => items.isEmpty;

  int get length => items.length;
}

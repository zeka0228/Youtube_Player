/// 사용자 개인화 상태 — 카테고리별 추천도 + 최근 시청 기록. (추천 시스템 v2)
///
/// 순수 로직(영속성/플러터 의존 없음) → 테스트 용이. 저장은 [ProfileRepository].
class UserProfile {
  /// categoryId → 누적 선호 점수.
  final Map<String, double> categoryScores;

  /// 최근 시청한 videoId (앞일수록 최신).
  final List<String> _recentWatched;

  /// 시청 1건마다 기존 점수에 곱하는 감쇠 계수(최근 시청에 더 가중).
  static const double _decay = 0.97;

  /// 최근 시청 보관 최대 개수.
  static const int _maxRecent = 100;

  UserProfile({
    Map<String, double>? categoryScores,
    List<String>? recentWatched,
  })  : categoryScores = categoryScores ?? {},
        _recentWatched = recentWatched ?? [];

  List<String> get recentWatched => List.unmodifiable(_recentWatched);

  /// 영상 시청을 기록한다. 카테고리 점수를 감쇠 후 가중하고 최근 목록을 갱신.
  void recordWatch(String videoId, String? categoryId) {
    if (categoryScores.isNotEmpty) {
      categoryScores.updateAll((_, v) => v * _decay);
    }
    if (categoryId != null && categoryId.isNotEmpty) {
      categoryScores[categoryId] = (categoryScores[categoryId] ?? 0) + 1.0;
    }
    _recentWatched
      ..remove(videoId)
      ..insert(0, videoId);
    if (_recentWatched.length > _maxRecent) {
      _recentWatched.removeRange(_maxRecent, _recentWatched.length);
    }
  }

  /// 카테고리 추천도 0..1 (최고 점수 카테고리를 1로 정규화).
  double affinity(String? categoryId) {
    if (categoryId == null || categoryId.isEmpty || categoryScores.isEmpty) {
      return 0;
    }
    final max = categoryScores.values.fold<double>(0, (a, b) => b > a ? b : a);
    if (max <= 0) return 0;
    return (categoryScores[categoryId] ?? 0) / max;
  }

  Map<String, dynamic> toJson() => {
        'categoryScores': categoryScores,
        'recentWatched': _recentWatched,
      };

  /// 저장된 JSON 으로 상태를 복원한다(기존 값 대체).
  void restore(Map<String, dynamic> json) {
    final cs = json['categoryScores'];
    if (cs is Map) {
      categoryScores
        ..clear()
        ..addAll(cs.map((k, v) => MapEntry('$k', (v as num).toDouble())));
    }
    final rw = json['recentWatched'];
    if (rw is List) {
      _recentWatched
        ..clear()
        ..addAll(rw.whereType<String>());
    }
  }
}

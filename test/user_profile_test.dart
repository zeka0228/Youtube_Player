import 'package:flutter_test/flutter_test.dart';
import 'package:youtube_player/logic/user_profile.dart';

void main() {
  test('recordWatch 는 카테고리 점수를 올리고 affinity 를 정규화한다', () {
    final p = UserProfile();
    p.recordWatch('v1', '10');
    expect(p.affinity('10'), 1.0); // 유일 카테고리 → 최대 = 1
    expect(p.affinity('20'), 0.0); // 미시청 카테고리
    expect(p.affinity(null), 0.0);
  });

  test('최근 시청에 가중(감쇠) — 많이 본 카테고리 affinity 가 더 높다', () {
    final p = UserProfile();
    p.recordWatch('a', '10');
    for (var i = 0; i < 5; i++) {
      p.recordWatch('b$i', '20');
    }
    expect(p.affinity('20'), greaterThan(p.affinity('10')));
  });

  test('recentWatched 는 최신순 + 중복 제거', () {
    final p = UserProfile();
    p.recordWatch('a', '10');
    p.recordWatch('b', '10');
    p.recordWatch('a', '10'); // a 재시청 → 맨 앞으로
    expect(p.recentWatched.take(2).toList(), ['a', 'b']);
  });

  test('toJson / restore 라운드트립', () {
    final p = UserProfile();
    p.recordWatch('v1', '10');
    p.recordWatch('v2', '20');
    final json = p.toJson();

    final restored = UserProfile()..restore(json);
    expect(restored.categoryScores, p.categoryScores);
    expect(restored.recentWatched, p.recentWatched);
  });
}

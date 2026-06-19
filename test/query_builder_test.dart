import 'package:flutter_test/flutter_test.dart';
import 'package:youtube_player/logic/keyword_extractor.dart';
import 'package:youtube_player/logic/query_builder.dart';

void main() {
  const keywords = [
    ScoredKeyword('a', 1.0),
    ScoredKeyword('b', 0.5),
    ScoredKeyword('c', 0.1),
  ];

  test('기본값: 점수순으로 한 번씩', () {
    expect(const QueryBuilder(SearchTuning()).build(keywords), 'a b c');
  });

  test('minKeywordScore: 약한 단어 컷', () {
    const t = SearchTuning(minKeywordScore: 0.4);
    expect(const QueryBuilder(t).build(keywords), 'a b'); // c(0.1) 제외
  });

  test('maxKeywords: 상위 N개만', () {
    const t = SearchTuning(maxKeywords: 2);
    expect(const QueryBuilder(t).build(keywords), 'a b');
  });

  test('maxRepeat: 강한 단어를 더 반복 → 검색 강도↑', () {
    const t = SearchTuning(maxRepeat: 3);
    // a(1.0)→3회, b(0.5)→2회, c(0.1)→1회
    expect(const QueryBuilder(t).build(keywords), 'a a a b b c');
  });

  test('전부 컷되면 가장 강한 1개라도 사용', () {
    const t = SearchTuning(minKeywordScore: 2.0);
    expect(const QueryBuilder(t).build(keywords), 'a');
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:youtube_player/logic/text_embedder.dart';

void main() {
  test('cosineSimilarity: 동일 방향 1, 직교 0, 반대 -1', () {
    expect(cosineSimilarity([1, 0], [1, 0]), closeTo(1.0, 1e-9));
    expect(cosineSimilarity([1, 0], [0, 1]), closeTo(0.0, 1e-9));
    expect(cosineSimilarity([1, 0], [-1, 0]), closeTo(-1.0, 1e-9));
  });

  test('cosineSimilarity: 길이 불일치/0벡터는 0', () {
    expect(cosineSimilarity([1, 0], [1, 0, 0]), 0);
    expect(cosineSimilarity([0, 0], [1, 0]), 0);
  });

  test('similarityScore: -1..1 을 0..1 로 매핑', () {
    expect(similarityScore([1, 0], [1, 0]), closeTo(1.0, 1e-9));
    expect(similarityScore([1, 0], [0, 1]), closeTo(0.5, 1e-9));
    expect(similarityScore([1, 0], [-1, 0]), closeTo(0.0, 1e-9));
  });
}

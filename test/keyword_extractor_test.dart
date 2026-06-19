import 'package:flutter_test/flutter_test.dart';
import 'package:youtube_player/logic/keyword_extractor.dart';
import 'package:youtube_player/logic/text_embedder.dart';

/// 지정 텍스트→벡터 매핑만 돌려주는 가짜 임베더(미지정은 0벡터).
class FakeEmbedder implements TextEmbedder {
  final Map<String, List<double>> table;
  const FakeEmbedder(this.table);

  List<double> _vec(String s) => table[s] ?? const [0.0, 0.0, 0.0];

  @override
  Future<List<double>> embedQuery(String text) async => _vec(text);

  @override
  Future<List<List<double>>> embedDocuments(List<String> texts) async =>
      [for (final t in texts) _vec(t)];
}

void main() {
  group('SimpleKeywordExtractor', () {
    const extractor = SimpleKeywordExtractor();

    test('불용어 제거 + 핵심 키워드 추출 + 태그 보강', () async {
      final keywords = (await extractor.extract(
        'The Best Flutter Tutorial for Beginners',
        tags: ['flutter', 'dart'],
      ))
          .map((k) => k.word)
          .toList();
      expect(keywords, contains('flutter'));
      expect(keywords, contains('tutorial'));
      expect(keywords, contains('beginners'));
      expect(keywords, contains('dart'));
      expect(keywords, isNot(contains('the')));
      expect(keywords, isNot(contains('best')));
      expect(keywords, isNot(contains('for')));
    });

    test('빈 제목은 빈 결과', () async {
      expect(await extractor.extract('   '), isEmpty);
    });

    test('maxKeywords 상한을 넘지 않는다', () async {
      const ex = SimpleKeywordExtractor(maxKeywords: 2);
      final k = await ex.extract('alpha bravo charlie delta echo');
      expect(k.length, 2);
    });
  });

  group('EmbeddingKeywordExtractor (KeyBERT)', () {
    test('제목과 의미 유사도가 높은 단어를 핵심어로 뽑는다', () async {
      const embedder = FakeEmbedder({
        'flutter dart tutorial': [1, 0, 0],
        'flutter': [1, 0, 0], // 제목과 동일 방향 → 유사도 최고
        'dart': [0, 1, 0],
        'tutorial': [0, 0, 1],
      });
      const ex = EmbeddingKeywordExtractor(embedder, maxKeywords: 3);

      final k = (await ex.extract('flutter dart tutorial'))
          .map((e) => e.word)
          .toList();
      expect(k.first, 'flutter');
      expect(k.toSet().containsAll({'flutter', 'dart', 'tutorial'}), isTrue);
    });
  });
}

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:youtube_player/services/ollama_embedder.dart';

void main() {
  test('embedQuery: /api/embed 응답에서 첫 벡터를 돌려준다', () async {
    final client = MockClient((request) async {
      expect(request.url.path, '/api/embed');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['input'], ['hello']);
      return http.Response(
        jsonEncode({
          'embeddings': [
            [1.0, 2.0, 3.0]
          ]
        }),
        200,
      );
    });

    final embedder =
        OllamaEmbedder(baseUrl: 'http://x:11434', client: client);
    expect(await embedder.embedQuery('hello'), [1.0, 2.0, 3.0]);
  });

  test('embedDocuments: 배치 입력 → 배치 벡터', () async {
    final client = MockClient((request) async {
      return http.Response(
        jsonEncode({
          'embeddings': [
            [1.0, 0.0],
            [0.0, 1.0],
          ]
        }),
        200,
      );
    });

    final embedder =
        OllamaEmbedder(baseUrl: 'http://x:11434', client: client);
    final vecs = await embedder.embedDocuments(['a', 'b']);
    expect(vecs, [
      [1.0, 0.0],
      [0.0, 1.0],
    ]);
  });

  test('빈 입력은 호출 없이 빈 결과', () async {
    var called = false;
    final client = MockClient((request) async {
      called = true;
      return http.Response('{}', 200);
    });
    final embedder =
        OllamaEmbedder(baseUrl: 'http://x:11434', client: client);
    expect(await embedder.embedDocuments([]), isEmpty);
    expect(called, isFalse);
  });

  test('비정상 상태코드는 예외', () async {
    final client =
        MockClient((request) async => http.Response('nope', 500));
    final embedder =
        OllamaEmbedder(baseUrl: 'http://x:11434', client: client);
    expect(() => embedder.embedQuery('x'), throwsException);
  });
}

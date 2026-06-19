import 'dart:convert';

import 'package:http/http.dart' as http;

import '../logic/text_embedder.dart';

/// 로컬 Ollama 서버를 통한 임베딩. (추천 2단계 — 개발/검증용)
///
/// 이미 받은 `ollama pull embeddinggemma` 를 `/api/embed` 로 호출한다.
/// 진짜 on-device 는 아니고(PC 로컬 서버), 파이프라인 검증·다국어 확인용.
/// 실기기에선 `--dart-define=OLLAMA_HOST` 로 PC LAN 주소 지정 + Ollama 가
/// `OLLAMA_HOST=0.0.0.0` 으로 떠 있어야 한다.
class OllamaEmbedder implements TextEmbedder {
  final String baseUrl;
  final String model;
  final http.Client _client;

  /// 텍스트→벡터 세션 캐시 (같은 제목/단어 재임베딩 방지 → 지연↓).
  final Map<String, List<double>> _cache = {};

  OllamaEmbedder({
    required this.baseUrl,
    this.model = 'embeddinggemma',
    http.Client? client,
  }) : _client = client ?? http.Client();

  /// 서버 도달 가능 여부(빠른 확인). 모델 로딩과 무관하게 /api/tags 로 점검.
  Future<bool> reachable() async {
    try {
      final res = await _client
          .get(Uri.parse('$baseUrl/api/tags'))
          .timeout(const Duration(seconds: 3));
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Future<List<List<double>>> _embed(List<String> inputs) async {
    // 첫 호출은 모델 로딩이라 느릴 수 있어 타임아웃을 넉넉히.
    final res = await _client
        .post(
          Uri.parse('$baseUrl/api/embed'),
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({'model': model, 'input': inputs}),
        )
        .timeout(const Duration(seconds: 60));
    if (res.statusCode != 200) {
      throw Exception('Ollama embed 실패 (${res.statusCode}): ${res.body}');
    }
    final json = jsonDecode(res.body) as Map<String, dynamic>;
    final embs = json['embeddings'];
    if (embs is! List) throw Exception('Ollama 응답에 embeddings 없음');
    return [
      for (final e in embs)
        [for (final x in e as List) (x as num).toDouble()],
    ];
  }

  @override
  Future<List<double>> embedQuery(String text) async =>
      (await _embedCached([text])).first;

  @override
  Future<List<List<double>>> embedDocuments(List<String> texts) async =>
      texts.isEmpty ? const [] : _embedCached(texts);

  /// 캐시에 없는 텍스트만 묶어서 임베딩하고, 입력 순서대로 결과를 돌려준다.
  Future<List<List<double>>> _embedCached(List<String> texts) async {
    final missing =
        texts.where((t) => !_cache.containsKey(t)).toSet().toList();
    if (missing.isNotEmpty) {
      final vecs = await _embed(missing);
      for (var i = 0; i < missing.length && i < vecs.length; i++) {
        _cache[missing[i]] = vecs[i];
      }
    }
    return [for (final t in texts) _cache[t] ?? const []];
  }

  void dispose() => _client.close();
}

import 'package:flutter_gemma_embedder/flutter_gemma_embedder.dart';

import '../logic/text_embedder.dart';

/// 온디바이스 EmbeddingGemma(300M, 다국어) 임베더. (추천 시스템 2단계)
///
/// `flutter_gemma_embedder` 를 [TextEmbedder] 뒤로 격리한다. 네이티브 동작은
/// 실기기에서만 검증 가능하므로, 초기화 실패/모델 부재 시 상위에서 폴백한다.
///
/// 모델 파일(.tflite, ~190MB)은 앱이 별도로 받아 로컬에 둔다(토큰 불필요).
class GemmaTextEmbedder implements TextEmbedder {
  final EmbeddingModel _model;

  GemmaTextEmbedder._(this._model);

  /// 모델 파일 경로로 임베더를 만들고 초기화한다. 실패하면 예외.
  static Future<GemmaTextEmbedder> create(
    String modelPath, {
    PreferredBackend backend = PreferredBackend.cpu,
  }) async {
    final model = await FlutterGemmaEmbedder.instance.createModel(
      modelPath: modelPath,
      modelType: EmbeddingModelType.embeddingGemma300M,
      dimensions: 768,
      taskType: EmbeddingTaskType.retrieval,
      backend: backend,
    );
    await model.initialize();
    return GemmaTextEmbedder._(model);
  }

  @override
  Future<List<double>> embedQuery(String text) => _model.encodeQuery(text);

  @override
  Future<List<List<double>>> embedDocuments(List<String> texts) =>
      texts.isEmpty ? Future.value(const []) : _model.batchEncode(texts);
}

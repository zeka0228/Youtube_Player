import 'package:flutter/material.dart';
import 'package:youtube_player_iframe/youtube_player_iframe.dart';

import '../config/api_config.dart';
import '../logic/recommendation_engine.dart';
import '../models/recommendations.dart';
import '../models/video.dart';
import '../services/youtube_api.dart';
import '../widgets/player_box.dart';
import '../widgets/video_card.dart';

/// 통합 화면 — 검색·재생·동적 추천을 묶는다. (기술명세서 §2)
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  /// 시작 시 자동 재생할 부트스트랩 검색어 (§11 미결정 → 데모 기본값).
  static const String _bootstrapQuery = 'flutter tutorial';

  late final YoutubeApi _api;
  late final RecommendationEngine _engine;
  late final YoutubePlayerController _controller;
  final TextEditingController _searchField = TextEditingController();

  VideoItem? _current;
  Recommendations _recs = Recommendations.empty;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _api = YoutubeApi();
    _engine = RecommendationEngine(_api);
    _controller = YoutubePlayerController(
      params: const YoutubePlayerParams(
        showFullscreenButton: true,
        showControls: true,
      ),
    );

    if (ApiConfig.hasApiKey) {
      _runSearch(_bootstrapQuery);
    } else {
      _error = 'YT_API_KEY 가 주입되지 않았습니다.\n'
          'flutter run --dart-define=YT_API_KEY=<KEY> 로 실행하세요.';
    }
  }

  @override
  void dispose() {
    _controller.close(); // 메모리 해제 (§4.1, P3)
    _api.dispose();
    _searchField.dispose();
    super.dispose();
  }

  /// 검색어로 첫 영상을 찾아 재생한다.
  Future<void> _runSearch(String query) async {
    final q = query.trim();
    if (q.isEmpty || _busy) return;

    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      final results = await _api.search(q, maxResults: 1);
      if (results.isEmpty) {
        setState(() {
          _busy = false;
          _error = '"$q" 검색 결과가 없습니다.';
        });
        return;
      }
      await _playVideo(results.first);
    } on YoutubeApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    }
  }

  /// 영상을 끊김 없이 전환하고 추천을 동적 갱신한다. (핵심 차별점)
  Future<void> _playVideo(VideoItem video) async {
    _controller.loadVideoById(videoId: video.videoId);
    setState(() {
      _current = video;
      _busy = true;
      _error = null;
    });
    await _refreshRecommendations(video.videoId);
  }

  /// 현재 영상 상세 → 추천 엔진 → 리스트 갱신.
  Future<void> _refreshRecommendations(String videoId) async {
    try {
      final detail = await _api.fetchVideoDetail(videoId);
      final recs =
          detail == null ? Recommendations.empty : await _engine.build(detail);
      if (!mounted) return;
      setState(() {
        _recs = recs;
        _busy = false;
      });
    } on YoutubeApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('YouTube Player — 202310032 임준혁'),
      ),
      body: Column(
        children: [
          PlayerBox(controller: _controller, current: _current),
          _SearchBar(
            controller: _searchField,
            enabled: !_busy && ApiConfig.hasApiKey,
            onSubmit: _runSearch,
          ),
          if (_busy) const LinearProgressIndicator(minHeight: 2),
          Expanded(child: _buildContent()),
        ],
      ),
    );
  }

  Widget _buildContent() {
    if (_error != null) {
      return _ErrorView(
        message: _error!,
        onRetry: ApiConfig.hasApiKey
            ? () => _runSearch(
                _searchField.text.isEmpty ? _bootstrapQuery : _searchField.text)
            : null,
      );
    }

    if (_recs.isEmpty) {
      return Center(
        child: Text(
          _busy ? '불러오는 중…' : '검색어를 입력해 보세요.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        if (_recs.sameChannel.isNotEmpty) ...[
          const _SectionHeader('동일 채널'),
          ..._recs.sameChannel.map(_card),
        ],
        if (_recs.related.isNotEmpty) ...[
          const _SectionHeader('관련 채널'),
          ..._recs.related.map(_card),
        ],
      ],
    );
  }

  Widget _card(VideoItem v) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: VideoCard(
          video: v,
          isPlaying: v.videoId == _current?.videoId,
          onTap: () => _playVideo(v),
        ),
      );
}

/// 상단 검색바.
class _SearchBar extends StatelessWidget {
  final TextEditingController controller;
  final bool enabled;
  final ValueChanged<String> onSubmit;

  const _SearchBar({
    required this.controller,
    required this.enabled,
    required this.onSubmit,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: TextField(
        controller: controller,
        enabled: enabled,
        textInputAction: TextInputAction.search,
        onSubmitted: onSubmit,
        decoration: InputDecoration(
          hintText: '영상 검색',
          prefixIcon: const Icon(Icons.search),
          isDense: true,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          suffixIcon: IconButton(
            icon: const Icon(Icons.arrow_forward),
            onPressed: enabled ? () => onSubmit(controller.text) : null,
          ),
        ),
      ),
    );
  }
}

/// 추천 섹션 헤더 — 좌측 컬러 바 + 굵은 텍스트. (§7)
class _SectionHeader extends StatelessWidget {
  final String title;

  const _SectionHeader(this.title);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
      child: Row(
        children: [
          Container(
            width: 4,
            height: 18,
            decoration: BoxDecoration(
              color: theme.colorScheme.primary,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          Text(title, style: theme.textTheme.titleMedium),
        ],
      ),
    );
  }
}

/// 에러 + 재시도 뷰.
class _ErrorView extends StatelessWidget {
  final String message;
  final VoidCallback? onRetry;

  const _ErrorView({required this.message, this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 40),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            if (onRetry != null) ...[
              const SizedBox(height: 16),
              FilledButton.tonal(
                onPressed: onRetry,
                child: const Text('다시 시도'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

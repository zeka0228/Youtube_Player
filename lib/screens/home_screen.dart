import 'package:flutter/material.dart';
import 'package:youtube_player_iframe/youtube_player_iframe.dart';

import '../config/api_config.dart';
import '../logic/recommendation_engine.dart';
import '../models/recommendations.dart';
import '../models/video.dart';
import '../services/youtube_api.dart';
import '../widgets/player_box.dart';
import '../widgets/video_card.dart';

/// 현재 본문에 무엇을 보여줄지. (변경 C4)
/// - [searchResults]: 검색 결과 목록 (유튜브 검색 화면처럼)
/// - [watching]     : 영상 재생 중 → 추천 동영상 목록
enum _View { searchResults, watching }

/// 통합 화면 — 검색·재생·동적 추천을 묶는다. (기술명세서 §2)
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  /// 시작 시 검색 결과를 채울 부트스트랩 검색어 (§11 미결정 → 데모 기본값).
  static const String _bootstrapQuery = 'flutter tutorial';

  late final YoutubeApi _api;
  late final RecommendationEngine _engine;
  late final YoutubePlayerController _controller;
  final TextEditingController _searchField = TextEditingController();

  /// 쇼츠 판정 상한 길이. 2024년 이후 쇼츠는 최대 3분.
  static const Duration _shortMaxDuration = Duration(minutes: 3);

  VideoItem? _current;
  List<VideoItem> _searchVideos = const [];
  List<VideoItem> _searchShorts = const [];
  Recommendations _recs = Recommendations.empty;
  _View _view = _View.searchResults;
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

  /// 검색어로 영상 목록을 가져와 동영상/쇼츠로 나눠 띄운다. (변경 C4, C5)
  Future<void> _runSearch(String query) async {
    final q = query.trim();
    if (q.isEmpty || _busy) return;

    setState(() {
      _busy = true;
      _error = null;
      _view = _View.searchResults;
    });

    try {
      final results = await _api.search(q, maxResults: 25);
      if (!mounted) return;

      // 메타(길이+종횡비) 보강 (쇼츠 분류용). 실패해도 검색 결과는 그대로 노출.
      var meta = const <String, VideoMeta>{};
      try {
        meta =
            await _api.fetchVideoMeta(results.map((v) => v.videoId).toList());
      } on YoutubeApiException {
        meta = const {};
      }
      if (!mounted) return;

      final videos = <VideoItem>[];
      final shorts = <VideoItem>[];
      for (final v in results) {
        final m = meta[v.videoId];
        final enriched = v.copyWith(
          duration: m?.duration,
          aspectRatio: m?.aspectRatio,
        );
        (_isShort(enriched) ? shorts : videos).add(enriched);
      }

      setState(() {
        _busy = false;
        _searchVideos = videos;
        _searchShorts = shorts;
        _error = results.isEmpty ? '"$q" 검색 결과가 없습니다.' : null;
      });
    } on YoutubeApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    }
  }

  /// 쇼츠 판정: 길이 ≤ 3분 **그리고** 세로 영상(aspectRatio < 1). (변경 C6)
  /// Data API 에 쇼츠 플래그가 없어 길이+종횡비로 근사한다.
  bool _isShort(VideoItem v) {
    final d = v.duration;
    if (d == null || d.inSeconds <= 0) return false;
    return d <= _shortMaxDuration && v.isVertical;
  }

  /// 영상을 끊김 없이 전환하고 추천을 동적 갱신한다. (핵심 차별점)
  Future<void> _playVideo(VideoItem video) async {
    _controller.loadVideoById(videoId: video.videoId);
    setState(() {
      _current = video;
      _view = _View.watching;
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
        // 검색바를 최상단(AppBar 하단)으로 배치. (변경 C4)
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(60),
          child: _SearchBar(
            controller: _searchField,
            enabled: !_busy && ApiConfig.hasApiKey,
            onSubmit: _runSearch,
          ),
        ),
      ),
      body: Column(
        children: [
          // 플레이어는 영상이 선택된 뒤에만 노출 (검색 화면엔 숨김).
          if (_current != null)
            PlayerBox(controller: _controller, current: _current),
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

    if (_view == _View.watching) {
      if (_recs.isEmpty) return _centerMessage();
      return ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          const _SectionHeader('추천 동영상'),
          ..._recs.items.map(_card),
        ],
      );
    }

    // 검색 결과: 동영상 / 쇼츠 분리. (변경 C5)
    if (_searchVideos.isEmpty && _searchShorts.isEmpty) {
      return _centerMessage();
    }
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        if (_searchVideos.isNotEmpty) ...[
          const _SectionHeader('동영상'),
          ..._searchVideos.map(_card),
        ],
        if (_searchShorts.isNotEmpty) ...[
          const _SectionHeader('쇼츠', icon: Icons.bolt),
          ..._searchShorts.map(_card),
        ],
      ],
    );
  }

  Widget _centerMessage() => Center(
        child: Text(
          _busy ? '불러오는 중…' : '검색어를 입력해 보세요.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      );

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

/// 섹션 헤더 — 좌측 컬러 바 + 굵은 텍스트 (+ 선택 아이콘). (§7)
class _SectionHeader extends StatelessWidget {
  final String title;
  final IconData? icon;

  const _SectionHeader(this.title, {this.icon});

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
          if (icon != null) ...[
            const SizedBox(width: 6),
            Icon(icon, size: 18, color: theme.colorScheme.primary),
          ],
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

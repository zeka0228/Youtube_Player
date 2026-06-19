import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:youtube_player_iframe/youtube_player_iframe.dart';

import '../config/api_config.dart';
import '../logic/keyword_extractor.dart';
import '../logic/query_builder.dart';
import '../logic/recommendation_engine.dart';
import '../logic/user_profile.dart';
import '../models/recommendations.dart';
import '../models/video.dart';
import '../services/ollama_embedder.dart';
import '../services/profile_repository.dart';
import '../services/youtube_api.dart';
import '../widgets/video_card.dart';

/// 현재 본문에 무엇을 보여줄지. (변경 C4)
/// - [searchResults]: 검색 결과 목록 (유튜브 검색 화면처럼)
/// - [watching]     : 영상 재생 중 → 추천 동영상 목록
enum _View { searchResults, watching }

/// PiP 모드 상단 컨트롤 바 높이. (WebView 밖이라 탭이 항상 동작)
const double _kPipBarHeight = 38;

/// 통합 화면 — 검색·재생·동적 추천을 묶는다. (기술명세서 §2)
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  /// 시작 시 검색 결과를 채울 부트스트랩 검색어 (§11 미결정 → 데모 기본값).
  static const String _bootstrapQuery = 'flutter tutorial';

  /// 로컬 Ollama 주소. 웹=localhost, 안드로이드 에뮬레이터=10.0.2.2(호스트 PC).
  /// 실기기/오버라이드는 `--dart-define=OLLAMA_HOST=http://<PC_LAN_IP>:11434`.
  static const String _ollamaHost = String.fromEnvironment(
    'OLLAMA_HOST',
    defaultValue:
        kIsWeb ? 'http://localhost:11434' : 'http://10.0.2.2:11434',
  );

  /// Ollama 임베딩 모델 태그(`ollama list` 의 NAME 과 정확히 일치해야 함).
  static const String _ollamaModel =
      String.fromEnvironment('OLLAMA_MODEL', defaultValue: 'embeddinggemma:300m');

  /// 검색 강도/재랭킹 튜닝 — 여기서 한 곳으로 조절. (변경 C10)
  /// 예: maxRepeat 2~3 으로 강한 키워드 강조, minKeywordScore 로 약한 단어 컷.
  static const SearchTuning _tuning = SearchTuning();

  late final YoutubeApi _api;
  late RecommendationEngine _engine; // 임베더 로드 시 재구성될 수 있음.
  late final YoutubePlayerController _controller;
  final TextEditingController _searchField = TextEditingController();
  final UserProfile _profile = UserProfile();
  final ProfileRepository _profileRepo = ProfileRepository();

  /// 쇼츠 판정 상한 길이. 2024년 이후 쇼츠는 최대 3분.
  static const Duration _shortMaxDuration = Duration(minutes: 3);

  VideoItem? _current;
  List<VideoItem> _searchVideos = const [];
  List<VideoItem> _searchShorts = const [];
  Recommendations _recs = Recommendations.empty;
  _View _view = _View.searchResults;
  bool _busy = false;
  String? _error;

  /// 임베딩(2단계) 엔진 활성화 여부 + 로딩 완료 future(첫 추천 전 대기용).
  bool _embeddingActive = false;
  Future<void>? _embedderInit;

  @override
  void initState() {
    super.initState();
    _api = YoutubeApi();
    _engine = RecommendationEngine(
      _api,
      const SimpleKeywordExtractor(),
      _profile,
      tuning: _tuning,
    );
    _controller = YoutubePlayerController(
      params: const YoutubePlayerParams(
        showFullscreenButton: true,
        showControls: true,
      ),
    );

    _loadProfile(); // 저장된 카테고리 추천도/시청 기록 복원.
    _embedderInit = _initEmbedder(); // 모델 있으면 2단계 엔진으로 교체.

    if (ApiConfig.hasApiKey) {
      _runSearch(_bootstrapQuery);
    } else {
      _error = 'YT_API_KEY 가 주입되지 않았습니다.\n'
          'flutter run --dart-define=YT_API_KEY=<KEY> 로 실행하세요.';
    }
  }

  /// 저장된 개인화 프로필을 복원한다. (실패해도 빈 프로필로 시작)
  Future<void> _loadProfile() async {
    final data = await _profileRepo.load();
    if (data != null && mounted) setState(() => _profile.restore(data));
  }

  /// 임베딩 엔진을 준비한다: 로컬 Ollama 서버가 떠 있으면 2단계로 교체,
  /// 없으면 1단계 유지 → 앱은 항상 동작.
  Future<void> _initEmbedder() async {
    try {
      final ollama = OllamaEmbedder(baseUrl: _ollamaHost, model: _ollamaModel);
      // 모델 로딩과 무관하게 서버 도달만 빠르게 확인(첫 임베드는 느릴 수 있음).
      if (!await ollama.reachable()) {
        debugPrint('[embed] Ollama 미도달 ($_ollamaHost) → 1단계 유지');
        return;
      }
      if (!mounted) return;
      debugPrint('[embed] Ollama 연결 ($_ollamaHost, $_ollamaModel) → 임베딩 ON');
      // 모델을 미리 GPU 에 올려둔다(첫 추천의 콜드 로딩 지연 제거). 결과는 버림.
      final warmSw = Stopwatch()..start();
      unawaited(ollama.embedQuery('warmup').then((_) {
        debugPrint('[embed] 워밍업 완료 ${warmSw.elapsedMilliseconds}ms');
      }).catchError((_) {}));
      setState(() {
        _embeddingActive = true;
        _engine = RecommendationEngine(
          _api,
          EmbeddingKeywordExtractor(ollama), // 임베딩 키워드 추출
          _profile,
          embedder: ollama, // 임베딩 관련도
          tuning: _tuning,
        );
      });
    } catch (e) {
      debugPrint('[embed] Ollama 초기화 실패 ($_ollamaHost) → 1단계 유지: $e');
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
      // 임베더 로딩이 끝나길 기다려, 첫 영상부터 임베딩으로 추천(레이스 제거).
      final sw = Stopwatch()..start();
      await _embedderInit;
      final tEmbedderWait = sw.elapsedMilliseconds;
      // videos.list 가 상세를 안 주는 영상(비공개/제한 등)은 탭한 항목으로 폴백.
      final detail = await _api.fetchVideoDetail(videoId) ??
          (_current != null ? _detailFromItem(_current!) : null);
      debugPrint('[rec] ⏱ 임베더대기 ${tEmbedderWait}ms, '
          '상세조회 ${sw.elapsedMilliseconds - tEmbedderWait}ms');
      if (detail == null) {
        debugPrint('[rec] 빈 추천: 상세 없음 + 폴백 항목 없음 (id=$videoId)');
      }
      final recs =
          detail == null ? Recommendations.empty : await _engine.build(detail);
      if (!mounted) return;
      setState(() {
        _recs = recs;
        _busy = false;
      });
      // 엔진이 갱신한 개인화 프로필(카테고리 추천도)을 저장.
      if (detail != null) unawaited(_profileRepo.save(_profile));
    } on YoutubeApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    }
  }

  /// 상세를 못 받은 영상의 추천을 위해, 탭한 항목(검색 결과)으로 최소 상세를 만든다.
  VideoDetail _detailFromItem(VideoItem v) => VideoDetail(
        videoId: v.videoId,
        title: v.title,
        channelId: v.channelId,
        channelTitle: v.channelTitle,
        thumbnailUrl: v.thumbnailUrl,
        publishedAt: v.publishedAt,
      );

  /// PiP 닫기 — 재생을 멈추고 플레이어를 내린다.
  void _closePlayer() {
    _controller.stopVideo(); // 위젯만 제거하면 오디오가 남을 수 있어 명시적 정지.
    setState(() {
      _current = null;
      _recs = Recommendations.empty;
      if (_view == _View.watching) _view = _View.searchResults;
    });
  }

  @override
  Widget build(BuildContext context) {
    final watching = _view == _View.watching;
    final hasVideo = _current != null;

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
      // 단일 플레이어를 Stack 위에 띄우고 watch↔PiP 로 위치/크기만 전환한다.
      // (위젯이 dispose 되지 않아 재생이 끊기지 않음 — 변경 C7)
      body: LayoutBuilder(
        builder: (context, constraints) {
          final fullW = constraints.maxWidth;
          final fullH = constraints.maxHeight;
          final playerFullH = fullW * 9 / 16;
          // PiP 폭 = 화면 폭의 75% (최대 460). 화면 크기에 비례.
          final pipW = (fullW * 0.75).clamp(220.0, 460.0);
          // PiP 카드 = 영상(16:9) + 상단 컨트롤 바.
          final pipH = pipW * 9 / 16 + _kPipBarHeight;
          // PiP 가 떠 있는 동안엔 본문에 플레이어 높이만큼 상단 여백.
          final contentTop = (watching && hasVideo) ? playerFullH : 0.0;
          final pipActive = hasVideo && !watching;
          // PiP 가림 방지용 본문 하단 여백 (pip 높이 + 마진).
          final bottomPad = pipActive ? pipH + 28 : 24.0;

          return Stack(
            children: [
              Positioned(
                top: contentTop,
                left: 0,
                right: 0,
                bottom: 0,
                child: Column(
                  children: [
                    if (_busy) const LinearProgressIndicator(minHeight: 2),
                    Expanded(child: _buildContent(bottomPad: bottomPad)),
                  ],
                ),
              ),
              if (hasVideo)
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeInOut,
                  left: watching ? 0 : (fullW - pipW - 12),
                  top: watching ? 0 : (fullH - pipH - 12),
                  width: watching ? fullW : pipW,
                  height: watching ? playerFullH : pipH,
                  child: _PlayerFrame(
                    player: YoutubePlayer(controller: _controller),
                    pip: !watching,
                    onExpand: () => setState(() => _view = _View.watching),
                    onClose: _closePlayer,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildContent({required double bottomPad}) {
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
      if (_recs.isEmpty) {
        return Center(
          child: Text(
            _busy ? '추천 불러오는 중…' : '이 영상에 대한 추천을 찾지 못했어요.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        );
      }
      return ListView(
        padding: EdgeInsets.only(bottom: bottomPad),
        children: [
          if (_current != null) _CurrentMeta(video: _current!),
          _SectionHeader(
            _embeddingActive ? '추천 동영상 · 임베딩' : '추천 동영상',
            icon: _embeddingActive ? Icons.auto_awesome : null,
          ),
          ..._recs.items.map(_card),
        ],
      );
    }

    // 검색 결과: 동영상 / 쇼츠 분리. (변경 C5)
    if (_searchVideos.isEmpty && _searchShorts.isEmpty) {
      return _centerMessage();
    }
    return ListView(
      padding: EdgeInsets.only(bottom: bottomPad),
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

/// 플레이어 래퍼 — watch 모드는 풀블리드, PiP 모드는 둥근 모서리 + 그림자 +
/// **영상 위쪽 별도 컨트롤 바**(확대/닫기). (변경 C7, BUG-002)
///
/// 컨트롤을 WebView **위에 겹치지 않고** 영상 밖(상단 바)에 두어, 안드로이드
/// 플랫폼 뷰가 터치를 가로채는 문제와 무관하게 버튼이 항상 동작하도록 한다.
/// [player] 는 항상 Column index 1(Expanded) 에 고정 → element 보존(연속 재생).
class _PlayerFrame extends StatelessWidget {
  final Widget player;
  final bool pip;
  final VoidCallback onExpand;
  final VoidCallback onClose;

  const _PlayerFrame({
    required this.player,
    required this.pip,
    required this.onExpand,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(pip ? 10 : 0);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: pip
            ? const [BoxShadow(color: Colors.black54, blurRadius: 8)]
            : null,
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Column(
          children: [
            // 컨트롤 바: PiP 에서만 높이를 가진다. WebView 밖이라 탭 신뢰 가능.
            SizedBox(
              height: pip ? _kPipBarHeight : 0,
              child: pip
                  ? _ControlBar(onExpand: onExpand, onClose: onClose)
                  : null,
            ),
            // PiP 에선 영상 탭이 WebView(일시정지)로 새지 않게 무력화.
            Expanded(child: IgnorePointer(ignoring: pip, child: player)),
          ],
        ),
      ),
    );
  }
}

/// PiP 상단 컨트롤 바 — 바 탭/확대 아이콘 = 전체화면, X = 닫기.
class _ControlBar extends StatelessWidget {
  final VoidCallback onExpand;
  final VoidCallback onClose;

  const _ControlBar({required this.onExpand, required this.onClose});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black87,
      child: InkWell(
        onTap: onExpand,
        child: Row(
          children: [
            const SizedBox(width: 10),
            const Icon(Icons.open_in_full, size: 16, color: Colors.white),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                '탭하여 전체화면',
                style: TextStyle(color: Colors.white70, fontSize: 12),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            IconButton(
              onPressed: onClose,
              icon: const Icon(Icons.close, size: 20, color: Colors.white),
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 44, minHeight: 38),
              tooltip: '닫기',
            ),
          ],
        ),
      ),
    );
  }
}

/// watch 모드 본문 최상단의 현재 영상 제목/채널. (옛 PlayerBox 메타 대체)
class _CurrentMeta extends StatelessWidget {
  final VideoItem video;

  const _CurrentMeta({required this.video});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            video.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            video.channelTitle,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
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

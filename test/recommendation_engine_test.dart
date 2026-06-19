import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:youtube_player/logic/keyword_extractor.dart';
import 'package:youtube_player/logic/recommendation_engine.dart';
import 'package:youtube_player/logic/text_embedder.dart';
import 'package:youtube_player/logic/user_profile.dart';
import 'package:youtube_player/models/video.dart';
import 'package:youtube_player/services/youtube_api.dart';

// 추천 엔진 v2(키워드 검색 + 카테고리 재랭킹)를 네트워크 없이 검증한다.
// MockClient 로 search.list / videos.list 응답을 가짜로 돌려준다.

const _selfChannel = 'CH_SELF';
const _currentVideoId = 'VID_CURRENT';

/// 지정 텍스트→벡터 매핑만 돌려주는 가짜 임베더(미지정은 0벡터).
class _FakeEmbedder implements TextEmbedder {
  final Map<String, List<double>> table;
  const _FakeEmbedder(this.table);

  List<double> _vec(String s) => table[s] ?? const [0.0, 0.0];

  @override
  Future<List<double>> embedQuery(String text) async => _vec(text);

  @override
  Future<List<List<double>>> embedDocuments(List<String> texts) async =>
      [for (final t in texts) _vec(t)];
}

Map<String, dynamic> _searchItem(String videoId, String channelId) => {
      'id': {'videoId': videoId},
      'snippet': {
        'title': 'title $videoId',
        'channelId': channelId,
        'channelTitle': 'channel $channelId',
        'thumbnails': {
          'medium': {'url': 'http://img/$videoId.jpg'}
        },
        'publishedAt': '2024-01-01T00:00:00Z',
      },
    };

/// 검색 풀: 동일 채널 2개 + CH_A 3개 + CH_B 2개 + CH_C 1개 + 현재 영상 1개.
/// 빈도 상위 2개 채널은 CH_A, CH_B → CH_C 는 추천에서 빠져야 한다.
String _searchBody() => jsonEncode({
      'items': [
        _searchItem(_currentVideoId, _selfChannel), // 제외돼야 함
        _searchItem('self1', _selfChannel),
        _searchItem('self2', _selfChannel),
        _searchItem('a1', 'CH_A'),
        _searchItem('a2', 'CH_A'),
        _searchItem('a3', 'CH_A'),
        _searchItem('b1', 'CH_B'),
        _searchItem('b2', 'CH_B'),
        _searchItem('c1', 'CH_C'),
      ],
    });

String _detailBody() => jsonEncode({
      'items': [
        {
          'id': _currentVideoId,
          'snippet': {
            'title': 'Current Video',
            'channelId': _selfChannel,
            'channelTitle': 'Self Channel',
            'thumbnails': {
              'high': {'url': 'http://img/current.jpg'}
            },
            'tags': ['flutter', 'dart', 'mobile'],
            'categoryId': '28',
          },
          'statistics': {'viewCount': '12345'},
        },
      ],
    });

void main() {
  // ApiConfig.hasApiKey 가 false 면 _get 이 던지므로 키를 주입해 테스트한다.
  // (dart-define 없이 돌리는 CI 대비) → 키가 없으면 이 테스트는 스킵.
  final hasKey =
      const String.fromEnvironment('YT_API_KEY', defaultValue: '').isNotEmpty;

  test('VideoItem.fromSearchJson 은 채널/비디오 결과를 구분한다', () {
    final video = VideoItem.fromSearchJson(_searchItem('x', 'CH_A'));
    expect(video, isNotNull);
    expect(video!.videoId, 'x');
    expect(video.channelId, 'CH_A');

    // id.videoId 가 없으면(채널 결과) null.
    final channelResult = VideoItem.fromSearchJson({
      'id': {'channelId': 'CH_A'},
      'snippet': {'title': 't'},
    });
    expect(channelResult, isNull);
  });

  test('VideoItem 은 HTML 엔티티를 디코딩한다', () {
    final video = VideoItem.fromSearchJson({
      'id': {'videoId': 'x'},
      'snippet': {'title': 'Tom &amp; Jerry &#39;99&quot;'},
    });
    expect(video!.title, 'Tom & Jerry \'99"');
  });

  test('VideoItem.parseIsoDuration 은 ISO8601 기간을 파싱한다', () {
    expect(VideoItem.parseIsoDuration('PT45S'), const Duration(seconds: 45));
    expect(VideoItem.parseIsoDuration('PT1M30S'),
        const Duration(minutes: 1, seconds: 30));
    expect(VideoItem.parseIsoDuration('PT1H2M3S'),
        const Duration(hours: 1, minutes: 2, seconds: 3));
    expect(VideoItem.parseIsoDuration(null), isNull);
    expect(VideoItem.parseIsoDuration('garbage'), isNull);
  });

  test('VideoItem.durationLabel 은 m:ss / h:mm:ss 로 포맷한다', () {
    VideoItem v(Duration d) => VideoItem(
          videoId: 'x',
          title: 't',
          channelId: 'c',
          channelTitle: 'ct',
          thumbnailUrl: '',
          duration: d,
        );
    expect(v(const Duration(seconds: 45)).durationLabel, '0:45');
    expect(v(const Duration(minutes: 1, seconds: 5)).durationLabel, '1:05');
    expect(v(const Duration(hours: 1, minutes: 2, seconds: 3)).durationLabel,
        '1:02:03');
  });

  test('VideoDetail.fromJson 은 태그와 조회수를 파싱한다', () {
    final detail = VideoDetail.fromJson(
      (jsonDecode(_detailBody())['items'] as List).first
          as Map<String, dynamic>,
    );
    expect(detail!.tags, ['flutter', 'dart', 'mobile']);
    expect(detail.viewCount, 12345);
    expect(detail.categoryId, '28');
  });

  test(
    'RecommendationEngine v2: 현재 영상 제외 + 카테고리 추천도로 재랭킹',
    () async {
      // 후보 5개 c0..c4 (검색 순위 순). c3 만 카테고리 A, 나머지는 B.
      // 현재 영상 카테고리도 A → 시청 기록으로 A 추천도가 올라가
      // 검색 4번째였던 c3 가 위로 끌어올려져야 한다.
      String searchBody() => jsonEncode({
            'items': [
              _searchItem(_currentVideoId, _selfChannel), // 제외돼야 함
              _searchItem('c0', 'CH'),
              _searchItem('c1', 'CH'),
              _searchItem('c2', 'CH'),
              _searchItem('c3', 'CH'),
              _searchItem('c4', 'CH'),
            ],
          });
      String categoriesBody() => jsonEncode({
            'items': [
              {'id': 'c0', 'snippet': {'categoryId': 'B'}},
              {'id': 'c1', 'snippet': {'categoryId': 'B'}},
              {'id': 'c2', 'snippet': {'categoryId': 'B'}},
              {'id': 'c3', 'snippet': {'categoryId': 'A'}},
              {'id': 'c4', 'snippet': {'categoryId': 'B'}},
            ],
          });

      final client = MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/search')) return http.Response(searchBody(), 200);
        if (path.endsWith('/videos')) {
          return http.Response(categoriesBody(), 200);
        }
        return http.Response('not found', 404);
      });

      final api = YoutubeApi(client: client);
      final profile = UserProfile();
      final engine =
          RecommendationEngine(api, const SimpleKeywordExtractor(), profile);

      const current = VideoDetail(
        videoId: _currentVideoId,
        title: 'Flutter state management tutorial',
        channelId: _selfChannel,
        channelTitle: 'Self',
        thumbnailUrl: '',
        tags: ['flutter'],
        categoryId: 'A',
      );

      final recs = await engine.build(current);
      final ids = recs.items.map((v) => v.videoId).toList();

      // 현재 영상 제외.
      expect(ids, isNot(contains(_currentVideoId)));
      expect(ids.toSet(), {'c0', 'c1', 'c2', 'c3', 'c4'});

      // 카테고리 A(c3)가 검색 순위 4번째에서 2번째로 끌어올려짐.
      expect(ids[1], 'c3', reason: '카테고리 추천도가 c3 를 상위로 올려야 함');
      expect(ids.indexOf('c3'), lessThan(ids.indexOf('c1')));

      // 프로필에 현재 카테고리(A) 시청이 기록됨.
      expect(profile.affinity('A'), greaterThan(0));
    },
    skip: hasKey ? false : 'YT_API_KEY 미주입 — _get 가 키를 요구하므로 스킵',
  );

  test(
    'RecommendationEngine: 임베딩 관련도가 검색 순위를 뒤집는다 (C9)',
    () async {
      // 후보 c0,c1,c2 (검색 순위 순), 모두 같은 카테고리 X → affinity 동일.
      // 임베딩상 c1(검색 2위)만 현재 영상과 동일 방향 → 관련도 최고 → 1위로.
      String searchBody() => jsonEncode({
            'items': [
              _searchItem('c0', 'CH'),
              _searchItem('c1', 'CH'),
              _searchItem('c2', 'CH'),
            ],
          });
      String categoriesBody() => jsonEncode({
            'items': [
              {'id': 'c0', 'snippet': {'categoryId': 'X'}},
              {'id': 'c1', 'snippet': {'categoryId': 'X'}},
              {'id': 'c2', 'snippet': {'categoryId': 'X'}},
            ],
          });

      final client = MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/search')) return http.Response(searchBody(), 200);
        if (path.endsWith('/videos')) {
          return http.Response(categoriesBody(), 200);
        }
        return http.Response('not found', 404);
      });

      // 제목→벡터: 현재='cur'=[1,0]. c1 제목만 [1,0](동일), c0/c2 는 [0,1](직교).
      const embedder = _FakeEmbedder({
        'cur': [1, 0],
        'title c0': [0, 1],
        'title c1': [1, 0],
        'title c2': [0, 1],
      });

      final api = YoutubeApi(client: client);
      final engine = RecommendationEngine(
        api,
        const SimpleKeywordExtractor(),
        UserProfile(),
        embedder: embedder,
      );

      const current = VideoDetail(
        videoId: _currentVideoId,
        title: 'cur',
        channelId: _selfChannel,
        channelTitle: 'Self',
        thumbnailUrl: '',
        categoryId: 'X',
      );

      final recs = await engine.build(current);
      final ids = recs.items.map((v) => v.videoId).toList();

      // 검색 2위였던 c1 이 임베딩 관련도로 1위가 됨.
      expect(ids.first, 'c1');
    },
    skip: hasKey ? false : 'YT_API_KEY 미주입 — _get 가 키를 요구하므로 스킵',
  );

  test(
    'RecommendationEngine: 검색 0건이면 쿼리를 넓혀 재검색 (BUG-003)',
    () async {
      var searchCalls = 0;
      final client = MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/search')) {
          searchCalls++;
          // 1차(전체 키워드)=0건, 2차(넓힌 쿼리)=후보 반환.
          final items = searchCalls == 1
              ? const []
              : [_searchItem('c1', 'CH'), _searchItem('c2', 'CH')];
          return http.Response(jsonEncode({'items': items}), 200);
        }
        if (path.endsWith('/videos')) {
          return http.Response(
            jsonEncode({
              'items': [
                {'id': 'c1', 'snippet': {'categoryId': 'X'}},
                {'id': 'c2', 'snippet': {'categoryId': 'X'}},
              ],
            }),
            200,
          );
        }
        return http.Response('not found', 404);
      });

      final engine = RecommendationEngine(
        YoutubeApi(client: client),
        const SimpleKeywordExtractor(),
        UserProfile(),
      );
      const current = VideoDetail(
        videoId: 'cur',
        title: 'Alpha Bravo Charlie',
        channelId: 'CH',
        channelTitle: 'x',
        thumbnailUrl: '',
        categoryId: 'X',
      );

      final recs = await engine.build(current);
      expect(searchCalls, 2, reason: '전체 키워드 0건 → 넓힌 쿼리로 재검색');
      expect(recs.items.map((v) => v.videoId).toSet(), {'c1', 'c2'});
    },
    skip: hasKey ? false : 'YT_API_KEY 미주입 — _get 가 키를 요구하므로 스킵',
  );

  test(
    'RecommendationEngine: 최대 10개 + 동일 채널 2개 섞기',
    () async {
      final selfIds = ['s1', 's2', 's3'];
      final otherIds = List.generate(12, (i) => 'o$i');
      final allIds = [...selfIds, ...otherIds];

      String searchBody() => jsonEncode({
            'items': [
              for (final id in selfIds) _searchItem(id, 'SELF'),
              for (final id in otherIds) _searchItem(id, 'OTH'),
            ],
          });
      String categoriesBody() => jsonEncode({
            'items': [
              for (final id in allIds)
                {'id': id, 'snippet': {'categoryId': 'X'}},
            ],
          });

      final client = MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/search')) return http.Response(searchBody(), 200);
        if (path.endsWith('/videos')) {
          return http.Response(categoriesBody(), 200);
        }
        return http.Response('not found', 404);
      });

      final engine = RecommendationEngine(
        YoutubeApi(client: client),
        const SimpleKeywordExtractor(),
        UserProfile(),
      );
      const current = VideoDetail(
        videoId: 'cur',
        title: 'cur',
        channelId: 'SELF',
        channelTitle: 'Self',
        thumbnailUrl: '',
        categoryId: 'X',
      );

      final recs = await engine.build(current);
      final items = recs.items;

      // 최대 10개로 컷.
      expect(items.length, 10);
      // 동일 채널(SELF)이 정확히 2개 섞임.
      final selfCount = items.where((v) => v.channelId == 'SELF').length;
      expect(selfCount, 2);
      // 나머지는 다른 채널.
      expect(items.where((v) => v.channelId == 'OTH').length, 8);
    },
    skip: hasKey ? false : 'YT_API_KEY 미주입 — _get 가 키를 요구하므로 스킵',
  );

  test(
    'YoutubeApi: 같은 검색어/영상 재요청은 캐시 히트 → 네트워크 1회만 (§6.2)',
    () async {
      var searchHits = 0;
      var videosHits = 0;
      final client = MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/search')) {
          searchHits++;
          return http.Response(_searchBody(), 200);
        }
        if (path.endsWith('/videos')) {
          videosHits++;
          return http.Response(_detailBody(), 200);
        }
        return http.Response('not found', 404);
      });

      final api = YoutubeApi(client: client);

      await api.search('flutter');
      await api.search('flutter'); // 캐시 히트 → 호출 X
      expect(searchHits, 1, reason: '동일 검색어 100유닛 재호출 방지');

      await api.fetchVideoDetail(_currentVideoId);
      await api.fetchVideoDetail(_currentVideoId); // 캐시 히트
      expect(videosHits, 1, reason: '동일 영상 상세 재호출 방지');

      // clearCache 후엔 다시 호출.
      api.clearCache();
      await api.search('flutter');
      expect(searchHits, 2);
    },
    skip: hasKey ? false : 'YT_API_KEY 미주입 — _get 가 키를 요구하므로 스킵',
  );

  test(
    'fetchVideoMeta: 길이 + embedHtml 종횡비 파싱 → 가로/세로 구분 (C6)',
    () async {
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/videos')) {
          return http.Response(
            jsonEncode({
              'items': [
                {
                  'id': 'land',
                  'contentDetails': {'duration': 'PT10M'},
                  'player': {
                    'embedHtml':
                        '<iframe width="320" height="180" src="x"></iframe>'
                  },
                },
                {
                  'id': 'vert',
                  'contentDetails': {'duration': 'PT0M45S'},
                  'player': {
                    'embedHtml':
                        '<iframe width="320" height="569" src="x"></iframe>'
                  },
                },
              ],
            }),
            200,
          );
        }
        return http.Response('not found', 404);
      });

      final api = YoutubeApi(client: client);
      final meta = await api.fetchVideoMeta(['land', 'vert']);

      expect(meta['land']!.duration, const Duration(minutes: 10));
      expect(meta['land']!.aspectRatio! > 1, isTrue); // 가로
      expect(meta['vert']!.duration, const Duration(seconds: 45));
      expect(meta['vert']!.aspectRatio! < 1, isTrue); // 세로
    },
    skip: hasKey ? false : 'YT_API_KEY 미주입 — _get 가 키를 요구하므로 스킵',
  );
}

import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:youtube_player/logic/recommendation_engine.dart';
import 'package:youtube_player/models/video.dart';
import 'package:youtube_player/services/youtube_api.dart';

// 명세서 §4.3 의 분류 로직을 네트워크 없이 검증한다.
// MockClient 로 search.list / videos.list 응답을 가짜로 돌려준다.

const _selfChannel = 'CH_SELF';
const _currentVideoId = 'VID_CURRENT';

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
  });

  test(
    'RecommendationEngine: 동일 채널 분리 + 빈도 상위 2채널만 추천 + 현재 영상 제외',
    () async {
      final client = MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/search')) {
          return http.Response(_searchBody(), 200);
        }
        if (path.endsWith('/videos')) {
          return http.Response(_detailBody(), 200);
        }
        return http.Response('not found', 404);
      });

      final api = YoutubeApi(client: client);
      // shuffle 결정성 위해 고정 시드.
      final engine = RecommendationEngine(api, random: Random(0));

      final detail = await api.fetchVideoDetail(_currentVideoId);
      final recs = await engine.build(detail!);

      final ids = recs.items.map((v) => v.videoId).toSet();
      final channels = recs.items.map((v) => v.channelId).toSet();

      // 병합 리스트: 동일 채널(self1,self2) + 빈도 상위 2채널(CH_A,CH_B).
      expect(ids, {'self1', 'self2', 'a1', 'a2', 'a3', 'b1', 'b2'});
      expect(recs.items.length, 7);

      // 채널은 self + CH_A + CH_B 만. CH_C(빈도 1) 는 빠짐.
      expect(channels, {_selfChannel, 'CH_A', 'CH_B'});

      // 현재 영상은 추천에 없어야 함.
      expect(ids, isNot(contains(_currentVideoId)));

      // 병합은 인터리브 → 맨 앞은 동일 채널(self) 로 시작.
      expect(recs.items.first.channelId, _selfChannel);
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

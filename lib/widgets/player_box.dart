import 'package:flutter/material.dart';
import 'package:youtube_player_iframe/youtube_player_iframe.dart';

import '../models/video.dart';

/// 상단 고정 플레이어 + 영상 제목/채널 메타 헤더. (기술명세서 §2.2)
///
/// `YoutubePlayer` 6.x 는 전체화면을 내부(OverlayPortal)에서 처리하므로
/// 별도 Scaffold 래퍼가 필요 없다. 컨트롤러 수명과 `loadVideoById` 전환은
/// 상위(HomeScreen)가 관리한다.
class PlayerBox extends StatelessWidget {
  /// 재생을 구동하는 컨트롤러.
  final YoutubePlayerController controller;

  /// 현재 재생 중인 영상. 로딩 전이면 null.
  final VideoItem? current;

  const PlayerBox({
    super.key,
    required this.controller,
    this.current,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final video = current;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AspectRatio(
          aspectRatio: 16 / 9,
          child: YoutubePlayer(controller: controller),
        ),
        if (video != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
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
          ),
      ],
    );
  }
}

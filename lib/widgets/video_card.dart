import 'package:flutter/material.dart';

import '../models/video.dart';

/// 추천 리스트의 영상 1건을 표시하는 다크 카드.
///
/// [isPlaying] 이면 현재 재생 중임을 하이라이트한다.
class VideoCard extends StatelessWidget {
  final VideoItem video;
  final bool isPlaying;
  final VoidCallback onTap;

  const VideoCard({
    super.key,
    required this.video,
    required this.onTap,
    this.isPlaying = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final highlight = theme.colorScheme.primary;

    return Card(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: isPlaying
            ? BorderSide(color: highlight, width: 2)
            : BorderSide.none,
      ),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: [
              _Thumbnail(
                url: video.thumbnailUrl,
                durationLabel: video.durationLabel,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      video.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      video.channelTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (isPlaying)
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Icon(Icons.equalizer, color: highlight, size: 20),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Thumbnail extends StatelessWidget {
  final String url;

  /// 우하단에 표시할 길이 라벨. 빈 문자열이면 표시 안 함.
  final String durationLabel;

  const _Thumbnail({required this.url, this.durationLabel = ''});

  @override
  Widget build(BuildContext context) {
    const width = 120.0;
    const height = 68.0; // 16:9
    final placeholderColor =
        Theme.of(context).colorScheme.surfaceContainerHighest;

    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: width,
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (url.isEmpty)
              Container(
                color: placeholderColor,
                child: const Icon(Icons.movie_outlined),
              )
            else
              Image.network(
                url,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stack) => Container(
                  color: placeholderColor,
                  child: const Icon(Icons.broken_image_outlined),
                ),
              ),
            if (durationLabel.isNotEmpty)
              Positioned(
                right: 4,
                bottom: 4,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.8),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    durationLabel,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

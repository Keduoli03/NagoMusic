import 'package:flutter/material.dart';

import '../../app/theme/app_icon_size.dart';
import '../../app/theme/tokens.dart';

class PlaybackModeButton extends StatelessWidget {
  final bool isSequential;
  final int count;
  final VoidCallback onPlay;
  final VoidCallback? onDoubleTap;
  final VoidCallback onToggleMode;

  const PlaybackModeButton({
    super.key,
    required this.isSequential,
    required this.count,
    required this.onPlay,
    this.onDoubleTap,
    required this.onToggleMode,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onPlay,
      onDoubleTap: onDoubleTap,
      onLongPress: onToggleMode,
      borderRadius: AppRadii.rPill,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: AppIconSize.tapTarget),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isSequential ? AppIcons.playlist : AppIcons.shuffle,
              size: AppIconSize.row,
            ),
            const SizedBox(width: AppSpacing.xs),
            Flexible(
              child: Text(
                '${isSequential ? '顺序播放' : '随机播放'} ($count)',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

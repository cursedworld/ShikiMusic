import 'package:flutter/material.dart';

import '../localization.dart';
import '../track_search.dart';

class TrackSearchDialog extends StatelessWidget {
  const TrackSearchDialog({super.key, required this.results});

  final List<TrackSearchResult> results;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(tr('search_youtube_results')),
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      constraints: const BoxConstraints(maxWidth: 520),
      contentPadding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      content: SizedBox(
        width: 480,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Text(tr('search_youtube_choose')),
            ),
            const Divider(height: 8),
            for (final result in results)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, result),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 11,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      result.title,
                      style: theme.textTheme.titleSmall,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (result.channel.isNotEmpty ||
                        result.durationSeconds != null)
                      Text(
                        [
                          if (result.channel.isNotEmpty) result.channel,
                          if (result.durationSeconds case final seconds?)
                            _formatDuration(seconds),
                        ].join(' · '),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('cancel')),
        ),
      ],
    );
  }

  String _formatDuration(int seconds) {
    final duration = Duration(seconds: seconds);
    return [
      if (duration.inHours > 0) '${duration.inHours}',
      (duration.inMinutes % 60).toString().padLeft(
        duration.inHours > 0 ? 2 : 1,
        '0',
      ),
      (seconds % 60).toString().padLeft(2, '0'),
    ].join(':');
  }
}

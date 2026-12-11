import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../cover_processing.dart' show coverThumbnail;
import '../downloaded_only.dart';
import '../globals.dart' show getPictureProvider;
import '../localization.dart';
import '../server_config.dart';
import 'tooltip_labels.dart';

const _coverSize = 120.0;
const _itemGap = 14.0;
const _itemExtent = _coverSize + _itemGap;
const _railPadding = EdgeInsets.symmetric(horizontal: 20);
const _coverCaptionGap = 6.0;
const _titleSize = 12.0;
const _countSize = 10.0;
const _captionLineHeight = 1.25;

class ArtistAlbumRail extends StatefulWidget {
  const ArtistAlbumRail({
    super.key,
    required this.albums,
    required this.trackCount,
    required this.selectedAlbumId,
    required this.accent,
    required this.onSelect,
  });

  final List<Map<String, dynamic>> albums;
  final int trackCount;
  final int? selectedAlbumId;
  final Color accent;
  final ValueChanged<int?> onSelect;

  @override
  State<ArtistAlbumRail> createState() => _ArtistAlbumRailState();
}

class _ArtistAlbumRailState extends State<ArtistAlbumRail> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _turnPage(int direction) {
    if (!_scroll.hasClients || !_scroll.position.hasContentDimensions) return;
    final position = _scroll.position;
    final pageItems = math.max(
      1,
      ((position.viewportDimension - _railPadding.horizontal) / _itemExtent)
          .floor(),
    );
    final target = (position.pixels + direction * pageItems * _itemExtent)
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if (MediaQuery.disableAnimationsOf(context)) {
      _scroll.jumpTo(target);
    } else {
      unawaited(
        _scroll.animateTo(
          target,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  Widget _arrow(int direction, {required bool enabled}) => IconButton(
    icon: Icon(
      direction < 0 ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
    ),
    tooltip: tr(
      direction < 0 ? 'artist_previous_albums' : 'artist_next_albums',
    ),
    visualDensity: VisualDensity.compact,
    iconSize: 22,
    color: Colors.white70,
    disabledColor: Colors.white24,
    onPressed: enabled ? () => _turnPage(direction) : null,
  ).keepTooltipLabel();

  @override
  Widget build(BuildContext context) {
    final desktop = switch (Theme.of(context).platform) {
      TargetPlatform.windows ||
      TargetPlatform.linux ||
      TargetPlatform.macOS => true,
      _ => false,
    };
    final scaler = MediaQuery.textScalerOf(context);
    final height = math.max(
      170.0,
      _coverSize +
          _coverCaptionGap +
          (2 * scaler.scale(_titleSize) + scaler.scale(_countSize)) *
              _captionLineHeight +
          2,
    );
    final count = widget.albums.length + 1;

    return LayoutBuilder(
      builder: (context, constraints) {
        // Fixed item extents make the end known before the last card is built.
        final maxOffset =
            _railPadding.horizontal +
            count * _itemExtent -
            constraints.maxWidth;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 20, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        tr('artist_albums'),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                  if (desktop && maxOffset > 0.5)
                    ListenableBuilder(
                      listenable: _scroll,
                      builder: (context, _) {
                        final offset = _scroll.hasClients
                            ? _scroll.offset
                            : 0.0;
                        return Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _arrow(-1, enabled: offset > 0.5),
                            _arrow(1, enabled: offset < maxOffset - 0.5),
                          ],
                        );
                      },
                    ),
                ],
              ),
            ),
            SizedBox(
              height: height,
              child: ListView.builder(
                controller: _scroll,
                primary: false,
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                padding: _railPadding,
                itemExtent: _itemExtent,
                itemCount: count,
                itemBuilder: (context, index) {
                  final album = index == 0 ? null : widget.albums[index - 1];
                  final id = album?['id'] as int?;
                  final selected = widget.selectedAlbumId == id;
                  return Padding(
                    padding: const EdgeInsets.only(right: _itemGap),
                    child: GestureDetector(
                      key: ValueKey('artist_album_$id'),
                      onTap: () => widget.onSelect(id),
                      child: album == null
                          ? _allTracksCard(selected)
                          : _AlbumCard(
                              album: album,
                              selected: selected,
                              accent: widget.accent,
                            ),
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _allTracksCard(bool selected) => Container(
    decoration: BoxDecoration(
      color: selected
          ? widget.accent.withValues(alpha: 0.10)
          : Colors.white.withValues(alpha: 0.05),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: selected ? widget.accent : Colors.white12),
    ),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(
          Icons.library_music,
          color: selected ? widget.accent : Colors.white54,
          size: 38,
        ),
        const SizedBox(height: 8),
        Text(
          tr('artist_all_tracks'),
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: selected ? Colors.white : Colors.white70,
            fontWeight: selected ? FontWeight.bold : FontWeight.normal,
            fontSize: _titleSize,
            height: _captionLineHeight,
          ),
        ),
        _TrackCount(widget.trackCount),
      ],
    ),
  );
}

class _AlbumCard extends StatelessWidget {
  const _AlbumCard({
    required this.album,
    required this.selected,
    required this.accent,
  });

  final Map<String, dynamic> album;
  final bool selected;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final coverUrl = album['cover']?.toString();
    final tracks = album['tracks'] as List<dynamic>? ?? [];
    final ImageProvider? cover = coverUrl == null || coverUrl.isEmpty
        ? null
        : tracks.isNotEmpty
        ? getPictureProvider(tracks.first)
        : downloadedOnly.value
        ? null
        : NetworkImage(
            coverUrl.startsWith('http')
                ? coverUrl
                : configuredServerUri(coverUrl).toString(),
          );
    final radius = BorderRadius.circular(10);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: radius,
          child: Container(
            height: _coverSize,
            decoration: BoxDecoration(
              border: Border.all(
                color: selected ? accent : Colors.white12,
                width: selected ? 2 : 1,
              ),
              borderRadius: radius,
              color: Colors.white10,
              image: cover == null
                  ? null
                  : DecorationImage(
                      image: coverThumbnail(context, cover, _coverSize),
                      fit: BoxFit.cover,
                    ),
            ),
            child: cover == null
                ? const Icon(Icons.album, color: Colors.white38, size: 40)
                : null,
          ),
        ),
        const SizedBox(height: _coverCaptionGap),
        Text(
          album['title'] ?? '',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: selected ? accent : Colors.white,
            fontWeight: selected ? FontWeight.bold : FontWeight.w500,
            fontSize: _titleSize,
            height: _captionLineHeight,
          ),
        ),
        _TrackCount(tracks.length),
      ],
    );
  }
}

class _TrackCount extends StatelessWidget {
  const _TrackCount(this.count);

  final int count;

  @override
  Widget build(BuildContext context) => Text(
    '$count ${tr('artist_tracks_count')}',
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: const TextStyle(
      color: Colors.white38,
      fontSize: _countSize,
      height: _captionLineHeight,
    ),
  );
}

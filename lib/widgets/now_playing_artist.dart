import 'package:flutter/material.dart';

import '../localization.dart';
import '../music_import.dart';
import '../track_details.dart';

typedef _ArtistCredit = ({int? id, String name});

class NowPlayingArtist extends StatelessWidget {
  const NowPlayingArtist({
    super.key,
    required this.track,
    required this.onOpen,
    required this.fontSize,
  }) : _desktop = false;

  const NowPlayingArtist.desktop({
    super.key,
    required this.track,
    required this.onOpen,
    required this.fontSize,
  }) : _desktop = true;

  final dynamic track;
  final void Function(int id, String name) onOpen;
  final double fontSize;
  final bool _desktop;

  static const _corners = BorderRadius.all(Radius.circular(4));

  Iterable<_ArtistCredit> _credits() sync* {
    if (trackDetailsPatch(track)?.artist != null) return;
    final ids = <int>{};
    for (final entry in trackArtistEntries(track)) {
      final name = entry['name']?.toString().trim() ?? '';
      if (name.isEmpty) continue;
      final id = int.tryParse(entry['id']?.toString() ?? '');
      if (id == null || id == 0) {
        if (_desktop) yield (id: null, name: name);
      } else if (ids.add(id)) {
        yield (id: id, name: name);
      }
    }
  }

  Text _name(String name, TextStyle style) => Text(
    name,
    style: style,
    textAlign: _desktop ? TextAlign.center : TextAlign.start,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
  );

  Widget _tapTarget(Widget child) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 24, minWidth: 24),
    child: Align(
      alignment: _desktop ? Alignment.center : AlignmentDirectional.centerStart,
      widthFactor: 1,
      heightFactor: 1,
      child: child,
    ),
  );

  Widget _link(int id, String name, Text text) => Semantics(
    container: _desktop,
    link: true,
    hint: tr('artist_open_page'),
    child: InkWell(
      borderRadius: _corners,
      mouseCursor: _desktop ? SystemMouseCursors.basic : null,
      hoverColor: _desktop ? Colors.transparent : null,
      highlightColor: _desktop ? Colors.transparent : null,
      splashFactory: _desktop ? NoSplash.splashFactory : null,
      onTap: () => onOpen(id, name),
      child: _tapTarget(text),
    ),
  );

  Widget _desktopLinks(List<_ArtistCredit> credits, TextStyle style) {
    final names = {
      for (final credit in credits)
        if (credit.id != null) credit.name,
    };
    final distinct = [
      for (final credit in credits)
        if (credit.id != null || names.add(credit.name)) credit,
    ];
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 4,
      children: [
        for (final (index, (id: id, name: name)) in distinct.indexed)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: id == null
                    ? _name(name, style)
                    : _link(id, name, _name(name, style)),
              ),
              if (index < distinct.length - 1)
                ExcludeSemantics(child: Text(',', style: style)),
            ],
          ),
      ],
    );
  }

  Widget _mobilePicker(List<_ArtistCredit> credits, Text text) {
    if (credits.length == 1) {
      final artist = credits.single;
      return _link(artist.id!, artist.name, text);
    }
    return Semantics(
      button: true,
      hint: tr('artist_choose'),
      child: PopupMenuButton<_ArtistCredit>(
        tooltip: '',
        borderRadius: _corners,
        onSelected: (artist) => onOpen(artist.id!, artist.name),
        itemBuilder: (context) => [
          for (final artist in credits)
            PopupMenuItem(
              value: artist,
              child: Text(
                artist.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        child: _tapTarget(text),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final credits = _credits().toList();
    final alias = catalogArtistCredit(track);
    final hasLinks = credits.any((credit) => credit.id != null);
    final style = TextStyle(
      color: hasLinks ? Colors.white70 : Colors.white54,
      fontSize: fontSize,
    );
    if (!hasLinks) return _name(trackDisplayArtist(track), style);
    if (_desktop && alias != null) {
      // An edited credit does not define which words belong to which ID.
      final credit = credits.singleOrNull;
      return credit?.id == null
          ? _name(alias, style)
          : Material(
              type: MaterialType.transparency,
              child: _link(credit!.id!, credit.name, _name(alias, style)),
            );
    }
    return Material(
      type: MaterialType.transparency,
      child: _desktop
          ? _desktopLinks(credits, style)
          : _mobilePicker(credits, _name(trackDisplayArtist(track), style)),
    );
  }
}

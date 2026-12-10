//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

part of 'spotify_car_thing.dart';

class SpotifyHomeWidget extends StatefulWidget {
  final DaemonService daemonService;
  final VoidCallback onTap;

  const SpotifyHomeWidget({
    super.key,
    required this.daemonService,
    required this.onTap,
  });

  @override
  State<SpotifyHomeWidget> createState() => _SpotifyHomeWidgetState();
}

class _SpotifyHomeWidgetState extends State<SpotifyHomeWidget> {
  late MediaState _media;
  StreamSubscription<MediaState>? _mediaSubscription;

  @override
  void initState() {
    super.initState();
    _media = widget.daemonService.currentMedia;
    _mediaSubscription = widget.daemonService.mediaEvents.listen((media) {
      if (mounted) {
        setState(() {
          _media = media;
        });
      }
    });
  }

  @override
  void dispose() {
    _mediaSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final configured = _media.isConfigured;
    final hasActiveTrack =
        configured &&
        _media.title != 'No Media Playing' &&
        _media.title.isNotEmpty;
    final title = !configured
        ? 'Spotify'
        : (hasActiveTrack ? _media.title : 'Spotify');
    final subtitle = !configured
        ? 'Tap to configure'
        : (hasActiveTrack ? _media.artist : 'Tap to browse');
    final radius = BorderRadius.circular(20);

    return Material(
      color: scheme.surfaceContainerHigh.withValues(alpha: 0.9),
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(
          color: hasActiveTrack
              ? _spotifyGreen.withValues(alpha: 0.45)
              : scheme.outlineVariant.withValues(alpha: 0.5),
          width: 1.2,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: radius,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Container(
                  width: 36,
                  height: 36,
                  color: scheme.surfaceContainerHighest,
                  child:
                      _media.albumArtUrl != null &&
                          _media.albumArtUrl!.isNotEmpty
                      ? Image.network(
                          _media.albumArtUrl!,
                          fit: BoxFit.cover,
                          cacheWidth: 96,
                          filterQuality: FilterQuality.low,
                          errorBuilder: (_, __, ___) => const Icon(
                            Icons.music_note,
                            size: 18,
                            color: _spotifyGreen,
                          ),
                        )
                      : const Icon(
                          Icons.music_note,
                          size: 18,
                          color: _spotifyGreen,
                        ),
                ),
              ),
              const SizedBox(width: 10),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 170),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: scheme.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                onPressed: configured
                    ? () => widget.daemonService.togglePlayback()
                    : widget.onTap,
                tooltip: configured
                    ? (_media.isPlaying ? 'Pause' : 'Play')
                    : 'Configure Spotify',
                icon: Icon(
                  configured
                      ? (_media.isPlaying ? Icons.pause : Icons.play_arrow)
                      : Icons.settings_outlined,
                  size: 20,
                ),
                style: IconButton.styleFrom(
                  backgroundColor: scheme.surfaceContainerHighest,
                  foregroundColor: _spotifyGreen,
                  minimumSize: const Size(48, 48),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

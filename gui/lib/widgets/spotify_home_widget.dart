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
    final configured = _media.isConfigured;
    final hasActiveTrack = configured &&
        _media.title != 'No Media Playing' &&
        _media.title.isNotEmpty;
    final title = !configured
        ? 'Spotify'
        : (hasActiveTrack ? _media.title : 'Spotify Car Thing');
    final subtitle = !configured
        ? 'Tap to configure'
        : (hasActiveTrack ? _media.artist : 'Tap to open player');

    return GestureDetector(
      onTap: widget.onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: const Color(0xFF121212).withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: hasActiveTrack
                ? const Color(0xFF1DB954).withValues(alpha: 0.35)
                : Colors.white.withValues(alpha: 0.12),
            width: 1.2,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.35),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Container(
                width: 36,
                height: 36,
                color: const Color(0xFF1F2937),
                child: _media.albumArtUrl != null
                    ? Image.network(
                        _media.albumArtUrl!,
                        fit: BoxFit.cover,
                        cacheWidth: 96,
                        filterQuality: FilterQuality.low,
                        errorBuilder: (_, __, ___) => const Icon(
                          Icons.music_note,
                          size: 18,
                          color: Color(0xFF1DB954),
                        ),
                      )
                    : const Icon(
                        Icons.music_note,
                        size: 18,
                        color: Color(0xFF1DB954),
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
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.65),
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: configured
                  ? () => widget.daemonService.togglePlayback()
                  : null,
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withValues(alpha: 0.1),
                ),
                child: Icon(
                  configured
                      ? (_media.isPlaying ? Icons.pause : Icons.play_arrow)
                      : Icons.settings_outlined,
                  size: 18,
                  color: const Color(0xFF1DB954),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';

import '../models/assistant_state.dart';
import '../services/app_strings.dart';
import '../services/daemon_client.dart';
import '../services/daemon_config.dart';
import '../services/lyrics_service.dart';
import '../services/soloist_client.dart';
import '../services/spotify_api.dart';

import 'album_wallpaper_view.dart';

part 'spotify_browse.dart';
part 'spotify_controls.dart';
part 'spotify_home_widget.dart';
part 'spotify_player.dart';

const Color _spotifyGreen = Color(0xFF1DB954);
const List<Color> _likedGradientColors = [Color(0xFF450AF5), Color(0xFF8E8EE5)];

enum _SpotifyModal { none, player, playlist }

class _SpotifyTrack {
  final String id;
  final String uri;
  final String name;
  final String artist;
  final String album;
  final String? albumArtUrl;
  final int durationMs;

  const _SpotifyTrack({
    this.id = '',
    required this.uri,
    required this.name,
    required this.artist,
    required this.album,
    this.albumArtUrl,
    this.durationMs = 210000,
  });
}

class _SpotifyCollection {
  final String id;
  final String name;
  final String owner;
  final String? imageUrl;
  final String? uri;
  final bool isLikedSongs;
  final List<_SpotifyTrack> tracks;

  const _SpotifyCollection({
    required this.id,
    required this.name,
    required this.owner,
    this.imageUrl,
    this.uri,
    this.isLikedSongs = false,
    this.tracks = const [],
  });
}

class SpotifyActivity extends StatefulWidget {
  final DaemonService daemonService;
  final bool startInPlayer;
  final VoidCallback? onConfigure;

  const SpotifyActivity({
    super.key,
    required this.daemonService,
    this.startInPlayer = false,
    this.onConfigure,
  });

  @override
  State<SpotifyActivity> createState() => _SpotifyActivityState();
}

class _SmoothScrollController extends ScrollController {
  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) {
    return _SmoothScrollPosition(
      physics: physics,
      context: context,
      initialPixels: initialScrollOffset,
      keepScrollOffset: keepScrollOffset,
      oldPosition: oldPosition,
      debugLabel: debugLabel,
    );
  }
}

class _SmoothScrollPosition extends ScrollPositionWithSingleContext {
  double? _wheelTarget;

  _SmoothScrollPosition({
    required super.physics,
    required super.context,
    super.initialPixels,
    super.keepScrollOffset,
    super.oldPosition,
    super.debugLabel,
  });

  @override
  void pointerScroll(double delta) {
    if (delta == 0.0) return;
    final base = _wheelTarget ?? pixels;
    final target = (base + delta * 1.15).clamp(
      minScrollExtent,
      maxScrollExtent,
    );
    _wheelTarget = target;
    animateTo(
      target,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    ).whenComplete(() {
      if (_wheelTarget == target) _wheelTarget = null;
    });
  }
}

class _SpotifyScrollBehavior extends MaterialScrollBehavior {
  const _SpotifyScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.stylus,
  };
}

class _SpotifyActivityState extends State<SpotifyActivity>
    with SingleTickerProviderStateMixin {
  final SpotifyApiClient _api = SpotifyApiClient();
  late final SoloistClient _soloist = SoloistClient(
    wsUrl: loadAssistantSettings().spotifySoloistWsUrl,
  );
  final LyricsService _lyricsService = LyricsService();
  int _currentTab = 0; // 0: Home, 1: Search, 2: Your Library
  _SpotifyModal _currentModal = _SpotifyModal.none;
  _SpotifyCollection? _selectedPlaylist;
  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();

  late MediaState _media;
  StreamSubscription<MediaState>? _mediaSubscription;
  StreamSubscription<SoloistState>? _soloistSubscription;
  Timer? _progressTimer;
  Timer? _queueRetryTimer;
  Timer? _tokenRefreshTimer;
  Timer? _searchDebounce;
  final ValueNotifier<double> _progress = ValueNotifier<double>(0.0);
  final ValueNotifier<int> _activeLyricIndex = ValueNotifier<int>(-1);
  final ValueNotifier<int?> _volumeDraft = ValueNotifier<int?>(null);
  bool _isDraggingVolume = false;
  bool _isLiked = false;
  int _searchSeq = 0;
  DateTime? _lastSoloistPositionAt;
  DateTime? _optimisticPlayUntil;
  String? _pendingTrackId;
  final Set<String> _followedPlaylistIds = {};
  bool _showLyrics = false;
  bool _playerCardExpanded = true;
  bool _isLoadingLyrics = false;
  String _lyricsTrackKey = '';
  LyricsResult? _lyricsResult;
  final ScrollController _lyricsScrollController = _SmoothScrollController();
  final ScrollController _homeScrollController = _SmoothScrollController();
  final ScrollController _playlistScrollController = _SmoothScrollController();
  final ScrollController _queueScrollController = _SmoothScrollController();
  late final AnimationController _playerAnim;
  late final Animation<Offset> _playerSlide;
  int _lastScrolledLyricIndex = -1;

  List<_SpotifyCollection> _activePlaylists = [];
  List<_SpotifyCollection> _recentItems = [];
  List<_SpotifyCollection> _trendingItems = [];
  List<_SpotifyCollection> _searchResults = [];
  List<_SpotifyTrack> _queueTracks = [];
  String _queueTrackKey = '';
  static _SpotifyCollection? _cachedSelectedPlaylist;
  static List<_SpotifyTrack> _cachedQueueTracks = const [];
  static String _cachedQueueTrackId = '';
  _SpotifyCollection? _focusedHomeItem;
  Color _playlistAccentColor = const Color(0xFF162238);
  String _playlistColorKey = '';
  Color _playerAccentColor = const Color(0xFF162238);
  String _playerColorKey = '';
  bool _isLoadingPlaylists = false;
  bool _isLoadingTracks = false;

  @override
  void initState() {
    super.initState();
    _media = widget.daemonService.currentMedia;
    debugPrint(
      '[INFO] Spotify initState configured=${_media.isConfigured} startInPlayer=${widget.startInPlayer}',
    );
    _activePlaylists = [];

    widget.daemonService.requestMediaStatus();
    _tokenRefreshTimer = Timer.periodic(const Duration(minutes: 25), (_) {
      if (mounted) {
        widget.daemonService.requestMediaStatus();
      }
    });

    if (widget.startInPlayer) {
      _currentModal = _SpotifyModal.player;
    }
    _playerAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
      reverseDuration: const Duration(milliseconds: 240),
      value: widget.startInPlayer ? 1.0 : 0.0,
    );
    _playerSlide =
        Tween<Offset>(begin: const Offset(0.0, 1.0), end: Offset.zero).animate(
          CurvedAnimation(
            parent: _playerAnim,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          ),
        );

    _selectedPlaylist = _cachedSelectedPlaylist;
    if (_cachedQueueTracks.isNotEmpty &&
        (_cachedQueueTrackId.isEmpty ||
            _cachedQueueTrackId == (_media.trackId ?? ''))) {
      _queueTracks = List<_SpotifyTrack>.of(_cachedQueueTracks);
    }

    final initialToken = _media.accessToken;
    if (initialToken != null && initialToken.isNotEmpty) {
      _loadSpotifyPlaylists(initialToken);
      _loadPlayerQueue(initialToken);
    }
    if (_media.albumArtUrl != null) {
      _updatePlayerAccentColor(_media.albumArtUrl);
    }

    if (!widget.daemonService.simulate &&
        !Platform.environment.containsKey('FLUTTER_TEST')) {
      _soloist.connect();
    }
    _soloistSubscription = _soloist.stateEvents.listen((s) {
      if (!mounted) return;
      // Ignore Soloist track metadata when another Spotify Connect device
      // (e.g. PC or phone) is active, otherwise Soloist's stale cached track
      // overwrites the currently playing remote track.
      if (!s.isActive) {
        if (s.canControl && !_media.isConfigured) {
          setState(() {
            _media = MediaState(
              isConfigured: true,
              isPlaying: _media.isPlaying,
              title: _media.title,
              artist: _media.artist,
              album: _media.album,
              albumArtUrl: _media.albumArtUrl,
              trackId: _media.trackId,
              progressMs: _media.progressAt(DateTime.now()),
              durationMs: _media.durationMs,
              volumePercent: _media.volumePercent,
              deviceId: _media.deviceId,
              deviceName: _media.deviceName,
              accessToken: _media.accessToken,
              receivedAt: DateTime.now(),
            );
          });
        }
        return;
      }
      final trackId = _trackIdFromUri(s.trackUri);
      final now = DateTime.now();
      final inOptimisticWindow =
          _optimisticPlayUntil != null && now.isBefore(_optimisticPlayUntil!);
      if (inOptimisticWindow &&
          _pendingTrackId != null &&
          _pendingTrackId!.isNotEmpty &&
          trackId != null &&
          trackId.isNotEmpty &&
          trackId != _pendingTrackId) {
        return;
      }
      if (_pendingTrackId != null && trackId == _pendingTrackId) {
        _pendingTrackId = null;
        _optimisticPlayUntil = null;
      } else if (!inOptimisticWindow) {
        _pendingTrackId = null;
        _optimisticPlayUntil = null;
      }
      final nextTrackId = trackId ?? _media.trackId;
      final trackChanged =
          nextTrackId != null &&
          nextTrackId.isNotEmpty &&
          nextTrackId != _media.trackId;
      final nextArt = (s.albumArtUrl != null && s.albumArtUrl!.isNotEmpty)
          ? s.albumArtUrl
          : _media.albumArtUrl;
      final artChanged = nextArt != _media.albumArtUrl;
      final hasTrack = s.trackName != null && s.trackName!.isNotEmpty;
      final posFresh =
          s.positionUpdatedAt != null &&
          s.positionUpdatedAt != _lastSoloistPositionAt;
      if (posFresh) {
        _lastSoloistPositionAt = s.positionUpdatedAt;
      }
      final currentProgress = _media.progressAt(now);
      final incomingPos = s.positionMs;
      final bogusZeroReset =
          !trackChanged &&
          posFresh &&
          incomingPos != null &&
          incomingPos == 0 &&
          s.isPlaying &&
          _media.isPlaying &&
          currentProgress > 3000;
      final nextProgressMs = (posFresh && !bogusZeroReset)
          ? (incomingPos ?? currentProgress)
          : (trackChanged ? 0 : currentProgress);
      final nextReceivedAt = (posFresh && !bogusZeroReset)
          ? s.positionUpdatedAt!
          : now;
      setState(() {
        _media = MediaState(
          isConfigured: _media.isConfigured || s.canControl,
          isPlaying: s.isPlaying,
          title: hasTrack ? s.trackName! : _media.title,
          artist: (s.artistName != null && s.artistName!.isNotEmpty)
              ? s.artistName!
              : _media.artist,
          album: (s.albumName != null && s.albumName!.isNotEmpty)
              ? s.albumName!
              : _media.album,
          albumArtUrl: nextArt,
          trackId: nextTrackId,
          progressMs: nextProgressMs,
          durationMs: s.durationMs ?? _media.durationMs,
          volumePercent: s.volume ?? _media.volumePercent,
          deviceId: _media.deviceId,
          deviceName: s.deviceName.isNotEmpty
              ? s.deviceName
              : _media.deviceName,
          accessToken: _media.accessToken,
          receivedAt: nextReceivedAt,
        );
        if (!_isDraggingVolume && s.volume != null) {
          _volumeDraft.value = null;
        }
        if ((_media.accessToken == null || _media.accessToken!.isEmpty) &&
            _hasActiveTrack &&
            _currentModal == _SpotifyModal.none) {
          _currentModal = _SpotifyModal.player;
        }
      });
      _syncProgressTimer();
      if (artChanged && nextArt != null) {
        _updatePlayerAccentColor(nextArt);
      }
      if (trackChanged) {
        final token = _media.accessToken ?? '';
        if (token.isNotEmpty) {
          _refreshLikedState(nextTrackId, token);
          _loadPlayerQueue(token);
        }
        if (_showLyrics) {
          _loadLyricsForCurrentTrack();
        }
      }
    });

    _mediaSubscription = widget.daemonService.mediaEvents.listen((media) {
      if (!mounted) return;
      final now = DateTime.now();
      final tokenChanged =
          media.accessToken != null &&
          media.accessToken!.isNotEmpty &&
          media.accessToken != _media.accessToken;
      final soloistAuthoritative =
          _soloist.isConnected && _soloist.currentState.isActive;
      final inOptimisticWindow =
          _optimisticPlayUntil != null && now.isBefore(_optimisticPlayUntil!);

      void absorbTokenAndDeviceOnly() {
        final deviceChanged =
            media.deviceId.isNotEmpty && media.deviceId != _media.deviceId;
        final configuredChanged = media.isConfigured && !_media.isConfigured;
        if (tokenChanged || deviceChanged || configuredChanged) {
          setState(() {
            _media = MediaState(
              isConfigured: _media.isConfigured || media.isConfigured,
              isPlaying: _media.isPlaying,
              title: _media.title,
              artist: _media.artist,
              album: _media.album,
              albumArtUrl: _media.albumArtUrl,
              trackId: _media.trackId,
              progressMs: _media.progressAt(now),
              durationMs: _media.durationMs,
              volumePercent: _media.volumePercent,
              deviceId: media.deviceId.isNotEmpty
                  ? media.deviceId
                  : _media.deviceId,
              deviceName: _media.deviceName,
              accessToken:
                  (media.accessToken != null && media.accessToken!.isNotEmpty)
                  ? media.accessToken
                  : _media.accessToken,
              receivedAt: now,
            );
          });
          if (tokenChanged) {
            _loadSpotifyPlaylists(media.accessToken!);
            _loadPlayerQueue(media.accessToken!);
          }
        }
      }

      final token = media.accessToken ?? '';
      if (token.isNotEmpty && _queueTracks.isEmpty) {
        _loadPlayerQueue(token);
      }

      // When Soloist is active on this device, the local WebSocket stream is
      // authoritative for track/progress; only absorb OAuth token/device ID.
      if (soloistAuthoritative && _hasActiveTrack) {
        absorbTokenAndDeviceOnly();
        return;
      }

      // Protect freshly started playback from stale in-flight daemon polls
      // reporting 'No Media Playing' or the previous track.
      if (inOptimisticWindow) {
        if (media.title == 'No Media Playing') {
          absorbTokenAndDeviceOnly();
          return;
        }
        if (_pendingTrackId != null &&
            _pendingTrackId!.isNotEmpty &&
            media.trackId != _pendingTrackId) {
          absorbTokenAndDeviceOnly();
          return;
        }
        _pendingTrackId = null;
        _optimisticPlayUntil = null;
      } else {
        _pendingTrackId = null;
        _optimisticPlayUntil = null;
      }

      final soloistHasTrack =
          _soloist.isConnected &&
          _soloist.currentState.isActive &&
          (_soloist.currentState.isPlaying ||
              (_soloist.currentState.trackName?.isNotEmpty ?? false));
      if (media.title == 'No Media Playing' && soloistHasTrack) {
        absorbTokenAndDeviceOnly();
        return;
      }

      final trackChanged = media.trackId != _media.trackId;
      final artChanged = media.albumArtUrl != _media.albumArtUrl;
      final currentProgress = _media.progressAt(now);
      final bogusZeroReset =
          !trackChanged &&
          media.isPlaying &&
          _media.isPlaying &&
          media.progressMs == 0 &&
          currentProgress > 3000;
      final effectiveMedia = bogusZeroReset
          ? MediaState(
              isConfigured: media.isConfigured,
              isPlaying: media.isPlaying,
              title: media.title,
              artist: media.artist,
              album: media.album,
              albumArtUrl: media.albumArtUrl,
              trackId: media.trackId,
              progressMs: currentProgress,
              durationMs: media.durationMs,
              volumePercent: media.volumePercent,
              deviceId: media.deviceId,
              deviceName: media.deviceName,
              accessToken: media.accessToken,
              receivedAt: now,
            )
          : media;
      setState(() {
        final volChanged = effectiveMedia.volumePercent != _media.volumePercent;
        _media = effectiveMedia;
        if (!_isDraggingVolume && volChanged) {
          _volumeDraft.value = null;
        }
      });
      _syncProgressTimer();
      if (artChanged) {
        _updatePlayerAccentColor(effectiveMedia.albumArtUrl);
      }
      if (tokenChanged && effectiveMedia.accessToken!.isNotEmpty) {
        _loadSpotifyPlaylists(effectiveMedia.accessToken!);
        _loadPlayerQueue(effectiveMedia.accessToken!);
      }
      if (trackChanged) {
        final trackId = effectiveMedia.trackId;
        final token = effectiveMedia.accessToken;
        if (token != null && token.isNotEmpty) {
          _loadPlayerQueue(token);
        }
        if (trackId != null &&
            trackId.isNotEmpty &&
            token != null &&
            token.isNotEmpty) {
          _refreshLikedState(trackId, token);
        } else if (_isLiked) {
          setState(() => _isLiked = false);
        }
        if (_showLyrics) {
          _loadLyricsForCurrentTrack();
        }
      }
    });
    _syncProgressTimer();
  }

  void _syncProgressTimer() {
    _progressTimer?.cancel();
    _progressTimer = null;
    _updateProgress();
    if (!_media.isPlaying) return;
    _progressTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (mounted &&
          TickerMode.of(context) &&
          _currentModal == _SpotifyModal.player) {
        _updateProgress();
      }
    });
  }

  void _updateProgress() {
    final duration = _media.durationMs;
    final nextProgress = duration > 0
        ? (_media.progressAt(DateTime.now()) / duration).clamp(0.0, 1.0)
        : 0.0;
    _progress.value = nextProgress;
    final res = _lyricsResult;
    if (_showLyrics && res != null && res.synced && duration > 0) {
      final pos = Duration(milliseconds: (nextProgress * duration).round());
      _activeLyricIndex.value = activeLyricIndex(res.lines, pos);
    } else if (_activeLyricIndex.value != -1) {
      _activeLyricIndex.value = -1;
    }
  }

  Future<void> _refreshLikedState(String trackId, String token) async {
    final liked = await _api.checkIsTrackLiked(trackId, token);
    if (mounted && _media.trackId == trackId) {
      setState(() => _isLiked = liked);
    }
  }

  @override
  void dispose() {
    _progressTimer?.cancel();
    _queueRetryTimer?.cancel();
    _tokenRefreshTimer?.cancel();
    _searchDebounce?.cancel();
    _mediaSubscription?.cancel();
    _soloistSubscription?.cancel();
    _searchController.dispose();
    _lyricsScrollController.dispose();
    _homeScrollController.dispose();
    _playlistScrollController.dispose();
    _queueScrollController.dispose();
    _playerAnim.dispose();
    _progress.dispose();
    _activeLyricIndex.dispose();
    _volumeDraft.dispose();
    _lyricsService.dispose();
    _soloist.dispose();
    _api.dispose();
    super.dispose();
  }

  Future<void> _loadLyricsForCurrentTrack() async {
    final title = _media.title;
    final artist = _media.artist;
    final key = '$artist|$title';
    if (title.isEmpty ||
        title == 'No Media Playing' ||
        key == _lyricsTrackKey) {
      return;
    }
    setState(() {
      _isLoadingLyrics = true;
      _lyricsTrackKey = key;
      _lyricsResult = null;
      _lastScrolledLyricIndex = -1;
    });
    final res = await _lyricsService.fetchLyrics(
      artist: artist,
      title: title,
      album: _media.album,
      durationMs: _media.durationMs,
    );
    if (!mounted ||
        '${_media.artist}|${_media.title}' != key && _lyricsTrackKey != key) {
      return;
    }
    if (mounted && _lyricsTrackKey == key) {
      setState(() {
        _lyricsResult = res;
        if (res == null) {
          _lyricsTrackKey = '';
        }
        _isLoadingLyrics = false;
      });
    }
  }

  Future<void> _loadSpotifyPlaylists(String token) async {
    if (token.isEmpty || _isLoadingPlaylists) return;
    debugPrint('[INFO] Spotify loading playlists');
    setState(() => _isLoadingPlaylists = true);
    try {
      final results = await Future.wait<dynamic>([
        _api.getMyPlaylists(token),
        _api.getTrending(token),
        _api.getRecentlyPlayed(token),
        _api.getTopArtists(token),
      ]);
      final rawPlaylists = results[0] as List<Map<String, dynamic>>;
      final trendingRes = results[1] as Map<String, dynamic>?;
      final recentRaw = results[2] as List<Map<String, dynamic>>;
      final topArtists = results[3] as List<Map<String, dynamic>>;

      final List<_SpotifyCollection> loaded = [
        const _SpotifyCollection(
          id: 'top-tracks',
          name: 'Liked Songs',
          owner: 'You',
          isLikedSongs: true,
        ),
      ];

      for (final item in rawPlaylists) {
        final images = item['images'] as List?;
        final imgUrl = (images != null && images.isNotEmpty)
            ? images[0]['url'] as String?
            : null;
        loaded.add(
          _SpotifyCollection(
            id: item['id'] as String? ?? '',
            name: item['name'] as String? ?? 'Untitled',
            owner:
                (item['owner'] as Map?)?['display_name'] as String? ??
                'Spotify',
            imageUrl: (imgUrl != null && imgUrl.isNotEmpty) ? imgUrl : null,
            uri: item['uri'] as String?,
          ),
        );
      }

      final List<_SpotifyCollection> trending = [];
      final trendingPlaylists =
          (trendingRes?['playlists'] as Map?)?['items'] as List? ?? [];
      for (final item in trendingPlaylists) {
        if (item is! Map<String, dynamic>) continue;
        final images = item['images'] as List?;
        final imgUrl = (images != null && images.isNotEmpty)
            ? images[0]['url'] as String?
            : null;
        trending.add(
          _SpotifyCollection(
            id: item['id'] as String? ?? '',
            name: item['name'] as String? ?? 'Mix',
            owner:
                (item['owner'] as Map?)?['display_name'] as String? ??
                'Spotify',
            imageUrl: (imgUrl != null && imgUrl.isNotEmpty) ? imgUrl : null,
            uri: item['uri'] as String?,
          ),
        );
      }
      final trendingAlbums =
          (trendingRes?['albums'] as Map?)?['items'] as List? ?? [];
      for (final item in trendingAlbums) {
        if (item is! Map<String, dynamic>) continue;
        final images = item['images'] as List?;
        final imgUrl = (images != null && images.isNotEmpty)
            ? images[0]['url'] as String?
            : null;
        final artist =
            (item['artists'] as List?)?.map((a) => a['name']).join(', ') ??
            'Spotify';
        trending.add(
          _SpotifyCollection(
            id: item['id'] as String? ?? '',
            name: item['name'] as String? ?? 'Album',
            owner: artist,
            imageUrl: (imgUrl != null && imgUrl.isNotEmpty) ? imgUrl : null,
            uri: item['uri'] as String?,
          ),
        );
      }

      final List<_SpotifyCollection> recent = [];
      final seenTrackIds = <String>{};
      for (final entry in recentRaw) {
        final t = entry['track'] as Map<String, dynamic>?;
        if (t == null) continue;
        final tid = t['id'] as String? ?? '';
        if (tid.isEmpty || !seenTrackIds.add(tid)) continue;
        final images = (t['album'] as Map?)?['images'] as List?;
        final imgUrl = (images != null && images.isNotEmpty)
            ? images[0]['url'] as String?
            : null;
        final artist =
            (t['artists'] as List?)?.map((a) => a['name']).join(', ') ?? '';
        final trackObj = _SpotifyTrack(
          id: tid,
          uri: t['uri'] as String? ?? '',
          name: t['name'] as String? ?? 'Track',
          artist: artist,
          album: (t['album'] as Map?)?['name'] as String? ?? '',
          albumArtUrl: (imgUrl != null && imgUrl.isNotEmpty) ? imgUrl : null,
          durationMs: (t['duration_ms'] as num?)?.toInt() ?? 180000,
        );
        recent.add(
          _SpotifyCollection(
            id: 'recent-$tid',
            name: trackObj.name,
            owner: artist,
            imageUrl: trackObj.albumArtUrl,
            uri: trackObj.uri,
            tracks: [trackObj],
          ),
        );
      }

      String? heroArt;
      for (final a in topArtists) {
        final images = a['images'] as List?;
        if (images != null && images.isNotEmpty) {
          final url = images[0]['url'] as String?;
          if (url != null && url.isNotEmpty) {
            heroArt = url;
            break;
          }
        }
      }
      if (heroArt == null) {
        final trendingArtists =
            (trendingRes?['artists'] as Map?)?['items'] as List? ?? [];
        for (final a in trendingArtists) {
          if (a is! Map) continue;
          final images = a['images'] as List?;
          if (images != null && images.isNotEmpty) {
            final url = images[0]['url'] as String?;
            if (url != null && url.isNotEmpty) {
              heroArt = url;
              break;
            }
          }
        }
      }

      debugPrint(
        '[INFO] Spotify playlists loaded count=${loaded.length} recent=${recent.length} trending=${trending.length}',
      );
      if (mounted) {
        setState(() {
          _activePlaylists = loaded;
          _recentItems = recent;
          _trendingItems = trending;
          _focusedHomeItem ??= loaded.length > 1 ? loaded[1] : loaded.first;
          _isLoadingPlaylists = false;
        });
      }
    } catch (e) {
      debugPrint('[WARN] Spotify playlist load failed: $e');
      if (mounted) setState(() => _isLoadingPlaylists = false);
    }
  }

  Future<Color?> _extractDominantColor(String url) {
    return fetchDominantAlbumColor(url, fallback: const Color(0xFF162238));
  }

  Future<Color?> _extractRearEdgeColor(String url) {
    return fetchRearEdgeAlbumColor(url, fallback: const Color(0xFF162238));
  }

  Future<void> _updatePlaylistAccentColor(_SpotifyCollection playlist) async {
    if (playlist.isLikedSongs) {
      if (mounted) {
        setState(() {
          _playlistColorKey = playlist.id;
          _playlistAccentColor = const Color(0xFF2A1A6E);
        });
      }
      return;
    }
    final url = playlist.imageUrl;
    if (url == null || url.isEmpty) {
      if (mounted) {
        setState(() {
          _playlistColorKey = playlist.id;
          _playlistAccentColor = const Color(0xFF162238);
        });
      }
      return;
    }
    if (_playlistColorKey == playlist.id) return;
    _playlistColorKey = playlist.id;
    final color = await _extractDominantColor(url);
    if (color != null && mounted && _playlistColorKey == playlist.id) {
      setState(() => _playlistAccentColor = color);
    }
  }

  Future<void> _updatePlayerAccentColor(String? url) async {
    if (url == null || url.isEmpty) {
      if (_playerColorKey.isNotEmpty && mounted) {
        setState(() {
          _playerColorKey = '';
          _playerAccentColor = const Color(0xFF162238);
        });
      }
      return;
    }
    if (_playerColorKey == url) return;
    _playerColorKey = url;
    final color = await _extractRearEdgeColor(url);
    if (color != null && mounted && _playerColorKey == url) {
      setState(() => _playerAccentColor = color);
    }
  }

  Future<void> _loadPlayerQueue(String token, {bool isRetry = false}) async {
    if (token.isEmpty) return;
    final trackId = _media.trackId ?? '';
    final key = '$trackId|$token';
    if (!isRetry && key == _queueTrackKey && _queueTracks.isNotEmpty) return;
    _queueTrackKey = key;
    if (!isRetry) {
      _queueRetryTimer?.cancel();
    }
    try {
      final raw = await _api.getQueue(token);
      if (!mounted || _queueTrackKey != key) return;
      final parsed = <_SpotifyTrack>[];
      final seenIds = <String>{};
      for (final item in raw) {
        final name = item['name'] as String?;
        final uri = item['uri'] as String?;
        final id = item['id'] as String?;
        if (name == null || uri == null || id == null) continue;
        if (id == trackId || !seenIds.add(id)) continue;
        final artists =
            (item['artists'] as List?)
                ?.map((a) => (a as Map<String, dynamic>)['name'] as String?)
                .whereType<String>()
                .join(', ') ??
            '';
        final albumObj = item['album'] as Map<String, dynamic>?;
        final albumName = (albumObj?['name'] as String?) ?? '';
        final albumImages = albumObj?['images'] as List?;
        final imgUrl = (albumImages != null && albumImages.isNotEmpty)
            ? (albumImages[0] as Map<String, dynamic>)['url'] as String?
            : null;
        parsed.add(
          _SpotifyTrack(
            id: id,
            name: name,
            artist: artists,
            album: albumName,
            uri: uri,
            albumArtUrl: (imgUrl != null && imgUrl.isNotEmpty) ? imgUrl : null,
          ),
        );
      }
      if (!mounted || _queueTrackKey != key) return;
      if (parsed.isEmpty && trackId.isNotEmpty) {
        final fallback = await _loadFallbackQueue(token, trackId);
        if (!mounted || _queueTrackKey != key) return;
        parsed.addAll(fallback);
      }
      if (parsed.isNotEmpty) {
        _cachedQueueTracks = parsed;
        _cachedQueueTrackId = trackId;
      }
      setState(() {
        if (parsed.isNotEmpty || _queueTracks.isEmpty) {
          _queueTracks = parsed;
        }
      });
      // After a Spotify Connect transfer (e.g. PC -> Victoria), /me/player/queue
      // can briefly return empty while playback state propagates; retry once.
      if (parsed.isEmpty && !isRetry && _media.isPlaying) {
        _queueRetryTimer?.cancel();
        _queueRetryTimer = Timer(const Duration(milliseconds: 1600), () {
          if (mounted && _queueTrackKey == key && _queueTracks.isEmpty) {
            _loadPlayerQueue(token, isRetry: true);
          }
        });
      }
    } catch (_) {}
  }

  Future<List<_SpotifyTrack>> _loadFallbackQueue(
    String token,
    String currentTrackId,
  ) async {
    try {
      String? albumId;
      final ctxUri = _soloist.currentState.contextUri ?? '';
      if (ctxUri.startsWith('spotify:album:')) {
        albumId = ctxUri.substring('spotify:album:'.length);
      } else if (ctxUri.startsWith('spotify:playlist:')) {
        final pid = ctxUri.substring('spotify:playlist:'.length);
        final res = await _api.getPlaylist(pid, token);
        final rawContainer =
            (res?['items'] as Map?) ?? (res?['tracks'] as Map?);
        final items = rawContainer?['items'] as List? ?? const [];
        final tracks = <_SpotifyTrack>[];
        for (final rawEntry in items) {
          if (rawEntry is! Map<String, dynamic>) continue;
          final t =
              (rawEntry['item'] as Map<String, dynamic>?) ??
              (rawEntry['track'] as Map<String, dynamic>?);
          if (t == null) continue;
          final id = t['id'] as String? ?? '';
          final uri = t['uri'] as String? ?? '';
          if (id.isEmpty || uri.isEmpty) continue;
          final images = (t['album'] as Map?)?['images'] as List?;
          final imgUrl = (images != null && images.isNotEmpty)
              ? ((images[0] as Map?)?['url'] as String?)
              : null;
          tracks.add(
            _SpotifyTrack(
              id: id,
              uri: uri,
              name: t['name'] as String? ?? 'Unknown',
              artist:
                  (t['artists'] as List?)
                      ?.map((a) => (a as Map?)?['name'] as String?)
                      .whereType<String>()
                      .join(', ') ??
                  '',
              album: (t['album'] as Map?)?['name'] as String? ?? '',
              albumArtUrl: (imgUrl != null && imgUrl.isNotEmpty)
                  ? imgUrl
                  : null,
              durationMs: (t['duration_ms'] as num?)?.toInt() ?? 180000,
            ),
          );
        }
        final idx = tracks.indexWhere((t) => t.id == currentTrackId);
        final next = idx >= 0
            ? tracks.skip(idx + 1).toList()
            : tracks.where((t) => t.id != currentTrackId).toList();
        if (next.isNotEmpty) return next;
      }

      if (albumId == null || albumId.isEmpty) {
        final trackObj = await _api.getTrack(currentTrackId, token);
        albumId = (trackObj?['album'] as Map?)?['id'] as String?;
      }
      if (albumId == null || albumId.isEmpty) return const [];
      final albumRes = await _api.getAlbum(albumId, token);
      if (albumRes == null) return const [];
      final albumName = albumRes['name'] as String? ?? '';
      final albumImages = albumRes['images'] as List?;
      final albumArt = (albumImages != null && albumImages.isNotEmpty)
          ? ((albumImages[0] as Map?)?['url'] as String?)
          : null;
      final items = ((albumRes['tracks'] as Map?)?['items'] as List?) ?? [];
      final tracks = <_SpotifyTrack>[];
      for (final rawEntry in items) {
        if (rawEntry is! Map<String, dynamic>) continue;
        final id = rawEntry['id'] as String? ?? '';
        final uri = rawEntry['uri'] as String? ?? '';
        if (id.isEmpty || uri.isEmpty) continue;
        tracks.add(
          _SpotifyTrack(
            id: id,
            uri: uri,
            name: rawEntry['name'] as String? ?? 'Unknown',
            artist:
                (rawEntry['artists'] as List?)
                    ?.map((a) => (a as Map?)?['name'] as String?)
                    .whereType<String>()
                    .join(', ') ??
                '',
            album: albumName,
            albumArtUrl: (albumArt != null && albumArt.isNotEmpty)
                ? albumArt
                : null,
            durationMs: (rawEntry['duration_ms'] as num?)?.toInt() ?? 180000,
          ),
        );
      }
      final idx = tracks.indexWhere((t) => t.id == currentTrackId);
      final after = idx >= 0
          ? tracks.skip(idx + 1).toList()
          : <_SpotifyTrack>[];
      if (after.isNotEmpty) return after;
      return tracks.where((t) => t.id != currentTrackId).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<String?> _resolvePlaybackDeviceId(String token) async {
    if (_media.deviceId.isNotEmpty) return _media.deviceId;
    if (token.isEmpty) return null;
    try {
      final devices = await _api.getDevices(token);
      final targetName = _soloist.deviceName.toLowerCase();
      for (final d in devices) {
        final name = (d['name'] as String? ?? '').toLowerCase();
        final id = d['id'] as String? ?? '';
        if (id.isNotEmpty && targetName.isNotEmpty && name == targetName) {
          return id;
        }
      }
      for (final d in devices) {
        final id = d['id'] as String? ?? '';
        if (id.isNotEmpty && d['is_active'] == true) return id;
      }
    } catch (_) {}
    return null;
  }

  Future<void> _loadPlaylistTracks(_SpotifyCollection playlist) async {
    if (_isLoadingTracks && _selectedPlaylist?.id == playlist.id) return;
    _updatePlaylistAccentColor(playlist);
    final token = _media.accessToken ?? '';
    if (token.isNotEmpty && !playlist.isLikedSongs && playlist.id.isNotEmpty) {
      _refreshCollectionSavedState(playlist, token);
    }
    if (token.isEmpty || playlist.tracks.isNotEmpty) {
      _cachedSelectedPlaylist = playlist;
      setState(() {
        _selectedPlaylist = playlist;
        _currentModal = _SpotifyModal.playlist;
      });
      return;
    }

    _cachedSelectedPlaylist = playlist;
    setState(() {
      _selectedPlaylist = playlist;
      _isLoadingTracks = true;
      _currentModal = _SpotifyModal.playlist;
    });

    try {
      List<_SpotifyTrack> tracks = [];
      if (playlist.isLikedSongs) {
        final raw = await _api.getLikedTracks(token);
        tracks = raw.map((item) {
          final t = (item['track'] as Map<String, dynamic>?) ?? item;
          final images = (t['album'] as Map?)?['images'] as List?;
          return _SpotifyTrack(
            id: t['id'] as String? ?? '',
            uri: t['uri'] as String? ?? '',
            name: t['name'] as String? ?? 'Unknown',
            artist:
                (t['artists'] as List?)?.map((a) => a['name']).join(', ') ?? '',
            album: (t['album'] as Map?)?['name'] as String? ?? '',
            albumArtUrl: (images != null && images.isNotEmpty)
                ? images[0]['url'] as String?
                : null,
            durationMs: (t['duration_ms'] as num?)?.toInt() ?? 180000,
          );
        }).toList();
      } else if (playlist.uri != null &&
          playlist.uri!.startsWith('spotify:album:')) {
        final res = await _api.getAlbum(playlist.id, token);
        final albumImages = res?['images'] as List?;
        final albumArt = (albumImages != null && albumImages.isNotEmpty)
            ? albumImages[0]['url'] as String?
            : playlist.imageUrl;
        final albumName = (res?['name'] as String?) ?? playlist.name;
        final items = ((res?['tracks'] as Map?)?['items'] as List?) ?? [];
        for (final rawEntry in items) {
          if (rawEntry is! Map<String, dynamic>) continue;
          final uri = rawEntry['uri'] as String? ?? '';
          if (uri.isEmpty) continue;
          tracks.add(
            _SpotifyTrack(
              id: rawEntry['id'] as String? ?? '',
              uri: uri,
              name: rawEntry['name'] as String? ?? 'Unknown',
              artist:
                  (rawEntry['artists'] as List?)
                      ?.map((a) => a['name'])
                      .join(', ') ??
                  playlist.owner,
              album: albumName,
              albumArtUrl: (albumArt != null && albumArt.isNotEmpty)
                  ? albumArt
                  : null,
              durationMs: (rawEntry['duration_ms'] as num?)?.toInt() ?? 180000,
            ),
          );
        }
      } else if (playlist.uri != null &&
          playlist.uri!.startsWith('spotify:artist:')) {
        final raw = await _api.getArtistTopTracks(playlist.id, token);
        for (final t in raw) {
          final uri = t['uri'] as String? ?? '';
          if (uri.isEmpty) continue;
          final images = (t['album'] as Map?)?['images'] as List?;
          final artUrl = (images != null && images.isNotEmpty)
              ? images[0]['url'] as String?
              : playlist.imageUrl;
          tracks.add(
            _SpotifyTrack(
              id: t['id'] as String? ?? '',
              uri: uri,
              name: t['name'] as String? ?? 'Unknown',
              artist:
                  (t['artists'] as List?)?.map((a) => a['name']).join(', ') ??
                  playlist.owner,
              album: (t['album'] as Map?)?['name'] as String? ?? '',
              albumArtUrl: (artUrl != null && artUrl.isNotEmpty)
                  ? artUrl
                  : null,
              durationMs: (t['duration_ms'] as num?)?.toInt() ?? 180000,
            ),
          );
        }
      } else {
        final res = await _api.getPlaylist(playlist.id, token);
        final rawContainer =
            (res?['items'] as Map?) ?? (res?['tracks'] as Map?);
        if (rawContainer != null) {
          final items = rawContainer['items'] as List? ?? [];
          for (final rawEntry in items) {
            if (rawEntry is! Map<String, dynamic>) continue;
            final t =
                (rawEntry['item'] as Map<String, dynamic>?) ??
                (rawEntry['track'] as Map<String, dynamic>?) ??
                (rawEntry.containsKey('uri') ? rawEntry : null);
            if (t == null) continue;
            final uri = t['uri'] as String? ?? '';
            if (uri.isEmpty) continue;
            final images = (t['album'] as Map?)?['images'] as List?;
            final artUrl = (images != null && images.isNotEmpty)
                ? images[0]['url'] as String?
                : null;
            tracks.add(
              _SpotifyTrack(
                id: t['id'] as String? ?? '',
                uri: uri,
                name: t['name'] as String? ?? 'Unknown',
                artist:
                    (t['artists'] as List?)?.map((a) => a['name']).join(', ') ??
                    '',
                album: (t['album'] as Map?)?['name'] as String? ?? '',
                albumArtUrl: (artUrl != null && artUrl.isNotEmpty)
                    ? artUrl
                    : null,
                durationMs: (t['duration_ms'] as num?)?.toInt() ?? 180000,
              ),
            );
          }
        }
      }
      debugPrint(
        '[INFO] Spotify playlist tracks loaded id=${playlist.id} count=${tracks.length}',
      );

      if (mounted) {
        final loaded = _SpotifyCollection(
          id: playlist.id,
          name: playlist.name,
          owner: playlist.owner,
          imageUrl: playlist.imageUrl,
          uri: playlist.uri,
          isLikedSongs: playlist.isLikedSongs,
          tracks: tracks,
        );
        List<_SpotifyCollection> cacheIn(List<_SpotifyCollection> list) => [
          for (final p in list) p.id == loaded.id ? loaded : p,
        ];
        _cachedSelectedPlaylist = loaded;
        setState(() {
          _selectedPlaylist = loaded;
          _activePlaylists = cacheIn(_activePlaylists);
          _trendingItems = cacheIn(_trendingItems);
          _isLoadingTracks = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingTracks = false);
    }
  }

  Future<void> _refreshCollectionSavedState(
    _SpotifyCollection playlist,
    String token,
  ) async {
    final uri = playlist.uri ?? '';
    bool saved = false;
    if (uri.startsWith('spotify:album:')) {
      saved = await _api.checkIsAlbumSaved(playlist.id, token);
    } else if (uri.startsWith('spotify:playlist:') || uri.isEmpty) {
      saved = await _api.checkIsFollowing(playlist.id, token);
    } else {
      return;
    }
    if (!mounted) return;
    setState(() {
      if (saved) {
        _followedPlaylistIds.add(playlist.id);
      } else {
        _followedPlaylistIds.remove(playlist.id);
      }
    });
  }

  Future<void> _performSearch(String query) async {
    final token = _media.accessToken ?? '';
    if (token.isEmpty) return;

    try {
      final res = await _api.search(query, token);
      if (res != null) {
        final List<_SpotifyCollection> results = [];
        final tracksObj = res['tracks'] as Map?;
        if (tracksObj != null && tracksObj['items'] is List) {
          final List<_SpotifyTrack> matchedTracks = [];
          for (final t in tracksObj['items']) {
            if (t is! Map<String, dynamic>) continue;
            final uri = t['uri'] as String? ?? '';
            if (uri.isEmpty) continue;
            final images = (t['album'] as Map?)?['images'] as List?;
            final artUrl = (images != null && images.isNotEmpty)
                ? images[0]['url'] as String?
                : null;
            matchedTracks.add(
              _SpotifyTrack(
                id: t['id'] as String? ?? '',
                uri: uri,
                name: t['name'] as String? ?? 'Unknown',
                artist:
                    (t['artists'] as List?)?.map((a) => a['name']).join(', ') ??
                    '',
                album: (t['album'] as Map?)?['name'] as String? ?? '',
                albumArtUrl: (artUrl != null && artUrl.isNotEmpty)
                    ? artUrl
                    : null,
                durationMs: (t['duration_ms'] as num?)?.toInt() ?? 180000,
              ),
            );
          }
          for (final track in matchedTracks) {
            results.add(
              _SpotifyCollection(
                id: 'search-track-${track.id.isNotEmpty ? track.id : track.uri}',
                name: track.name,
                owner: track.artist,
                imageUrl: track.albumArtUrl,
                tracks: [track],
              ),
            );
          }
        }
        final albumsObj = res['albums'] as Map?;
        if (albumsObj != null && albumsObj['items'] is List) {
          for (final item in albumsObj['items']) {
            if (item is! Map<String, dynamic>) continue;
            final images = item['images'] as List?;
            final imgUrl = (images != null && images.isNotEmpty)
                ? images[0]['url'] as String?
                : null;
            final artist =
                (item['artists'] as List?)?.map((a) => a['name']).join(', ') ??
                'Album';
            results.add(
              _SpotifyCollection(
                id: item['id'] as String? ?? '',
                name: item['name'] as String? ?? '',
                owner: artist,
                imageUrl: (imgUrl != null && imgUrl.isNotEmpty) ? imgUrl : null,
                uri: item['uri'] as String?,
              ),
            );
          }
        }
        final playlistsObj = res['playlists'] as Map?;
        if (playlistsObj != null && playlistsObj['items'] is List) {
          for (final item in playlistsObj['items']) {
            if (item == null) continue;
            final images = item['images'] as List?;
            final imgUrl = (images != null && images.isNotEmpty)
                ? images[0]['url'] as String?
                : null;
            results.add(
              _SpotifyCollection(
                id: item['id'] as String? ?? '',
                name: item['name'] as String? ?? '',
                owner:
                    (item['owner'] as Map?)?['display_name'] as String? ??
                    'Spotify',
                imageUrl: (imgUrl != null && imgUrl.isNotEmpty) ? imgUrl : null,
                uri: item['uri'] as String?,
              ),
            );
          }
        }
        if (mounted && query == _searchQuery.trim()) {
          setState(() {
            _searchResults = results;
          });
        }
      }
    } catch (_) {}
  }

  String? _trackIdFromUri(String? uri) {
    if (uri == null || !uri.startsWith('spotify:track:')) return null;
    return uri.substring('spotify:track:'.length);
  }

  Future<void> _playTrack(_SpotifyTrack track, {String? contextUri}) async {
    final token = _media.accessToken ?? '';
    _optimisticPlayUntil = DateTime.now().add(const Duration(seconds: 6));
    _pendingTrackId = track.id.isNotEmpty ? track.id : null;

    widget.daemonService.currentMedia = MediaState(
      isConfigured: true,
      isPlaying: true,
      title: track.name,
      artist: track.artist,
      album: track.album,
      albumArtUrl: track.albumArtUrl,
      trackId: track.id,
      progressMs: 0,
      durationMs: track.durationMs,
      volumePercent: _media.volumePercent,
      deviceId: _media.deviceId,
      deviceName: _soloist.isActive
          ? _soloist.deviceName
          : (_media.deviceName ?? _soloist.deviceName),
      accessToken: _media.accessToken,
      receivedAt: DateTime.now(),
    );
    setState(() {
      _media = widget.daemonService.currentMedia;
      _currentModal = _SpotifyModal.player;
    });
    _syncProgressTimer();
    _updatePlayerAccentColor(track.albumArtUrl);
    if (_showLyrics) {
      _loadLyricsForCurrentTrack();
    }

    final previousMedia = _media;
    var started = false;
    String? targetDeviceId;
    if (token.isNotEmpty) {
      targetDeviceId = await _resolvePlaybackDeviceId(token);
    }

    // Prefer Web API context+offset playback when playing a specific track
    // from an album/playlist so the rest of the album/playlist stays in queue.
    if (token.isNotEmpty &&
        contextUri != null &&
        (contextUri.startsWith('spotify:album:') ||
            contextUri.startsWith('spotify:playlist:'))) {
      started = await _api.startPlayback(
        token,
        contextUri: contextUri,
        offsetUri: track.uri,
        deviceId: targetDeviceId,
      );
      if (!started && targetDeviceId != null && targetDeviceId.isNotEmpty) {
        await _api.transferPlayback(token, targetDeviceId, play: true);
        started = await _api.startPlayback(
          token,
          contextUri: contextUri,
          offsetUri: track.uri,
          deviceId: targetDeviceId,
        );
      }
    }
    if (!started && _soloist.canControl && _soloist.currentState.isActive) {
      started = _soloist.play(uri: track.uri);
    }
    if (!started && token.isNotEmpty) {
      started = await _api.startPlayback(
        token,
        uris: [track.uri],
        deviceId: targetDeviceId ?? _media.deviceId,
      );
      if (!started && targetDeviceId != null && targetDeviceId.isNotEmpty) {
        await _api.transferPlayback(token, targetDeviceId, play: true);
        started = await _api.startPlayback(
          token,
          uris: [track.uri],
          deviceId: targetDeviceId,
        );
      }
    }
    if (!mounted) return;
    if (!started) {
      _optimisticPlayUntil = null;
      _pendingTrackId = null;
      widget.daemonService.currentMedia = previousMedia;
      setState(() {
        _media = previousMedia;
      });
      _syncProgressTimer();
      final speakerName = _soloist.deviceName.isNotEmpty
          ? _soloist.deviceName
          : 'Victoria Speaker';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'No active Spotify device. Connect to "$speakerName" from the Spotify app first.',
          ),
          duration: const Duration(seconds: 4),
        ),
      );
      return;
    }
    if (token.isNotEmpty) {
      _queueTrackKey = '';
      _loadPlayerQueue(token);
    }
  }

  Future<void> _applySpotifyVolume(String token, int rawPercent) async {
    final percent = rawPercent.clamp(0, 100);
    _volumeDraft.value = percent;
    if (_soloist.canControl && _soloist.currentState.isActive) {
      _soloist.setVolume(percent);
    } else if (token.isNotEmpty) {
      await _api.setVolume(token, percent, deviceId: _media.deviceId);
    }
  }

  Future<void> _playPlaylist(_SpotifyCollection playlist) async {
    if (playlist.uri != null && playlist.uri!.isNotEmpty) {
      final token = _media.accessToken ?? '';
      _optimisticPlayUntil = DateTime.now().add(const Duration(seconds: 6));
      final firstTrack = playlist.tracks.isNotEmpty
          ? playlist.tracks.first
          : null;
      _pendingTrackId = (firstTrack != null && firstTrack.id.isNotEmpty)
          ? firstTrack.id
          : null;
      if (firstTrack != null) {
        widget.daemonService.currentMedia = MediaState(
          isConfigured: true,
          isPlaying: true,
          title: firstTrack.name,
          artist: firstTrack.artist,
          album: firstTrack.album,
          albumArtUrl: firstTrack.albumArtUrl ?? playlist.imageUrl,
          trackId: firstTrack.id,
          progressMs: 0,
          durationMs: firstTrack.durationMs,
          volumePercent: _media.volumePercent,
          deviceId: _media.deviceId,
          deviceName: _media.deviceName ?? _soloist.deviceName,
          accessToken: _media.accessToken,
          receivedAt: DateTime.now(),
        );
      } else if (!_hasActiveTrack) {
        widget.daemonService.currentMedia = MediaState(
          isConfigured: true,
          isPlaying: true,
          title: playlist.name,
          artist: playlist.owner,
          album: '',
          albumArtUrl: playlist.imageUrl,
          trackId: null,
          progressMs: 0,
          durationMs: 180000,
          volumePercent: _media.volumePercent,
          deviceId: _media.deviceId,
          deviceName: _media.deviceName ?? _soloist.deviceName,
          accessToken: _media.accessToken,
          receivedAt: DateTime.now(),
        );
      }
      setState(() {
        _media = widget.daemonService.currentMedia;
        _currentModal = _SpotifyModal.player;
      });
      _syncProgressTimer();
      _updatePlayerAccentColor(_media.albumArtUrl);

      var started = _soloist.play(uri: playlist.uri);
      if (!started && token.isNotEmpty) {
        started = await _api.startPlayback(
          token,
          contextUri: playlist.uri,
          deviceId: _media.deviceId,
        );
      }
      if (!started) {
        widget.daemonService.sendMediaCommand('play');
      }
      if (!mounted) return;
      if (token.isNotEmpty) {
        _queueTrackKey = '';
        _loadPlayerQueue(token);
      }
    } else if (playlist.tracks.isNotEmpty) {
      await _playTrack(playlist.tracks.first, contextUri: playlist.uri);
    }
  }

  void _syncPlayerTransition() {
    final wantPlayer = _currentModal == _SpotifyModal.player;
    if (wantPlayer &&
        _playerAnim.status != AnimationStatus.forward &&
        _playerAnim.status != AnimationStatus.completed) {
      _playerAnim.forward();
    } else if (!wantPlayer &&
        _playerAnim.status != AnimationStatus.reverse &&
        _playerAnim.status != AnimationStatus.dismissed) {
      _playerAnim.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_media.isConfigured) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(child: _buildUnconfiguredView()),
      );
    }
    _syncPlayerTransition();
    final showPlaylist =
        _currentModal == _SpotifyModal.playlist && _selectedPlaylist != null;
    final showPlayer = _currentModal == _SpotifyModal.player;

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: ScrollConfiguration(
          behavior: const _SpotifyScrollBehavior(),
          child: Stack(
            fit: StackFit.expand,
            children: [
              RepaintBoundary(
                child: TickerMode(
                  enabled: _currentModal == _SpotifyModal.none,
                  child: IgnorePointer(
                    ignoring: _currentModal != _SpotifyModal.none,
                    child: _buildLayout(),
                  ),
                ),
              ),
              if (_selectedPlaylist != null)
                Positioned.fill(
                  child: IgnorePointer(
                    ignoring: !showPlaylist,
                    child: AnimatedSlide(
                      offset: showPlaylist
                          ? Offset.zero
                          : const Offset(1.0, 0.0),
                      duration: Duration(
                        milliseconds: showPlaylist ? 260 : 220,
                      ),
                      curve: showPlaylist
                          ? Curves.easeOutCubic
                          : Curves.easeInCubic,
                      child: RepaintBoundary(
                        child: _buildPlaylistScreen(_selectedPlaylist!),
                      ),
                    ),
                  ),
                ),
              Positioned.fill(
                child: AnimatedBuilder(
                  animation: _playerAnim,
                  builder: (context, _) {
                    if (!showPlayer && _playerAnim.isDismissed) {
                      return const SizedBox.shrink();
                    }
                    return IgnorePointer(
                      ignoring: !showPlayer,
                      child: SlideTransition(
                        position: _playerSlide,
                        child: RepaintBoundary(child: _buildPlayerScreen()),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _updateUi(VoidCallback fn) {
    if (mounted) setState(fn);
  }

  String _formatDuration(int ms) {
    final totalSeconds = (ms / 1000).floor().clamp(0, 86400);
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  Future<void> _openDevicePicker(String token) async {
    if (token.isEmpty) return;
    final devices = await _api.getDevices(token);
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetCtx) {
        final theme = Theme.of(sheetCtx);
        final scheme = theme.colorScheme;
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Playback Device',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              if (devices.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    _s(
                      'spotify_no_devices',
                      'No active Spotify Connect devices found.',
                    ),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                )
              else
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ...devices.map((dev) {
                          final id = dev['id'] as String? ?? '';
                          final name = dev['name'] as String? ?? 'Speaker';
                          final type = dev['type'] as String? ?? 'Speaker';
                          final isActive =
                              (dev['is_active'] as bool? ?? false) ||
                              (id.isNotEmpty && id == _media.deviceId);
                          return ListTile(
                            leading: Icon(
                              type == 'Smartphone'
                                  ? Icons.smartphone_rounded
                                  : type == 'Computer'
                                  ? Icons.computer_rounded
                                  : Icons.speaker_rounded,
                              color: isActive
                                  ? scheme.primary
                                  : scheme.onSurfaceVariant,
                            ),
                            title: Text(name),
                            subtitle: Text(type),
                            trailing: isActive
                                ? Icon(
                                    Icons.check_circle_rounded,
                                    color: scheme.primary,
                                  )
                                : null,
                            onTap: id.isEmpty
                                ? null
                                : () async {
                                    Navigator.of(sheetCtx).pop();
                                    final ok = await _api.transferPlayback(
                                      token,
                                      id,
                                      play: _media.isPlaying,
                                    );
                                    if (ok && mounted) {
                                      widget.daemonService.requestMediaStatus();
                                    }
                                  },
                          );
                        }),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildCurrentView() {
    switch (_currentModal) {
      case _SpotifyModal.player:
        return _hasActiveTrack ? _buildPlayerScreen() : _buildLayout();
      case _SpotifyModal.playlist:
        final playlist = _selectedPlaylist;
        return playlist != null
            ? _buildPlaylistScreen(playlist)
            : _buildLayout();
      case _SpotifyModal.none:
        return _buildLayout();
    }
  }
}

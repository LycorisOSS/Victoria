//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../models/assistant_state.dart';
import '../services/app_strings.dart';
import '../services/daemon_client.dart';
import '../services/daemon_config.dart';
import '../services/lyrics_service.dart';
import '../services/soloist_client.dart';
import '../services/spotify_api.dart';

import 'album_wallpaper_view.dart';

part 'spotify_home_widget.dart';

const Color _spotifyGreen = Color(0xFF1DB954);

enum _CarThingModal { none, player, playlist, searchInput }

class _CarThingTrack {
  final String id;
  final String uri;
  final String name;
  final String artist;
  final String album;
  final String? albumArtUrl;
  final int durationMs;

  const _CarThingTrack({
    this.id = '',
    required this.uri,
    required this.name,
    required this.artist,
    required this.album,
    this.albumArtUrl,
    this.durationMs = 210000,
  });
}

class _CarThingPlaylist {
  final String id;
  final String name;
  final String owner;
  final String? imageUrl;
  final String? uri;
  final bool isLikedSongs;
  final List<_CarThingTrack> tracks;

  const _CarThingPlaylist({
    required this.id,
    required this.name,
    required this.owner,
    this.imageUrl,
    this.uri,
    this.isLikedSongs = false,
    this.tracks = const [],
  });
}

class SpotifyCarThingActivity extends StatefulWidget {
  final DaemonService daemonService;
  final bool startInPlayer;
  final VoidCallback? onConfigure;

  const SpotifyCarThingActivity({
    super.key,
    required this.daemonService,
    this.startInPlayer = false,
    this.onConfigure,
  });

  @override
  State<SpotifyCarThingActivity> createState() =>
      _SpotifyCarThingActivityState();
}

class _SpotifyCarThingActivityState extends State<SpotifyCarThingActivity> {
  final SpotifyApiClient _api = SpotifyApiClient();
  late final SoloistClient _soloist = SoloistClient(
    wsUrl: loadAssistantSettings().spotifySoloistWsUrl,
  );
  final LyricsService _lyricsService = LyricsService();
  int _currentTab = 0; // 0: Home, 1: Search, 2: Your Library
  _CarThingModal _currentModal = _CarThingModal.none;
  _CarThingPlaylist? _selectedPlaylist;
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
  bool _isLiked = false;
  int _searchSeq = 0;
  DateTime? _lastSoloistPositionAt;
  final Set<String> _followedPlaylistIds = {};
  bool _showLyrics = false;
  bool _playerCardExpanded = true;
  bool _isLoadingLyrics = false;
  String _lyricsTrackKey = '';
  LyricsResult? _lyricsResult;
  final ScrollController _lyricsScrollController = ScrollController();
  int _lastScrolledLyricIndex = -1;

  List<_CarThingPlaylist> _activePlaylists = [];
  List<_CarThingPlaylist> _recentItems = [];
  List<_CarThingPlaylist> _trendingItems = [];
  List<_CarThingPlaylist> _searchResults = [];
  List<_CarThingTrack> _queueTracks = [];
  String _queueTrackKey = '';
  _CarThingPlaylist? _focusedHomeItem;
  String? _heroArtUrl;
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
      '[INFO] SpotifyCarThing initState configured=${_media.isConfigured} startInPlayer=${widget.startInPlayer}',
    );
    _activePlaylists = [];

    widget.daemonService.requestMediaStatus();
    _tokenRefreshTimer = Timer.periodic(const Duration(minutes: 25), (_) {
      if (mounted) {
        widget.daemonService.requestMediaStatus();
      }
    });

    if (widget.startInPlayer) {
      _currentModal = _CarThingModal.player;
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
      final trackId = _trackIdFromUri(s.trackUri);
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
      final now = DateTime.now();
      final posFresh =
          s.positionUpdatedAt != null &&
          s.positionUpdatedAt != _lastSoloistPositionAt;
      if (posFresh) {
        _lastSoloistPositionAt = s.positionUpdatedAt;
      }
      final nextProgressMs = posFresh
          ? (s.positionMs ?? _media.progressMs)
          : (trackChanged ? 0 : _media.progressAt(now));
      final nextReceivedAt = posFresh ? s.positionUpdatedAt! : now;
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
        _volumeDraft.value = null;
        if ((_media.accessToken == null || _media.accessToken!.isEmpty) &&
            _hasActiveTrack &&
            _currentModal == _CarThingModal.none) {
          _currentModal = _CarThingModal.player;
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
      final soloistHasTrack =
          _soloist.isConnected &&
          (_soloist.currentState.isPlaying ||
              (_soloist.currentState.trackName?.isNotEmpty ?? false));
      if (media.title == 'No Media Playing' && soloistHasTrack) {
        final tokenChanged =
            media.accessToken != null &&
            media.accessToken!.isNotEmpty &&
            media.accessToken != _media.accessToken;
        if (tokenChanged) {
          setState(() {
            _media = MediaState(
              isConfigured: _media.isConfigured || media.isConfigured,
              isPlaying: _media.isPlaying,
              title: _media.title,
              artist: _media.artist,
              album: _media.album,
              albumArtUrl: _media.albumArtUrl,
              trackId: _media.trackId,
              progressMs: _media.progressMs,
              durationMs: _media.durationMs,
              volumePercent: _media.volumePercent,
              deviceId: media.deviceId.isNotEmpty
                  ? media.deviceId
                  : _media.deviceId,
              deviceName: _media.deviceName,
              accessToken: media.accessToken,
              receivedAt: _media.receivedAt,
            );
          });
          _loadSpotifyPlaylists(media.accessToken!);
          _loadPlayerQueue(media.accessToken!);
        }
        return;
      }
      final tokenChanged =
          media.accessToken != null && media.accessToken != _media.accessToken;
      final trackChanged = media.trackId != _media.trackId;
      final artChanged = media.albumArtUrl != _media.albumArtUrl;
      setState(() {
        _media = media;
        _volumeDraft.value = null;
      });
      _syncProgressTimer();
      if (artChanged) {
        _updatePlayerAccentColor(media.albumArtUrl);
      }
      if (tokenChanged && media.accessToken!.isNotEmpty) {
        _loadSpotifyPlaylists(media.accessToken!);
        _loadPlayerQueue(media.accessToken!);
      }
      if (trackChanged) {
        final trackId = media.trackId;
        final token = media.accessToken;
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
          _currentModal == _CarThingModal.player) {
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
        '${_media.artist}|${_media.title}' != key &&
            _lyricsTrackKey != key) {
      return;
    }
    if (mounted && _lyricsTrackKey == key) {
      setState(() {
        _lyricsResult = res;
        _isLoadingLyrics = false;
      });
    }
  }

  Future<void> _loadSpotifyPlaylists(String token) async {
    if (token.isEmpty || _isLoadingPlaylists) return;
    debugPrint('[INFO] SpotifyCarThing loading playlists');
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

      final List<_CarThingPlaylist> loaded = [
        const _CarThingPlaylist(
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
          _CarThingPlaylist(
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

      final List<_CarThingPlaylist> trending = [];
      final trendingPlaylists =
          (trendingRes?['playlists'] as Map?)?['items'] as List? ?? [];
      for (final item in trendingPlaylists) {
        if (item is! Map<String, dynamic>) continue;
        final images = item['images'] as List?;
        final imgUrl = (images != null && images.isNotEmpty)
            ? images[0]['url'] as String?
            : null;
        trending.add(
          _CarThingPlaylist(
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
          _CarThingPlaylist(
            id: item['id'] as String? ?? '',
            name: item['name'] as String? ?? 'Album',
            owner: artist,
            imageUrl: (imgUrl != null && imgUrl.isNotEmpty) ? imgUrl : null,
            uri: item['uri'] as String?,
          ),
        );
      }

      final List<_CarThingPlaylist> recent = [];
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
        final trackObj = _CarThingTrack(
          id: tid,
          uri: t['uri'] as String? ?? '',
          name: t['name'] as String? ?? 'Track',
          artist: artist,
          album: (t['album'] as Map?)?['name'] as String? ?? '',
          albumArtUrl: (imgUrl != null && imgUrl.isNotEmpty) ? imgUrl : null,
          durationMs: t['duration_ms'] as int? ?? 180000,
        );
        recent.add(
          _CarThingPlaylist(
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
        '[INFO] SpotifyCarThing playlists loaded count=${loaded.length} recent=${recent.length} trending=${trending.length}',
      );
      if (mounted) {
        setState(() {
          _activePlaylists = loaded;
          _recentItems = recent;
          _trendingItems = trending;
          _heroArtUrl = heroArt;
          _focusedHomeItem ??= loaded.length > 1 ? loaded[1] : loaded.first;
          _isLoadingPlaylists = false;
        });
      }
    } catch (e) {
      debugPrint('[WARN] SpotifyCarThing playlist load failed: $e');
      if (mounted) setState(() => _isLoadingPlaylists = false);
    }
  }

  Future<Color?> _extractDominantColor(String url) {
    return fetchDominantAlbumColor(url, fallback: const Color(0xFF162238));
  }

  Future<void> _updatePlaylistAccentColor(_CarThingPlaylist playlist) async {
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
    final color = await _extractDominantColor(url);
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
      if (mounted && _queueTracks.isNotEmpty) {
        setState(() => _queueTracks = []);
      }
    }
    try {
      final raw = await _api.getQueue(token);
      if (!mounted || _queueTrackKey != key) return;
      final parsed = <_CarThingTrack>[];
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
          _CarThingTrack(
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
      setState(() => _queueTracks = parsed);
      // After a Spotify Connect transfer (e.g. PC -> Daqiao), /me/player/queue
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

  Future<void> _loadPlaylistTracks(_CarThingPlaylist playlist) async {
    if (_isLoadingTracks && _selectedPlaylist?.id == playlist.id) return;
    _updatePlaylistAccentColor(playlist);
    final token = _media.accessToken ?? '';
    if (token.isNotEmpty && !playlist.isLikedSongs && playlist.id.isNotEmpty) {
      _refreshCollectionSavedState(playlist, token);
    }
    if (token.isEmpty || playlist.tracks.isNotEmpty) {
      setState(() {
        _selectedPlaylist = playlist;
        _currentModal = _CarThingModal.playlist;
      });
      return;
    }

    setState(() {
      _selectedPlaylist = playlist;
      _isLoadingTracks = true;
      _currentModal = _CarThingModal.playlist;
    });

    try {
      List<_CarThingTrack> tracks = [];
      if (playlist.isLikedSongs) {
        final raw = await _api.getLikedTracks(token);
        tracks = raw.map((item) {
          final t = (item['track'] as Map<String, dynamic>?) ?? item;
          final images = (t['album'] as Map?)?['images'] as List?;
          return _CarThingTrack(
            id: t['id'] as String? ?? '',
            uri: t['uri'] as String? ?? '',
            name: t['name'] as String? ?? 'Unknown',
            artist:
                (t['artists'] as List?)?.map((a) => a['name']).join(', ') ?? '',
            album: (t['album'] as Map?)?['name'] as String? ?? '',
            albumArtUrl: (images != null && images.isNotEmpty)
                ? images[0]['url'] as String?
                : null,
            durationMs: t['duration_ms'] as int? ?? 180000,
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
            _CarThingTrack(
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
              durationMs: rawEntry['duration_ms'] as int? ?? 180000,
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
            _CarThingTrack(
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
              durationMs: t['duration_ms'] as int? ?? 180000,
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
              _CarThingTrack(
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
                durationMs: t['duration_ms'] as int? ?? 180000,
              ),
            );
          }
        }
      }
      debugPrint(
        '[INFO] SpotifyCarThing playlist tracks loaded id=${playlist.id} count=${tracks.length}',
      );

      if (mounted) {
        final loaded = _CarThingPlaylist(
          id: playlist.id,
          name: playlist.name,
          owner: playlist.owner,
          imageUrl: playlist.imageUrl,
          uri: playlist.uri,
          isLikedSongs: playlist.isLikedSongs,
          tracks: tracks,
        );
        List<_CarThingPlaylist> cacheIn(List<_CarThingPlaylist> list) => [
          for (final p in list) p.id == loaded.id ? loaded : p,
        ];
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
    _CarThingPlaylist playlist,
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
        final List<_CarThingPlaylist> results = [];
        final tracksObj = res['tracks'] as Map?;
        if (tracksObj != null && tracksObj['items'] is List) {
          final List<_CarThingTrack> matchedTracks = [];
          for (final t in tracksObj['items']) {
            if (t is! Map<String, dynamic>) continue;
            final uri = t['uri'] as String? ?? '';
            if (uri.isEmpty) continue;
            final images = (t['album'] as Map?)?['images'] as List?;
            final artUrl = (images != null && images.isNotEmpty)
                ? images[0]['url'] as String?
                : null;
            matchedTracks.add(
              _CarThingTrack(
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
                durationMs: t['duration_ms'] as int? ?? 180000,
              ),
            );
          }
          if (matchedTracks.isNotEmpty) {
            results.add(
              _CarThingPlaylist(
                id: 'search-tracks',
                name: 'Songs for "$query"',
                owner: '${matchedTracks.length} results',
                imageUrl: matchedTracks.first.albumArtUrl,
                tracks: matchedTracks,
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
              _CarThingPlaylist(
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
              _CarThingPlaylist(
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

  Future<void> _playTrack(
    _CarThingTrack track, {
    String? contextUri,
  }) async {
    final token = _media.accessToken ?? '';
    var started = false;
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
        deviceId: _media.deviceId,
      );
    }
    if (!started) {
      started = _soloist.play(uri: track.uri);
    }
    if (!started && token.isNotEmpty) {
      started = await _api.startPlayback(
        token,
        uris: [track.uri],
        deviceId: _media.deviceId,
      );
    }
    if (!started) {
      widget.daemonService.sendMediaCommand('play');
    }
    if (!mounted) return;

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
      deviceName: _soloist.deviceName,
      accessToken: _media.accessToken,
      receivedAt: DateTime.now(),
    );
    setState(() {
      _media = widget.daemonService.currentMedia;
      _currentModal = _CarThingModal.player;
    });
    _syncProgressTimer();
    _updatePlayerAccentColor(track.albumArtUrl);
    if (token.isNotEmpty) {
      _queueTrackKey = '';
      _loadPlayerQueue(token);
    }
  }

  Future<void> _applySpotifyVolume(String token, int rawPercent) async {
    final percent = rawPercent.clamp(0, 100);
    _volumeDraft.value = percent;
    _soloist.setVolume(percent);
  }

  Future<void> _playPlaylist(_CarThingPlaylist playlist) async {
    if (playlist.uri != null && playlist.uri!.isNotEmpty) {
      final token = _media.accessToken ?? '';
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
      setState(() {
        _currentModal = _CarThingModal.player;
      });
      if (token.isNotEmpty) {
        _queueTrackKey = '';
        _loadPlayerQueue(token);
      }
    } else if (playlist.tracks.isNotEmpty) {
      await _playTrack(playlist.tracks.first, contextUri: playlist.uri);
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
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 260),
          switchInCurve: const Cubic(0.05, 0.7, 0.1, 1.0),
          switchOutCurve: Curves.easeIn,
          transitionBuilder: (child, animation) {
            return FadeTransition(
              opacity: animation,
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.96, end: 1.0).animate(animation),
                child: child,
              ),
            );
          },
          child: KeyedSubtree(
            key: ValueKey(_currentModal),
            child: _buildCurrentView(),
          ),
        ),
      ),
    );
  }

  Widget _buildUnconfiguredView() {
    return ValueListenableBuilder<bool>(
      valueListenable: widget.daemonService.connection,
      builder: (context, connected, _) {
        final theme = Theme.of(context);
        final scheme = theme.colorScheme;

        return Stack(
          children: [
            Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.music_off,
                      size: 48,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      connected
                          ? 'Spotify not configured'
                          : 'Daemon not connected',
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      connected
                          ? 'Add Spotify credentials in Setup.'
                          : 'Start the daemon to load Spotify.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 20),
                    FilledButton.icon(
                      onPressed:
                          widget.onConfigure ??
                          () => Navigator.of(context).pop(),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF1DB954),
                        foregroundColor: Colors.black,
                      ),
                      icon: const Icon(Icons.settings_outlined, size: 18),
                      label: Text(_s('spotify_configure', 'Configure')),
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: IconButton(
                onPressed: () {
                  debugPrint('[INFO] SpotifyCarThing close tapped');
                  Navigator.of(context).pop();
                },
                icon: const Icon(Icons.close, color: Colors.white),
                tooltip: 'Close',
              ),
            ),
          ],
        );
      },
    );
  }

  String _s(String key, String fallback) {
    return AppStrings.get(
      widget.daemonService.language,
      key,
      fallback: fallback,
    );
  }

  bool get _hasActiveTrack =>
      _media.isConfigured &&
      _media.title != 'No Media Playing' &&
      _media.title.isNotEmpty;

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
      case _CarThingModal.player:
        return _hasActiveTrack ? _buildPlayerScreen() : _buildLayout();
      case _CarThingModal.playlist:
        return _buildPlaylistScreen(_selectedPlaylist!);
      case _CarThingModal.searchInput:
        return _buildSearchInputScreen();
      case _CarThingModal.none:
        return _buildLayout();
    }
  }

  Widget _buildLayout() {
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: scheme.surfaceContainerLowest,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildTvRail(),
          Expanded(child: _buildTabContent()),
        ],
      ),
    );
  }

  Widget _buildTvRail() {
    final scheme = Theme.of(context).colorScheme;
    final homeLabel = _s('spotify_home', 'Home');
    final searchLabel = _s('spotify_search', 'Search');
    final libraryLabel = _s('spotify_library', 'Your Library');

    return NavigationRail(
      minWidth: 84,
      backgroundColor: scheme.surfaceContainerLow,
      indicatorColor: scheme.surfaceContainerHighest,
      selectedIndex: _currentTab.clamp(0, 2),
      labelType: NavigationRailLabelType.none,
      groupAlignment: 0.0,
      onDestinationSelected: (index) {
        setState(() {
          _currentTab = index;
          if (index == 1) {
            _currentModal = _CarThingModal.searchInput;
          }
        });
      },
      leading: Padding(
        padding: const EdgeInsets.only(top: 12),
        child: IconButton(
          icon: Icon(Icons.close_rounded, color: scheme.onSurfaceVariant),
          iconSize: 28,
          tooltip: 'Close Spotify',
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      trailing: Expanded(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: IconButton(
              icon: Icon(
                Icons.music_note_rounded,
                color: _hasActiveTrack
                    ? _spotifyGreen
                    : scheme.onSurfaceVariant,
              ),
              iconSize: 30,
              tooltip: _s('spotify_now_playing', 'Now Playing'),
              onPressed: () {
                if (!_hasActiveTrack) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        _s(
                          'spotify_play_first',
                          'Play a song first to open Now Playing.',
                        ),
                      ),
                    ),
                  );
                  return;
                }
                setState(() {
                  _currentModal = _CarThingModal.player;
                });
              },
            ),
          ),
        ),
      ),
      destinations: [
        NavigationRailDestination(
          icon: Tooltip(
            message: homeLabel,
            child: Icon(
              Icons.home_rounded,
              size: 30,
              color: scheme.onSurfaceVariant,
            ),
          ),
          selectedIcon: Tooltip(
            message: homeLabel,
            child: Icon(Icons.home_rounded, size: 30, color: scheme.onSurface),
          ),
          label: Text(homeLabel),
        ),
        NavigationRailDestination(
          icon: Tooltip(
            message: searchLabel,
            child: Icon(
              Icons.search_rounded,
              size: 30,
              color: scheme.onSurfaceVariant,
            ),
          ),
          selectedIcon: Tooltip(
            message: searchLabel,
            child: Icon(
              Icons.search_rounded,
              size: 30,
              color: scheme.onSurface,
            ),
          ),
          label: Text(searchLabel),
        ),
        NavigationRailDestination(
          icon: Tooltip(
            message: libraryLabel,
            child: Icon(
              Icons.library_music_rounded,
              size: 30,
              color: scheme.onSurfaceVariant,
            ),
          ),
          selectedIcon: Tooltip(
            message: libraryLabel,
            child: Icon(
              Icons.library_music_rounded,
              size: 30,
              color: scheme.onSurface,
            ),
          ),
          label: Text(libraryLabel),
        ),
      ],
    );
  }

  Widget _buildTabContent() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    switch (_currentTab) {
      case 0:
        if (_isLoadingPlaylists) {
          return Center(
            child: Text(
              'Loading playlists...',
              style: theme.textTheme.titleMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          );
        }
        if (_activePlaylists.isEmpty) {
          return _buildEmptyLibrary();
        }
        return _buildHomePlaylistsCarousel(_activePlaylists);
      case 1:
        return _buildSearchResults();
      case 2:
        if (_activePlaylists.isEmpty) {
          return _buildEmptyLibrary();
        }
        return _buildLibraryScreen();
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _buildEmptyLibrary() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final token = _media.accessToken ?? '';
    final soloistState = _soloist.currentState;
    final soloistReady =
        token.isEmpty && _media.isConfigured && soloistState.isConnected;
    final deviceName = soloistState.deviceName.isNotEmpty
        ? soloistState.deviceName
        : (_media.deviceName ?? 'Daqiao Speaker');

    final String title;
    final String subtitle;
    if (token.isNotEmpty) {
      title = _s('spotify_no_playlists', 'No playlists');
      subtitle = 'Check your Spotify account and try again.';
    } else if (soloistReady && soloistState.loggedIn) {
      title = 'Connected to $deviceName';
      subtitle = 'Start playback from your Spotify app or ask Daqiao.';
    } else if (soloistReady) {
      title = 'Waiting for Spotify Connect';
      subtitle =
          'Open Spotify on your phone or computer and connect to "$deviceName".';
    } else {
      title = _s('spotify_session_unavailable', 'Spotify session unavailable');
      subtitle = 'Reconfigure Spotify in Setup.';
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              soloistReady
                  ? Icons.speaker_group_outlined
                  : Icons.library_music_outlined,
              size: 44,
              color: soloistReady
                  ? const Color(0xFF1DB954)
                  : scheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            if (token.isNotEmpty)
              OutlinedButton(
                onPressed: () {
                  widget.daemonService.requestMediaStatus();
                  _loadSpotifyPlaylists(token);
                },
                child: const Text('Retry'),
              )
            else if (!soloistReady && widget.onConfigure != null)
              FilledButton(
                onPressed: widget.onConfigure,
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF1DB954),
                  foregroundColor: Colors.black,
                ),
                child: const Text('Configure'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildHomePlaylistsCarousel(List<_CarThingPlaylist> playlists) {
    final focused = _focusedHomeItem ?? playlists.first;
    final heroImg = _heroArtUrl ?? focused.imageUrl;

    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = (constraints.maxWidth / 170).floor().clamp(2, 5);
        return Stack(
          children: [
            if (heroImg != null)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: 400,
                child: Opacity(
                  opacity: 0.52,
                  child: Image.network(
                    heroImg,
                    fit: BoxFit.cover,
                    alignment: Alignment.topRight,
                    cacheWidth: 960,
                    filterQuality: FilterQuality.low,
                    errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                  ),
                ),
              ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: 405,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    colors: [
                      Colors.black.withValues(alpha: 0.85),
                      Colors.black.withValues(alpha: 0.35),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: 405,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.15),
                      Colors.black.withValues(alpha: 0.65),
                      Colors.black,
                    ],
                  ),
                ),
              ),
            ),
            ListView(
              physics: const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics(),
              ),
              padding: const EdgeInsets.fromLTRB(40, 44, 40, 32),
              children: [
                Text(
                  _s('spotify_made_for_you', 'Made for You'),
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.82),
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  focused.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 34,
                    fontWeight: FontWeight.w800,
                    height: 1.1,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  focused.owner,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.78),
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 24),
                _buildTvGridSection(
                  _s('spotify_your_playlists', 'Your Playlists'),
                  playlists,
                  cols,
                ),
                if (_recentItems.isNotEmpty) ...[
                  const SizedBox(height: 28),
                  _buildTvGridSection(
                    _s('spotify_recently_played', 'Recently Played'),
                    _recentItems,
                    cols,
                  ),
                ],
                if (_trendingItems.isNotEmpty) ...[
                  const SizedBox(height: 28),
                  _buildTvGridSection(
                    _s('spotify_trending', 'Trending & Mixes'),
                    _trendingItems,
                    cols,
                  ),
                ],
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _buildTvGridSection(
    String title,
    List<_CarThingPlaylist> items,
    int cols,
  ) {
    final visible = items.take(10).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 10),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            childAspectRatio: 1.0,
          ),
          itemCount: visible.length,
          itemBuilder: (context, index) {
            final item = visible[index];
            final isFocused = _focusedHomeItem?.id == item.id;
            return _BouncyPress(
              onTap: () {
                if (_focusedHomeItem?.id != item.id) {
                  setState(() => _focusedHomeItem = item);
                  return;
                }
                if (item.id.startsWith('recent-') && item.tracks.isNotEmpty) {
                  _playTrack(item.tracks.first);
                } else {
                  _loadPlaylistTracks(item);
                }
              },
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isFocused ? Colors.white : Colors.transparent,
                    width: 2.5,
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (item.isLikedSongs)
                        Container(
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              colors: [Color(0xFF450AF5), Color(0xFF8E8EE5)],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                          ),
                          child: const Center(
                            child: Icon(
                              Icons.favorite,
                              color: Colors.white,
                              size: 42,
                            ),
                          ),
                        )
                      else if (item.imageUrl != null)
                        Image.network(
                          item.imageUrl!,
                          fit: BoxFit.cover,
                          cacheWidth: 320,
                          filterQuality: FilterQuality.low,
                          errorBuilder: (_, __, ___) => _buildFallbackArt(),
                        )
                      else
                        _buildFallbackArt(),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: Container(
                          padding: const EdgeInsets.fromLTRB(8, 18, 8, 8),
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.transparent,
                                Colors.black.withValues(alpha: 0.85),
                              ],
                            ),
                          ),
                          child: Text(
                            item.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              height: 1.15,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildSearchResults() {
    final query = _searchQuery.trim().toLowerCase();
    final playlistsToDisplay = _searchResults.isNotEmpty
        ? _searchResults
        : (query.isEmpty
              ? _activePlaylists
              : _activePlaylists
                    .where(
                      (p) =>
                          p.name.toLowerCase().contains(query) ||
                          p.tracks.any(
                            (t) =>
                                t.name.toLowerCase().contains(query) ||
                                t.artist.toLowerCase().contains(query),
                          ),
                    )
                    .toList());
    const quickTags = ['Pop', 'Chill', 'Hip-Hop', 'Indie', 'Workout'];

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      color: scheme.surfaceContainerLowest,
      padding: const EdgeInsets.fromLTRB(32, 24, 32, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            height: 54,
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(28),
              border: Border.all(
                color: scheme.outlineVariant.withValues(alpha: 0.5),
              ),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Row(
              children: [
                Icon(
                  Icons.search_rounded,
                  color: scheme.onSurfaceVariant,
                  size: 24,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _searchController,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: scheme.onSurface,
                      fontWeight: FontWeight.w500,
                    ),
                    cursorColor: scheme.primary,
                    decoration: InputDecoration(
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      hintText: _s(
                        'spotify_search_hint',
                        'Search songs, albums, playlists...',
                      ),
                      hintStyle: theme.textTheme.bodyLarge?.copyWith(
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.65),
                      ),
                    ),
                    onChanged: (value) {
                      setState(() => _searchQuery = value);
                      _searchDebounce?.cancel();
                      final trimmed = value.trim();
                      if (trimmed.isEmpty) {
                        setState(() => _searchResults = []);
                      } else if (trimmed.length >= 2) {
                        final seq = ++_searchSeq;
                        _searchDebounce = Timer(
                          const Duration(milliseconds: 300),
                          () {
                            if (seq == _searchSeq) _performSearch(trimmed);
                          },
                        );
                      }
                    },
                    onSubmitted: (value) {
                      _searchDebounce?.cancel();
                      setState(() => _searchQuery = value);
                      if (value.trim().isNotEmpty) {
                        _performSearch(value.trim());
                      }
                    },
                  ),
                ),
                if (_searchQuery.isNotEmpty)
                  IconButton(
                    icon: Icon(
                      Icons.close_rounded,
                      color: scheme.onSurfaceVariant,
                    ),
                    tooltip: 'Clear search',
                    onPressed: () {
                      _searchController.clear();
                      setState(() {
                        _searchQuery = '';
                        _searchResults = [];
                      });
                    },
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          if (query.isEmpty)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: quickTags
                  .map(
                    (tag) => ActionChip(
                      label: Text(tag),
                      onPressed: () {
                        _searchController.text = tag;
                        setState(() => _searchQuery = tag);
                        _performSearch(tag);
                      },
                    ),
                  )
                  .toList(),
            )
          else
            Text(
              'Results for "$_searchQuery"',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.72),
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
          const SizedBox(height: 16),
          Expanded(
            child: playlistsToDisplay.isEmpty
                ? Center(
                    child: Text(
                      query.isEmpty
                          ? 'Type to search Spotify'
                          : 'No results found for "$_searchQuery"',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.55),
                        fontSize: 16,
                      ),
                    ),
                  )
                : ListView.builder(
                    physics: const BouncingScrollPhysics(
                      parent: AlwaysScrollableScrollPhysics(),
                    ),
                    itemCount: playlistsToDisplay.length,
                    itemBuilder: (context, index) {
                      final item = playlistsToDisplay[index];
                      final subtitle =
                          item.tracks.isNotEmpty &&
                              item.id.startsWith('search-')
                          ? item.tracks.first.artist
                          : item.owner;
                      return _BouncyPress(
                        onTap: () {
                          if (item.tracks.isNotEmpty &&
                              item.id.startsWith('search-')) {
                            _playTrack(item.tracks.first);
                          } else {
                            _loadPlaylistTracks(item);
                          }
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: 8,
                            horizontal: 4,
                          ),
                          child: Row(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Container(
                                  width: 56,
                                  height: 56,
                                  color: const Color(0xFF1F2937),
                                  child: item.isLikedSongs
                                      ? Container(
                                          decoration: const BoxDecoration(
                                            gradient: LinearGradient(
                                              colors: [
                                                Color(0xFF450AF5),
                                                Color(0xFF8E8EE5),
                                              ],
                                              begin: Alignment.topLeft,
                                              end: Alignment.bottomRight,
                                            ),
                                          ),
                                          child: const Center(
                                            child: Icon(
                                              Icons.favorite,
                                              color: Colors.white,
                                              size: 26,
                                            ),
                                          ),
                                        )
                                      : (item.imageUrl != null
                                            ? Image.network(
                                                item.imageUrl!,
                                                fit: BoxFit.cover,
                                                cacheWidth: 160,
                                                filterQuality:
                                                    FilterQuality.low,
                                                errorBuilder: (_, __, ___) =>
                                                    _buildFallbackArt(),
                                              )
                                            : _buildFallbackArt()),
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 17,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    if (subtitle.isNotEmpty) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        subtitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: Colors.white.withValues(
                                            alpha: 0.65,
                                          ),
                                          fontSize: 14,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              Icon(
                                item.id.startsWith('search-')
                                    ? Icons.play_arrow_rounded
                                    : Icons.chevron_right_rounded,
                                color: Colors.white54,
                                size: 24,
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildLibraryScreen() {
    return ListView.builder(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
      itemCount: _activePlaylists.length,
      itemBuilder: (context, index) {
        final playlist = _activePlaylists[index];
        return ListTile(
          contentPadding: const EdgeInsets.symmetric(vertical: 8),
          leading: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Container(
              width: 56,
              height: 56,
              color: const Color(0xFF1F2937),
              child: playlist.isLikedSongs
                  ? const Icon(Icons.favorite, color: Colors.white, size: 28)
                  : (playlist.imageUrl != null
                        ? Image.network(
                            playlist.imageUrl!,
                            fit: BoxFit.cover,
                            cacheWidth: 112,
                            filterQuality: FilterQuality.low,
                            errorBuilder: (_, __, ___) => _buildFallbackArt(),
                          )
                        : _buildFallbackArt()),
            ),
          ),
          title: Text(
            playlist.name,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.w600,
            ),
          ),
          subtitle: Text(
            '${playlist.owner} • ${playlist.tracks.isNotEmpty ? "${playlist.tracks.length} songs" : "Playlist"}',
            style: const TextStyle(color: Color(0xFF6B7280), fontSize: 14),
          ),
          trailing: const Icon(Icons.chevron_right, color: Color(0xFF6B7280)),
          onTap: () => _loadPlaylistTracks(playlist),
        );
      },
    );
  }

  Widget _buildSearchInputScreen() {
    return Container(
      color: const Color(0xFF0D0D10),
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconButton.filledTonal(
                style: IconButton.styleFrom(
                  backgroundColor: Colors.white.withValues(alpha: 0.10),
                  foregroundColor: Colors.white,
                ),
                icon: const Icon(Icons.arrow_back_rounded, size: 24),
                onPressed: () {
                  setState(() {
                    _currentModal = _CarThingModal.none;
                  });
                },
              ),
              const SizedBox(width: 16),
              const Text(
                'Search',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          Container(
            height: 60,
            decoration: BoxDecoration(
              color: const Color(0xFF1A1A22),
              borderRadius: BorderRadius.circular(30),
              border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                const Icon(
                  Icons.search_rounded,
                  color: Colors.white70,
                  size: 26,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: TextField(
                    controller: _searchController,
                    autofocus: true,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.w500,
                    ),
                    cursorColor: Colors.white,
                    decoration: InputDecoration(
                      border: InputBorder.none,
                      hintText: 'Songs, albums, playlists...',
                      hintStyle: TextStyle(
                        color: Colors.white.withValues(alpha: 0.42),
                        fontSize: 20,
                      ),
                    ),
                    onChanged: (value) {
                      _searchDebounce?.cancel();
                      final trimmed = value.trim();
                      if (trimmed.isEmpty) {
                        setState(() => _searchResults = []);
                      } else if (trimmed.length >= 2) {
                        final seq = ++_searchSeq;
                        _searchDebounce = Timer(
                          const Duration(milliseconds: 300),
                          () {
                            if (seq == _searchSeq) _performSearch(trimmed);
                          },
                        );
                      }
                    },
                    onSubmitted: (value) {
                      _searchDebounce?.cancel();
                      setState(() {
                        _searchQuery = value;
                        _currentModal = _CarThingModal.none;
                        _currentTab = 1;
                      });
                      if (value.trim().isNotEmpty) {
                        _performSearch(value.trim());
                      }
                    },
                  ),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                    ),
                  ),
                  onPressed: () {
                    final value = _searchController.text;
                    setState(() {
                      _searchQuery = value;
                      _currentModal = _CarThingModal.none;
                      _currentTab = 1;
                    });
                    if (value.trim().isNotEmpty) {
                      _performSearch(value.trim());
                    }
                  },
                  child: const Text(
                    'Search',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPlaylistScreen(_CarThingPlaylist playlist) {
    final isFollowing = _followedPlaylistIds.contains(playlist.id);
    final topColor = Color.lerp(_playlistAccentColor, Colors.black, 0.72)!;
    final bottomColor = Color.lerp(_playlistAccentColor, Colors.black, 0.56)!;

    Widget buildCover(double size) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(4),
          color: const Color(0xFF1F2937),
        ),
        clipBehavior: Clip.antiAlias,
        child: playlist.isLikedSongs
            ? Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Color(0xFF450AF5), Color(0xFF8E8EE5)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
                child: const Center(
                  child: Icon(Icons.favorite, color: Colors.white, size: 72),
                ),
              )
            : (playlist.imageUrl != null
                  ? Image.network(
                      playlist.imageUrl!,
                      fit: BoxFit.cover,
                      cacheWidth: 640,
                      filterQuality: FilterQuality.medium,
                      errorBuilder: (_, __, ___) => _buildFallbackArt(),
                    )
                  : _buildFallbackArt()),
      );
    }

    Widget buildHeaderMeta() {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            playlist.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 34,
              fontWeight: FontWeight.w800,
              height: 1.1,
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            _isLoadingTracks
                ? 'BY ${playlist.owner.toUpperCase()} • LOADING...'
                : 'BY ${playlist.owner.toUpperCase()} • ${playlist.tracks.length} SONGS',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.72),
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: 1.0,
            ),
          ),
          const SizedBox(height: 22),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              FilledButton(
                onPressed: () => _playPlaylist(playlist),
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 36,
                    vertical: 14,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(26),
                  ),
                ),
                child: const Text(
                  'PLAY',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.2,
                    fontSize: 13,
                  ),
                ),
              ),
              if (!playlist.isLikedSongs) ...[
                const SizedBox(width: 14),
                Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withValues(alpha: 0.08),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.35),
                    ),
                  ),
                  child: IconButton(
                    icon: Icon(
                      isFollowing
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      color: isFollowing ? Colors.white : Colors.white70,
                      size: 22,
                    ),
                    onPressed: () {
                      final token = _media.accessToken ?? '';
                      final nextFollowing = !isFollowing;
                      setState(() {
                        if (nextFollowing) {
                          _followedPlaylistIds.add(playlist.id);
                        } else {
                          _followedPlaylistIds.remove(playlist.id);
                        }
                      });
                      if (token.isNotEmpty) {
                        final uri = playlist.uri ?? '';
                        if (uri.startsWith('spotify:album:')) {
                          if (nextFollowing) {
                            _api.saveAlbum(playlist.id, token);
                          } else {
                            _api.removeAlbum(playlist.id, token);
                          }
                        } else if (!uri.startsWith('spotify:artist:')) {
                          if (nextFollowing) {
                            _api.followPlaylist(playlist.id, token);
                          } else {
                            _api.unfollowPlaylist(playlist.id, token);
                          }
                        }
                      }
                    },
                  ),
                ),
              ],
            ],
          ),
        ],
      );
    }

    Widget buildTrackList() {
      if (_isLoadingTracks) {
        return Center(
          child: Text(
            _s('spotify_loading_tracks', 'Loading tracks...'),
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.72),
              fontSize: 16,
              fontWeight: FontWeight.w500,
            ),
          ),
        );
      }
      return ListView.builder(
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        padding: const EdgeInsets.only(top: 12, bottom: 32),
        itemCount: playlist.tracks.length,
        itemBuilder: (context, index) {
          final track = playlist.tracks[index];
          return Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () => _playTrack(track, contextUri: playlist.uri),
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: 12,
                  horizontal: 8,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            track.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            track.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.62),
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.play_arrow_rounded,
                      color: Colors.white.withValues(alpha: 0.55),
                      size: 22,
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
    }

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [topColor, bottomColor],
        ),
      ),
      padding: const EdgeInsets.fromLTRB(48, 24, 48, 16),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 600;
          final coverSize = wide ? 248.0 : 104.0;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IconButton(
                icon: const Icon(
                  Icons.arrow_back_rounded,
                  color: Colors.white,
                  size: 30,
                ),
                tooltip: 'Back',
                onPressed: () {
                  setState(() {
                    _currentModal = _CarThingModal.none;
                  });
                },
              ),
              const SizedBox(height: 20),
              if (wide)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: coverSize,
                          child: SingleChildScrollView(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                buildCover(coverSize),
                                const SizedBox(height: 18),
                                Text(
                                  playlist.owner,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.72),
                                    fontSize: 14,
                                    height: 1.4,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 52),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              buildHeaderMeta(),
                              const SizedBox(height: 28),
                              Expanded(child: buildTrackList()),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else ...[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    buildCover(coverSize),
                    const SizedBox(width: 20),
                    Expanded(child: buildHeaderMeta()),
                  ],
                ),
                const SizedBox(height: 16),
                Expanded(child: buildTrackList()),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _buildPlayerScreen() {
    final theme = Theme.of(context);
    final topColor = Color.lerp(_playerAccentColor, Colors.black, 0.58)!;
    final bottomColor = Color.lerp(_playerAccentColor, Colors.black, 0.38)!;
    final cardColor = Color.lerp(
      _playerAccentColor,
      Colors.black,
      0.16,
    )!.withValues(alpha: 0.92);
    final token = _media.accessToken ?? '';
    final trackId = _media.trackId ?? '';
    final canLike = token.isNotEmpty && trackId.isNotEmpty;
    final deviceLabel =
        (_media.deviceName != null && _media.deviceName!.isNotEmpty)
        ? _media.deviceName!
        : 'Devices';

    Future<void> toggleLike() async {
      final nextLiked = !_isLiked;
      setState(() => _isLiked = nextLiked);
      if (nextLiked) {
        await _api.likeTrack(trackId, token);
      } else {
        await _api.unlikeTrack(trackId, token);
      }
    }

    final soloistActive = _soloist.canControl && _soloist.currentState.isActive;
    final canSeek = _soloist.canControl || token.isNotEmpty;

    Future<void> seekToPosition(int posMs) async {
      final clamped = posMs.clamp(0, _media.durationMs > 0 ? _media.durationMs : 86400000);
      final duration = _media.durationMs;
      if (duration > 0) {
        _progress.value = (clamped / duration).clamp(0.0, 1.0);
      }
      setState(() {
        _media = MediaState(
          isConfigured: _media.isConfigured,
          isPlaying: _media.isPlaying,
          title: _media.title,
          artist: _media.artist,
          album: _media.album,
          albumArtUrl: _media.albumArtUrl,
          trackId: _media.trackId,
          progressMs: clamped,
          durationMs: _media.durationMs,
          volumePercent: _media.volumePercent,
          deviceId: _media.deviceId,
          deviceName: _media.deviceName,
          accessToken: _media.accessToken,
          receivedAt: DateTime.now(),
        );
      });
      if (soloistActive) {
        _soloist.seek(clamped);
      } else if (token.isNotEmpty) {
        await _api.seekTo(token, clamped, deviceId: _media.deviceId);
      } else {
        _soloist.seek(clamped);
      }
    }

    Future<void> handlePrev() async {
      if (soloistActive) {
        if (!_soloist.skipPrevious()) {
          widget.daemonService.skipPrevious();
        }
        return;
      }
      if (token.isNotEmpty &&
          await _api.previousTrack(token, deviceId: _media.deviceId)) {
        widget.daemonService.requestMediaStatus();
        return;
      }
      if (!_soloist.skipPrevious()) {
        widget.daemonService.skipPrevious();
      }
    }

    Future<void> handlePlayPause() async {
      if (soloistActive) {
        final ok = _media.isPlaying ? _soloist.pause() : _soloist.play();
        if (!ok) {
          widget.daemonService.togglePlayback();
        }
        return;
      }
      if (token.isNotEmpty) {
        final ok = _media.isPlaying
            ? await _api.pausePlayback(token, deviceId: _media.deviceId)
            : await _api.startPlayback(token, deviceId: _media.deviceId);
        if (ok) {
          widget.daemonService.requestMediaStatus();
          return;
        }
      }
      final ok = _media.isPlaying ? _soloist.pause() : _soloist.play();
      if (!ok) {
        widget.daemonService.togglePlayback();
      }
    }

    Future<void> handleNext() async {
      if (soloistActive) {
        if (!_soloist.skipNext()) {
          widget.daemonService.skipNext();
        }
        return;
      }
      if (token.isNotEmpty &&
          await _api.nextTrack(token, deviceId: _media.deviceId)) {
        widget.daemonService.requestMediaStatus();
        return;
      }
      if (!_soloist.skipNext()) {
        widget.daemonService.skipNext();
      }
    }

    Widget buildSeekBar() {
      return RepaintBoundary(
        child: ValueListenableBuilder<double>(
          valueListenable: _progress,
          builder: (context, progress, _) {
            final durationMs = _media.durationMs > 0 ? _media.durationMs : 1;
            final currentMs = (progress * durationMs).round();
            final remainingMs = (_media.durationMs - currentMs).clamp(
              0,
              durationMs,
            );
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _SquigglySeekBar(
                  value: progress.clamp(0.0, 1.0),
                  isPlaying: _media.isPlaying,
                  onChanged: !canSeek
                      ? null
                      : (v) {
                          _progress.value = v;
                        },
                  onChangeEnd: !canSeek
                      ? null
                      : (v) {
                          final posMs = (v * durationMs).round();
                          seekToPosition(posMs);
                        },
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        _formatDuration(currentMs),
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.82),
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      Text(
                        '-${_formatDuration(remainingMs)}',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.82),
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      );
    }

    Widget buildTransportRow() {
      final tonalStyle = IconButton.styleFrom(
        minimumSize: const Size(52, 52),
        backgroundColor: Colors.white.withValues(alpha: 0.16),
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      );
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconButton.filledTonal(
            style: tonalStyle,
            icon: const Icon(Icons.skip_previous_rounded),
            iconSize: 28,
            tooltip: 'Previous',
            onPressed: handlePrev,
          ),
          const SizedBox(width: 8),
          IconButton.filled(
            style: IconButton.styleFrom(
              minimumSize: const Size(84, 56),
              backgroundColor: Colors.white,
              foregroundColor: Colors.black,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(_media.isPlaying ? 18 : 28),
              ),
            ),
            icon: Icon(
              _media.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
            ),
            iconSize: 34,
            tooltip: _media.isPlaying ? 'Pause' : 'Play',
            onPressed: handlePlayPause,
          ),
          const SizedBox(width: 8),
          IconButton.filledTonal(
            style: tonalStyle,
            icon: const Icon(Icons.skip_next_rounded),
            iconSize: 28,
            tooltip: 'Next',
            onPressed: handleNext,
          ),
        ],
      );
    }

    Widget buildVolumeBar() {
      final canVolume = _media.isConfigured || _soloist.canControl;
      return ValueListenableBuilder<int?>(
        valueListenable: _volumeDraft,
        builder: (context, draft, _) {
          final currentVol = draft ?? _media.volumePercent;
          return Row(
            children: [
              IconButton(
                icon: const Icon(Icons.volume_down_rounded),
                color: Colors.white70,
                iconSize: 24,
                onPressed: !canVolume
                    ? null
                    : () => _applySpotifyVolume(token, currentVol - 10),
              ),
              Expanded(
                child: SliderTheme(
                  data: theme.sliderTheme.copyWith(
                    trackHeight: 5,
                    activeTrackColor: Colors.white,
                    inactiveTrackColor: Colors.white.withValues(alpha: 0.24),
                    thumbColor: Colors.white,
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 6,
                    ),
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 13,
                    ),
                  ),
                  child: Slider(
                    value: currentVol.toDouble().clamp(0, 100).toDouble(),
                    max: 100,
                    divisions: 100,
                    label: '$currentVol%',
                    onChanged: !canVolume
                        ? null
                        : (value) => _volumeDraft.value = value.round(),
                    onChangeEnd: !canVolume
                        ? null
                        : (value) => _applySpotifyVolume(token, value.round()),
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.volume_up_rounded),
                color: Colors.white70,
                iconSize: 24,
                onPressed: !canVolume
                    ? null
                    : () => _applySpotifyVolume(token, currentVol + 10),
              ),
            ],
          );
        },
      );
    }

    Widget buildFloatingPlaybackCard({double? width}) {
      return Material(
        color: cardColor,
        elevation: 8,
        borderRadius: BorderRadius.circular(24),
        clipBehavior: Clip.antiAlias,
        child: Container(
          width: width,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
          ),
          padding: const EdgeInsets.fromLTRB(18, 14, 14, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () {
                  setState(() => _playerCardExpanded = !_playerCardExpanded);
                },
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _media.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _media.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.8),
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: Icon(
                        _isLiked
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        color: canLike ? Colors.white : Colors.white38,
                      ),
                      iconSize: 20,
                      visualDensity: VisualDensity.compact,
                      tooltip: _isLiked ? 'Unlike' : 'Like',
                      onPressed: canLike ? toggleLike : null,
                    ),
                    IconButton(
                      icon: Icon(
                        _playerCardExpanded
                            ? Icons.keyboard_arrow_down_rounded
                            : Icons.keyboard_arrow_up_rounded,
                        color: Colors.white,
                      ),
                      iconSize: 22,
                      visualDensity: VisualDensity.compact,
                      tooltip: _playerCardExpanded
                          ? 'Collapse controls'
                          : 'Expand controls',
                      onPressed: () {
                        setState(
                          () => _playerCardExpanded = !_playerCardExpanded,
                        );
                      },
                    ),
                  ],
                ),
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 340),
                curve: Curves.easeOutBack,
                alignment: Alignment.center,
                child: _playerCardExpanded
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(height: 6),
                          buildSeekBar(),
                          const SizedBox(height: 6),
                          buildTransportRow(),
                          const SizedBox(height: 4),
                          buildVolumeBar(),
                        ],
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      );
    }

    Widget buildTopPill() {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.36),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: const Icon(
                Icons.arrow_back_rounded,
                color: Colors.white,
                size: 22,
              ),
              visualDensity: VisualDensity.compact,
              tooltip: 'Browse library',
              onPressed: () {
                setState(() {
                  _currentModal = _CarThingModal.none;
                });
              },
            ),
            IconButton(
              icon: const Icon(
                Icons.speaker_group_rounded,
                color: Colors.white,
                size: 20,
              ),
              visualDensity: VisualDensity.compact,
              tooltip: deviceLabel,
              onPressed: token.isEmpty ? null : () => _openDevicePicker(token),
            ),
          ],
        ),
      );
    }

    Widget buildRightModeToggle() {
      return Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.36),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              style: IconButton.styleFrom(
                backgroundColor: !_showLyrics
                    ? Colors.white.withValues(alpha: 0.18)
                    : Colors.transparent,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              icon: const Icon(Icons.queue_music_rounded, size: 20),
              tooltip: _s('spotify_queue', 'Queue'),
              onPressed: () => setState(() => _showLyrics = false),
            ),
            const SizedBox(width: 4),
            IconButton(
              style: IconButton.styleFrom(
                backgroundColor: _showLyrics
                    ? Colors.white.withValues(alpha: 0.18)
                    : Colors.transparent,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              icon: const Icon(Icons.lyrics_rounded, size: 20),
              tooltip: _s('spotify_lyrics', 'Lyrics'),
              onPressed: () {
                setState(() => _showLyrics = true);
                _loadLyricsForCurrentTrack();
              },
            ),
          ],
        ),
      );
    }

    return RepaintBoundary(
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [topColor, bottomColor],
          ),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 600;
            if (!wide) {
              final panel = _showLyrics
                  ? _buildLyricsPanel(theme, token)
                  : _buildQueuePanel();
              if (constraints.maxHeight < 420) {
                return SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [buildTopPill(), buildRightModeToggle()],
                      ),
                      const SizedBox(height: 12),
                      SizedBox(height: 140, child: panel),
                      const SizedBox(height: 12),
                      buildFloatingPlaybackCard(),
                    ],
                  ),
                );
              }
              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [buildTopPill(), buildRightModeToggle()],
                    ),
                    const SizedBox(height: 12),
                    Expanded(child: panel),
                    const SizedBox(height: 12),
                    buildFloatingPlaybackCard(),
                  ],
                ),
              );
            }

            final halfWidth = constraints.maxWidth * 0.5;
            final artWidth = (constraints.maxWidth * 0.56).clamp(340.0, 760.0);
            final cardWidth = (halfWidth - 96).clamp(280.0, 440.0);
            final cardLeft = ((halfWidth - cardWidth) / 2).clamp(24.0, 140.0);

            return Stack(
              children: [
                if (_media.albumArtUrl != null)
                  Positioned.fill(
                    child: RepaintBoundary(
                      child: ImageFiltered(
                        imageFilter: ui.ImageFilter.blur(
                          sigmaX: 16,
                          sigmaY: 16,
                          tileMode: TileMode.mirror,
                        ),
                        child: Image.network(
                          _media.albumArtUrl!,
                          fit: BoxFit.cover,
                          cacheWidth: 160,
                          filterQuality: FilterQuality.medium,
                          errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                        ),
                      ),
                    ),
                  ),
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          topColor.withValues(alpha: 0.72),
                          bottomColor.withValues(alpha: 0.64),
                        ],
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: artWidth,
                  child: ShaderMask(
                    shaderCallback: (rect) {
                      return const LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        stops: [0.0, 0.45, 1.0],
                        colors: [
                          Colors.black,
                          Colors.black,
                          Colors.transparent,
                        ],
                      ).createShader(rect);
                    },
                    blendMode: BlendMode.dstIn,
                    child: _media.albumArtUrl != null
                        ? Image.network(
                            _media.albumArtUrl!,
                            fit: BoxFit.cover,
                            cacheWidth: 800,
                            filterQuality: FilterQuality.medium,
                            errorBuilder: (_, __, ___) => _buildFallbackArt(),
                          )
                        : _buildFallbackArt(),
                  ),
                ),
                Positioned.fill(
                  left: halfWidth,
                  child: _showLyrics
                      ? Padding(
                          padding: const EdgeInsets.only(left: 16, right: 36),
                          child: _buildLyricsPanel(theme, token),
                        )
                      : Padding(
                          padding: const EdgeInsets.fromLTRB(16, 36, 36, 88),
                          child: _buildQueuePanel(),
                        ),
                ),
                Positioned(left: 28, top: 24, child: buildTopPill()),
                Positioned(
                  left: cardLeft,
                  bottom: 24,
                  child: buildFloatingPlaybackCard(width: cardWidth),
                ),
                Positioned(
                  right: 28,
                  bottom: 24,
                  child: buildRightModeToggle(),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildQueuePanel() {
    List<_CarThingTrack> nextTracks;
    if (_queueTracks.isNotEmpty) {
      nextTracks = _queueTracks.where((t) => t.id != _media.trackId).toList();
    } else {
      final playlistTracks =
          _selectedPlaylist?.tracks ?? const <_CarThingTrack>[];
      final currentIdx = playlistTracks.indexWhere(
        (t) => t.id == _media.trackId || t.name == _media.title,
      );
      nextTracks = currentIdx >= 0
          ? playlistTracks.skip(currentIdx + 1).toList()
          : playlistTracks;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _s('spotify_now_playing', 'Now Playing'),
          style: TextStyle(
            color: Colors.white,
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 56,
                  height: 56,
                  child: _media.albumArtUrl != null
                      ? Image.network(
                          _media.albumArtUrl!,
                          fit: BoxFit.cover,
                          cacheWidth: 160,
                          errorBuilder: (_, __, ___) => _buildFallbackArt(),
                        )
                      : _buildFallbackArt(),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _media.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _media.album.isNotEmpty
                          ? '${_media.artist} — ${_media.album}'
                          : _media.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.72),
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        Text(
          _s('spotify_playing_next', 'Playing Next'),
          style: TextStyle(
            color: Colors.white,
            fontSize: 17,
            fontWeight: FontWeight.w700,
          ),
        ),
        if (_selectedPlaylist != null) ...[
          const SizedBox(height: 2),
          Text(
            'From ${_selectedPlaylist!.name}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.66),
              fontSize: 14,
            ),
          ),
        ],
        const SizedBox(height: 12),
        Expanded(
          child: nextTracks.isEmpty
              ? Center(
                  child: Text(
                    'Select a playlist or switch to Lyrics',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.58),
                      fontSize: 16,
                    ),
                  ),
                )
              : ListView.builder(
                  physics: const BouncingScrollPhysics(
                    parent: AlwaysScrollableScrollPhysics(),
                  ),
                  itemCount: nextTracks.length,
                  itemBuilder: (context, idx) {
                    final track = nextTracks[idx];
                    return Material(
                      color: Colors.transparent,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => _playTrack(
                          track,
                          contextUri: _selectedPlaylist?.uri,
                        ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: 10,
                          horizontal: 8,
                        ),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 28,
                              child: Text(
                                '${idx + 1}',
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.5),
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: SizedBox(
                                width: 52,
                                height: 52,
                                child: track.albumArtUrl != null
                                    ? Image.network(
                                        track.albumArtUrl!,
                                        fit: BoxFit.cover,
                                        cacheWidth: 160,
                                        errorBuilder: (_, __, ___) =>
                                            _buildFallbackArt(),
                                      )
                                    : _buildFallbackArt(),
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    track.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 17,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    track.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: Colors.white.withValues(
                                        alpha: 0.68,
                                      ),
                                      fontSize: 14,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildLyricsPanel(ThemeData theme, String token) {
    if (_isLoadingLyrics) {
      return Center(
        child: Text(
          _s('spotify_loading_lyrics', 'Loading lyrics...'),
          style: TextStyle(
            fontFamily: 'GoogleSansFlex',
            color: Colors.white70,
            fontSize: 24,
          ),
        ),
      );
    }
    final res = _lyricsResult;
    if (res == null || res.lines.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(20),
        child: Center(
          child: Text(
            'No lyrics found for ${_media.title}',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: 'GoogleSansFlex',
              color: Colors.white70,
              fontSize: 24,
            ),
          ),
        ),
      );
    }
    return ValueListenableBuilder<int>(
      valueListenable: _activeLyricIndex,
      builder: (context, activeIdx, _) {

        if (activeIdx >= 0 &&
            activeIdx != _lastScrolledLyricIndex &&
            _lyricsScrollController.hasClients) {
          _lastScrolledLyricIndex = activeIdx;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || !_lyricsScrollController.hasClients) return;
            final posState = _lyricsScrollController.position;
            final target =
                (activeIdx * 72.0 - posState.viewportDimension * 0.36).clamp(
                  0.0,
                  posState.maxScrollExtent,
                );
            _lyricsScrollController.animateTo(
              target,
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeOutCubic,
            );
          });
        }

        return ShaderMask(
          shaderCallback: (rect) {
            return const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: [0.0, 0.12, 0.86, 1.0],
              colors: [
                Colors.transparent,
                Colors.black,
                Colors.black,
                Colors.transparent,
              ],
            ).createShader(rect);
          },
          blendMode: BlendMode.dstIn,
          child: ListView.builder(
            controller: _lyricsScrollController,
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            padding: const EdgeInsets.symmetric(vertical: 120),
            itemCount: res.lines.length,
            itemBuilder: (context, idx) {
              final line = res.lines[idx];
              final isActive = idx == activeIdx;
              final ts = line.timestamp;
              return InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: (ts != null && _soloist.canControl)
                    ? () {
                        _soloist.seek(ts.inMilliseconds);
                      }
                    : null,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 72),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 10,
                    ),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 180),
                        style: TextStyle(
                          fontFamily: 'GoogleSansFlex',
                          fontSize: isActive ? 34 : 26,
                          height: 1.28,
                          color: isActive
                              ? Colors.white
                              : Colors.white.withValues(alpha: 0.36),
                          fontWeight: isActive
                              ? FontWeight.w800
                              : FontWeight.w600,
                        ),
                        child: Text(line.text),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildFallbackArt() {
    return Container(
      color: const Color(0xFF1F2937),
      child: const Center(
        child: Icon(Icons.music_note, color: Color(0xFF4B5563), size: 48),
      ),
    );
  }
}

class _SquigglySeekBar extends StatefulWidget {
  final double value;
  final bool isPlaying;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;

  const _SquigglySeekBar({
    required this.value,
    required this.isPlaying,
    this.onChanged,
    this.onChangeEnd,
  });

  @override
  State<_SquigglySeekBar> createState() => _SquigglySeekBarState();
}

class _SquigglySeekBarState extends State<_SquigglySeekBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _phaseController;
  double? _dragValue;

  @override
  void initState() {
    super.initState();
    _phaseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
    if (widget.isPlaying) {
      _phaseController.repeat();
    }
  }

  @override
  void didUpdateWidget(_SquigglySeekBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPlaying != oldWidget.isPlaying) {
      if (widget.isPlaying) {
        _phaseController.repeat();
      } else {
        _phaseController.stop();
      }
    }
  }

  @override
  void dispose() {
    _phaseController.dispose();
    super.dispose();
  }

  double _fractionForLocalDx(double dx, double width) {
    const pad = 8.0;
    final usable = (width - pad * 2).clamp(1.0, double.infinity);
    return ((dx - pad) / usable).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onChanged != null;
    final shown = (_dragValue ?? widget.value).clamp(0.0, 1.0);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: !enabled
              ? null
              : (details) {
                  final v = _fractionForLocalDx(
                    details.localPosition.dx,
                    width,
                  );
                  widget.onChanged?.call(v);
                  widget.onChangeEnd?.call(v);
                },
          onHorizontalDragStart: !enabled
              ? null
              : (details) {
                  final v = _fractionForLocalDx(
                    details.localPosition.dx,
                    width,
                  );
                  setState(() => _dragValue = v);
                  widget.onChanged?.call(v);
                },
          onHorizontalDragUpdate: !enabled
              ? null
              : (details) {
                  final v = _fractionForLocalDx(
                    details.localPosition.dx,
                    width,
                  );
                  setState(() => _dragValue = v);
                  widget.onChanged?.call(v);
                },
          onHorizontalDragEnd: !enabled
              ? null
              : (_) {
                  final v = _dragValue ?? shown;
                  setState(() => _dragValue = null);
                  widget.onChangeEnd?.call(v);
                },
          child: SizedBox(
            height: 28,
            child: RepaintBoundary(
              child: CustomPaint(
                size: Size(width, 28),
                painter: _SquigglySeekBarPainter(
                  value: shown,
                  phaseAnimation: _phaseController,
                  amplitude: widget.isPlaying ? 3.2 : 0.0,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SquigglySeekBarPainter extends CustomPainter {
  final double value;
  final Animation<double> phaseAnimation;
  final double amplitude;

  _SquigglySeekBarPainter({
    required this.value,
    required this.phaseAnimation,
    required this.amplitude,
  }) : super(repaint: phaseAnimation);

  @override
  void paint(Canvas canvas, Size size) {
    final phase = phaseAnimation.value * 2 * math.pi;
    const pad = 8.0;
    final startX = pad;
    final endX = size.width - pad;
    final trackWidth = (endX - startX).clamp(1.0, double.infinity);
    final thumbX = startX + trackWidth * value;
    final centerY = size.height / 2;

    final inactivePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.28)
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    if (thumbX < endX - 6) {
      canvas.drawLine(
        Offset(thumbX + 6, centerY),
        Offset(endX, centerY),
        inactivePaint,
      );
    }

    final activePaint = Paint()
      ..color = Colors.white
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    if (thumbX > startX + 2) {
      final path = Path();
      final activeEnd = (thumbX - 5).clamp(startX, endX);
      const wavelength = 24.0;
      for (double x = startX; x <= activeEnd; x += 2.0) {
        final y =
            centerY +
            amplitude *
                math.sin(((x - startX) / wavelength) * 2 * math.pi - phase);
        if (x == startX) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(path, activePaint);
    }

    final thumbPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(thumbX, centerY), width: 5, height: 18),
        const Radius.circular(3),
      ),
      thumbPaint,
    );
  }

  @override
  bool shouldRepaint(_SquigglySeekBarPainter oldDelegate) {
    return oldDelegate.value != value ||
        oldDelegate.phaseAnimation != phaseAnimation ||
        oldDelegate.amplitude != amplitude;
  }
}

class _BouncyPress extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;

  const _BouncyPress({required this.child, this.onTap});

  @override
  State<_BouncyPress> createState() => _BouncyPressState();
}

class _BouncyPressState extends State<_BouncyPress> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: widget.onTap == null
          ? null
          : (_) => setState(() => _pressed = true),
      onTapUp: widget.onTap == null
          ? null
          : (_) => setState(() => _pressed = false),
      onTapCancel: widget.onTap == null
          ? null
          : () => setState(() => _pressed = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _pressed ? 0.94 : 1.0,
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOutBack,
        child: widget.child,
      ),
    );
  }
}

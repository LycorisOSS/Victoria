//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:async';
import 'package:flutter/material.dart';

import '../models/assistant_state.dart';
import '../services/daemon_client.dart';
import '../services/spotify_api.dart';

enum _CarThingModal {
  none,
  player,
  playlist,
  searchInput,
}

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

  const SpotifyCarThingActivity({
    super.key,
    required this.daemonService,
    this.startInPlayer = false,
  });

  @override
  State<SpotifyCarThingActivity> createState() =>
      _SpotifyCarThingActivityState();
}

class _SpotifyCarThingActivityState extends State<SpotifyCarThingActivity> {
  final SpotifyApiClient _api = SpotifyApiClient();
  int _currentTab = 0; // 0: Home, 1: Search, 2: Your Library
  _CarThingModal _currentModal = _CarThingModal.none;
  _CarThingPlaylist? _selectedPlaylist;
  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();

  late MediaState _media;
  StreamSubscription<MediaState>? _mediaSubscription;
  Timer? _progressTimer;
  bool _isLiked = false;
  final Set<String> _followedPlaylistIds = {'top-tracks'};

  List<_CarThingPlaylist> _activePlaylists = [];
  List<_CarThingPlaylist> _searchResults = [];
  bool _isLoadingPlaylists = false;
  bool _isLoadingTracks = false;

  static final List<_CarThingPlaylist> _mockPlaylists = [
    _CarThingPlaylist(
      id: 'top-tracks',
      name: 'Liked Songs',
      owner: 'You',
      isLikedSongs: true,
      tracks: const [
        _CarThingTrack(
          id: '1',
          uri: 'spotify:track:1',
          name: 'Starboy',
          artist: 'The Weeknd, Daft Punk',
          album: 'Starboy',
          albumArtUrl:
              'https://i.scdn.co/image/ab67616d0000b2734718e2b124f79258be7bc452',
          durationMs: 230000,
        ),
        _CarThingTrack(
          id: '2',
          uri: 'spotify:track:2',
          name: 'Blinding Lights',
          artist: 'The Weeknd',
          album: 'After Hours',
          albumArtUrl:
              'https://i.scdn.co/image/ab67616d0000b2738863bc11d2aa12b54f5aeb36',
          durationMs: 200000,
        ),
        _CarThingTrack(
          id: '3',
          uri: 'spotify:track:3',
          name: 'Midnight City',
          artist: 'M83',
          album: 'Hurry Up, We\'re Dreaming',
          albumArtUrl:
              'https://i.scdn.co/image/ab67616d0000b27302f7d49b2f6b3b55a6d36e2f',
          durationMs: 243000,
        ),
        _CarThingTrack(
          id: '4',
          uri: 'spotify:track:4',
          name: 'Get Lucky',
          artist: 'Daft Punk, Pharrell Williams',
          album: 'Random Access Memories',
          albumArtUrl:
              'https://i.scdn.co/image/ab67616d0000b2739b9b36b0e22894101e5e4125',
          durationMs: 248000,
        ),
      ],
    ),
    _CarThingPlaylist(
      id: 'daily-drive',
      name: 'Daily Drive',
      owner: 'Spotify',
      imageUrl:
          'https://i.scdn.co/image/ab67706f00000002b8d0039f97d3910c85c07b46',
      tracks: const [
        _CarThingTrack(
          id: '5',
          uri: 'spotify:track:5',
          name: 'Levitating',
          artist: 'Dua Lipa',
          album: 'Future Nostalgia',
          albumArtUrl:
              'https://i.scdn.co/image/ab67616d0000b273bd26ede1ae69327010d49946',
          durationMs: 203000,
        ),
        _CarThingTrack(
          id: '6',
          uri: 'spotify:track:6',
          name: 'Save Your Tears',
          artist: 'The Weeknd',
          album: 'After Hours',
          albumArtUrl:
              'https://i.scdn.co/image/ab67616d0000b2738863bc11d2aa12b54f5aeb36',
          durationMs: 215000,
        ),
      ],
    ),
    _CarThingPlaylist(
      id: 'discover-weekly',
      name: 'Discover Weekly',
      owner: 'Spotify',
      imageUrl:
          'https://i.scdn.co/image/ab67706f000000029b9cf2a52467d025b3941457',
      tracks: const [
        _CarThingTrack(
          id: '7',
          uri: 'spotify:track:7',
          name: 'Resonance',
          artist: 'HOME',
          album: 'Odyssey',
          albumArtUrl:
              'https://i.scdn.co/image/ab67616d0000b273c6bdfc2e5b9f9116c52a0a20',
          durationMs: 212000,
        ),
      ],
    ),
    _CarThingPlaylist(
      id: 'release-radar',
      name: 'Release Radar',
      owner: 'Spotify',
      imageUrl:
          'https://i.scdn.co/image/ab67706f000000027f91a54ea746ef7174db4aa8',
      tracks: const [
        _CarThingTrack(
          id: '8',
          uri: 'spotify:track:8',
          name: 'Nightcall',
          artist: 'Kavinsky',
          album: 'OutRun',
          albumArtUrl:
              'https://i.scdn.co/image/ab67616d0000b27303e30349257e937d9fa3ce86',
          durationMs: 259000,
        ),
      ],
    ),
    _CarThingPlaylist(
      id: 'chill-tracks',
      name: 'Chill Tracks',
      owner: 'Spotify',
      imageUrl:
          'https://i.scdn.co/image/ab67706f00000002c91838841a0e5b306443cfa1',
      tracks: const [
        _CarThingTrack(
          id: '9',
          uri: 'spotify:track:9',
          name: 'Sunset Lover',
          artist: 'Petit Biscuit',
          album: 'Presence',
          albumArtUrl:
              'https://i.scdn.co/image/ab67616d0000b273ea7b33ea2c99a4c0eb62e1e0',
          durationMs: 237000,
        ),
      ],
    ),
  ];

  @override
  void initState() {
    super.initState();
    _media = widget.daemonService.currentMedia;
    _activePlaylists = List.from(_mockPlaylists);

    if (widget.startInPlayer) {
      _currentModal = _CarThingModal.player;
    }

    final initialToken = _media.accessToken;
    if (initialToken != null && initialToken.isNotEmpty) {
      _loadSpotifyPlaylists(initialToken);
    }

    _mediaSubscription = widget.daemonService.mediaEvents.listen((media) {
      if (!mounted) return;
      final tokenChanged =
          media.accessToken != null && media.accessToken != _media.accessToken;
      setState(() {
        _media = media;
      });
      _syncProgressTimer();
      if (tokenChanged && media.accessToken!.isNotEmpty) {
        _loadSpotifyPlaylists(media.accessToken!);
      }
    });
    _syncProgressTimer();
  }

  void _syncProgressTimer() {
    _progressTimer?.cancel();
    _progressTimer = null;
    if (!_media.isPlaying) return;
    _progressTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _currentModal == _CarThingModal.player) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _progressTimer?.cancel();
    _mediaSubscription?.cancel();
    _searchController.dispose();
    _api.dispose();
    super.dispose();
  }

  Future<void> _loadSpotifyPlaylists(String token) async {
    if (token.isEmpty) return;
    setState(() => _isLoadingPlaylists = true);
    try {
      final rawPlaylists = await _api.getMyPlaylists(token);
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
                (item['owner'] as Map?)?['display_name'] as String? ?? 'Spotify',
            imageUrl: imgUrl,
            uri: item['uri'] as String?,
          ),
        );
      }

      if (mounted) {
        setState(() {
          _activePlaylists = loaded;
          _isLoadingPlaylists = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingPlaylists = false);
    }
  }

  Future<void> _loadPlaylistTracks(_CarThingPlaylist playlist) async {
    final token = _media.accessToken ?? '';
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
      } else {
        final res = await _api.getPlaylist(playlist.id, token);
        if (res != null && res['tracks'] is Map) {
          final items = (res['tracks'] as Map)['items'] as List? ?? [];
          tracks = items.map((item) {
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
        }
      }

      if (mounted) {
        setState(() {
          _selectedPlaylist = _CarThingPlaylist(
            id: playlist.id,
            name: playlist.name,
            owner: playlist.owner,
            imageUrl: playlist.imageUrl,
            uri: playlist.uri,
            isLikedSongs: playlist.isLikedSongs,
            tracks: tracks,
          );
          _isLoadingTracks = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingTracks = false);
    }
  }

  Future<void> _performSearch(String query) async {
    final token = _media.accessToken ?? '';
    if (token.isEmpty) return;

    try {
      final res = await _api.search(query, token);
      if (res != null) {
        final List<_CarThingPlaylist> results = [];
        final playlistsObj = res['playlists'] as Map?;
        if (playlistsObj != null && playlistsObj['items'] is List) {
          for (final item in playlistsObj['items']) {
            if (item == null) continue;
            final images = item['images'] as List?;
            results.add(
              _CarThingPlaylist(
                id: item['id'] as String? ?? '',
                name: item['name'] as String? ?? '',
                owner:
                    (item['owner'] as Map?)?['display_name'] as String? ?? 'Spotify',
                imageUrl: (images != null && images.isNotEmpty)
                    ? images[0]['url'] as String?
                    : null,
                uri: item['uri'] as String?,
              ),
            );
          }
        }
        if (mounted) {
          setState(() {
            _searchResults = results;
          });
        }
      }
    } catch (_) {}
  }

  void _playTrack(_CarThingTrack track) {
    final token = _media.accessToken ?? '';
    if (token.isNotEmpty) {
      if (_selectedPlaylist?.isLikedSongs == true &&
          _selectedPlaylist?.tracks.isNotEmpty == true) {
        final uris =
            _selectedPlaylist!.tracks.map((t) => t.uri).toList();
        _api.play(token, uris: uris, trackUri: track.uri);
      } else {
        _api.play(
          token,
          contextUri: _selectedPlaylist?.uri,
          trackUri: track.uri,
        );
      }
    }
    widget.daemonService.sendMediaCommand('play');

    widget.daemonService.currentMedia = MediaState(
      isConfigured: true,
      isPlaying: true,
      title: track.name,
      artist: track.artist,
      album: track.album,
      albumArtUrl: track.albumArtUrl,
      progressMs: 0,
      durationMs: track.durationMs,
      accessToken: token,
      receivedAt: DateTime.now(),
    );
    setState(() {
      _media = widget.daemonService.currentMedia;
      _currentModal = _CarThingModal.player;
    });
    _syncProgressTimer();
  }

  void _playPlaylist(_CarThingPlaylist playlist) {
    final token = _media.accessToken ?? '';
    if (token.isNotEmpty && playlist.uri != null) {
      _api.play(token, contextUri: playlist.uri);
      widget.daemonService.sendMediaCommand('play');
      setState(() {
        _currentModal = _CarThingModal.player;
      });
    } else if (playlist.tracks.isNotEmpty) {
      _playTrack(playlist.tracks.first);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          child: _buildCurrentView(),
        ),
      ),
    );
  }

  Widget _buildCurrentView() {
    switch (_currentModal) {
      case _CarThingModal.player:
        return _buildPlayerScreen();
      case _CarThingModal.playlist:
        return _buildPlaylistScreen(_selectedPlaylist!);
      case _CarThingModal.searchInput:
        return _buildSearchInputScreen();
      case _CarThingModal.none:
        return _buildLayout();
    }
  }

  Widget _buildLayout() {
    return Container(
      color: Colors.black,
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildTopNavigationBar(),
          Expanded(child: _buildTabContent()),
        ],
      ),
    );
  }

  Widget _buildTopNavigationBar() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              _buildNavItem(
                index: 0,
                label: 'Home',
                activeIcon: Icons.home,
                inactiveIcon: Icons.home_outlined,
              ),
              const SizedBox(width: 24),
              _buildNavItem(
                index: 1,
                label: 'Search',
                activeIcon: Icons.search,
                inactiveIcon: Icons.search,
                onTap: () {
                  setState(() {
                    _currentTab = 1;
                    _currentModal = _CarThingModal.searchInput;
                  });
                },
              ),
              const SizedBox(width: 24),
              _buildNavItem(
                index: 2,
                label: 'Your Library',
                activeIcon: Icons.library_music,
                inactiveIcon: Icons.library_music_outlined,
              ),
            ],
          ),
          Row(
            children: [
              IconButton(
                icon: const Icon(
                  Icons.music_note,
                  color: Color(0xFF15803D), // Tailwind text-green-700
                  size: 28,
                ),
                onPressed: () {
                  setState(() {
                    _currentModal = _CarThingModal.player;
                  });
                },
                tooltip: 'Now Playing',
              ),
              const SizedBox(width: 8),
              IconButton(
                icon: const Icon(
                  Icons.close,
                  color: Color(0xFF9CA3AF),
                  size: 28,
                ),
                onPressed: () {
                  Navigator.of(context).pop();
                },
                tooltip: 'Close Spotify',
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildNavItem({
    required int index,
    required String label,
    required IconData activeIcon,
    required IconData inactiveIcon,
    VoidCallback? onTap,
  }) {
    final isActive = _currentTab == index;
    final color = isActive ? Colors.white : const Color(0xFF6B7280);

    return GestureDetector(
      onTap: onTap ?? () => setState(() => _currentTab = index),
      child: Container(
        padding: const EdgeInsets.only(bottom: 6),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: isActive
                  ? const Color(0xFF15803D)
                  : Colors.transparent, // Tailwind border-green-700
              width: 4,
            ),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isActive ? activeIcon : inactiveIcon,
              size: 26,
              color: color,
            ),
            const SizedBox(width: 8),
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 22,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.3,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTabContent() {
    switch (_currentTab) {
      case 0:
        return _isLoadingPlaylists
            ? const Center(
                child: CircularProgressIndicator(
                  valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF15803D)),
                ),
              )
            : _buildHomePlaylistsCarousel(_activePlaylists);
      case 1:
        return _buildSearchResults();
      case 2:
        return _buildLibraryScreen();
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _buildHomePlaylistsCarousel(List<_CarThingPlaylist> playlists) {
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
      scrollDirection: Axis.horizontal,
      physics: const BouncingScrollPhysics(),
      itemCount: playlists.length,
      itemBuilder: (context, index) {
        final playlist = playlists[index];
        final isLast = index == playlists.length - 1;

        return GestureDetector(
          onTap: () => _loadPlaylistTracks(playlist),
          child: Container(
            width: 176,
            margin: EdgeInsets.only(right: isLast ? 80 : 32),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    width: 176,
                    height: 176,
                    color: const Color(0xFF1F2937),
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
                              child: Icon(
                                Icons.favorite,
                                color: Colors.white,
                                size: 64,
                              ),
                            ),
                          )
                        : (playlist.imageUrl != null
                            ? Image.network(
                                playlist.imageUrl!,
                                fit: BoxFit.cover,
                                cacheWidth: 352,
                                filterQuality: FilterQuality.low,
                                errorBuilder: (_, __, ___) =>
                                    _buildFallbackArt(),
                              )
                            : _buildFallbackArt()),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  playlist.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.2,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  playlist.owner,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFF6B7280),
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildSearchResults() {
    final query = _searchQuery.trim().toLowerCase();
    final playlistsToDisplay = _searchResults.isNotEmpty
        ? _searchResults
        : (query.isEmpty
            ? _activePlaylists
            : _activePlaylists
                .where((p) =>
                    p.name.toLowerCase().contains(query) ||
                    p.tracks.any((t) =>
                        t.name.toLowerCase().contains(query) ||
                        t.artist.toLowerCase().contains(query)))
                .toList());

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (query.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
            child: Text(
              'Results for "$_searchQuery"',
              style: const TextStyle(
                color: Color(0xFF9CA3AF),
                fontSize: 18,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        Expanded(child: _buildHomePlaylistsCarousel(playlistsToDisplay)),
      ],
    );
  }

  Widget _buildLibraryScreen() {
    return ListView.builder(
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
      color: Colors.black,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                icon: const Icon(Icons.close, color: Colors.white, size: 32),
                onPressed: () {
                  setState(() {
                    _currentModal = _CarThingModal.none;
                  });
                },
              ),
              const Text(
                'Search',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 24,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 48),
            ],
          ),
          const SizedBox(height: 24),
          TextField(
            controller: _searchController,
            autofocus: true,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 28,
              fontWeight: FontWeight.w500,
            ),
            cursorColor: const Color(0xFF15803D),
            decoration: const InputDecoration(
              hintText: 'Taylor Swift',
              hintStyle: TextStyle(
                color: Color(0xFF374151),
                fontSize: 28,
                fontWeight: FontWeight.w500,
              ),
              enabledBorder: UnderlineInputBorder(
                borderSide: BorderSide(color: Color(0xFF1F2937), width: 2),
              ),
              focusedBorder: UnderlineInputBorder(
                borderSide: BorderSide(color: Color(0xFF15803D), width: 2),
              ),
            ),
            onChanged: (value) {
              if (value.trim().length >= 2) {
                _performSearch(value.trim());
              }
            },
            onSubmitted: (value) {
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
        ],
      ),
    );
  }

  Widget _buildPlaylistScreen(_CarThingPlaylist playlist) {
    final isFollowing = _followedPlaylistIds.contains(playlist.id);

    return Container(
      color: Colors.black,
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        playlist.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 32,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _isLoadingTracks
                            ? 'Loading songs...'
                            : '${playlist.tracks.length} songs',
                        style: const TextStyle(
                          color: Color(0xFF9CA3AF),
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: Icon(
                        isFollowing ? Icons.favorite : Icons.favorite_border,
                        color: const Color(0xFF16A34A),
                        size: 38,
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
                          if (nextFollowing) {
                            _api.followPlaylist(playlist.id, token);
                          } else {
                            _api.unfollowPlaylist(playlist.id, token);
                          }
                        }
                      },
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      icon: const Icon(
                        Icons.play_circle_fill,
                        color: Color(0xFF16A34A),
                        size: 46,
                      ),
                      onPressed: () => _playPlaylist(playlist),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      icon: const Icon(
                        Icons.close,
                        color: Colors.white,
                        size: 30,
                      ),
                      onPressed: () {
                        setState(() {
                          _currentModal = _CarThingModal.none;
                        });
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: _isLoadingTracks
                ? const Center(
                    child: CircularProgressIndicator(
                      valueColor:
                          AlwaysStoppedAnimation<Color>(Color(0xFF16A34A)),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    itemCount: playlist.tracks.length,
                    itemBuilder: (context, index) {
                      final track = playlist.tracks[index];
                      return GestureDetector(
                        onTap: () => _playTrack(track),
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 16),
                          color: Colors.transparent,
                          child: Row(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(4),
                                child: Container(
                                  width: 60,
                                  height: 60,
                                  color: const Color(0xFF1F2937),
                                  child: track.albumArtUrl != null
                                      ? Image.network(
                                          track.albumArtUrl!,
                                          fit: BoxFit.cover,
                                          cacheWidth: 120,
                                          filterQuality: FilterQuality.low,
                                          errorBuilder: (_, __, ___) =>
                                              _buildFallbackArt(),
                                        )
                                      : _buildFallbackArt(),
                                ),
                              ),
                              const SizedBox(width: 16),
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
                                        fontSize: 18,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      track.artist,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Color(0xFF6B7280),
                                        fontSize: 14,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ],
                                ),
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

  Widget _buildPlayerScreen() {
    final progressMs = _media.progressAt(DateTime.now());
    final progress = (_media.durationMs > 0)
        ? (progressMs / _media.durationMs).clamp(0.0, 1.0)
        : 0.0;

    return Container(
      color: const Color(0xFF111827), // Tailwind bg-gray-900
      child: Column(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(28.0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    margin: const EdgeInsets.only(right: 24),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withOpacity(0.4),
                          offset: const Offset(0, 8),
                          blurRadius: 11.14,
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: AspectRatio(
                        aspectRatio: 1.0,
                        child: Container(
                          color: const Color(0xFF1F2937),
                          child: _media.albumArtUrl != null
                              ? Image.network(
                                  _media.albumArtUrl!,
                                  fit: BoxFit.cover,
                                  cacheWidth: 640,
                                  filterQuality: FilterQuality.low,
                                  errorBuilder: (_, __, ___) =>
                                      _buildFallbackArt(),
                                )
                              : _buildFallbackArt(),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _media.album.isEmpty ? 'Car Thing' : _media.album,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withOpacity(0.75),
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          _media.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 32,
                            fontWeight: FontWeight.bold,
                            height: 1.15,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _media.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          Container(
            height: 4,
            color: const Color(0xFF1F2937),
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: progress,
              child: Container(color: Colors.white),
            ),
          ),
          Container(
            color: Colors.black.withOpacity(0.25),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  icon: const Icon(Icons.close, size: 36, color: Colors.white),
                  onPressed: () {
                    setState(() {
                      _currentModal = _CarThingModal.none;
                    });
                  },
                ),
                IconButton(
                  icon: const Icon(
                    Icons.fast_rewind,
                    size: 40,
                    color: Colors.white,
                  ),
                  onPressed: () {
                    final token = _media.accessToken ?? '';
                    if (token.isNotEmpty) {
                      _api.previous(token);
                    }
                    widget.daemonService.skipPrevious();
                  },
                ),
                IconButton(
                  icon: Icon(
                    _media.isPlaying ? Icons.pause : Icons.play_arrow,
                    size: 44,
                    color: Colors.white,
                  ),
                  onPressed: () {
                    final token = _media.accessToken ?? '';
                    if (token.isNotEmpty) {
                      if (_media.isPlaying) {
                        _api.pause(token);
                      } else {
                        _api.resume(token);
                      }
                    }
                    widget.daemonService.togglePlayback();
                  },
                ),
                IconButton(
                  icon: const Icon(
                    Icons.fast_forward,
                    size: 40,
                    color: Colors.white,
                  ),
                  onPressed: () {
                    final token = _media.accessToken ?? '';
                    if (token.isNotEmpty) {
                      _api.next(token);
                    }
                    widget.daemonService.skipNext();
                  },
                ),
                IconButton(
                  icon: Icon(
                    _isLiked ? Icons.favorite : Icons.favorite_border,
                    size: 34,
                    color:
                        _isLiked ? const Color(0xFF1DB954) : Colors.white,
                  ),
                  onPressed: () async {
                    final token = _media.accessToken ?? '';
                    final nextLiked = !_isLiked;
                    setState(() => _isLiked = nextLiked);
                    if (token.isNotEmpty && _media.title.isNotEmpty) {
                      if (nextLiked) {
                        await _api.likeTrack(_media.title, token);
                      } else {
                        await _api.unlikeTrack(_media.title, token);
                      }
                    }
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFallbackArt() {
    return Container(
      color: const Color(0xFF1F2937),
      child: const Center(
        child: Icon(
          Icons.music_note,
          color: Color(0xFF4B5563),
          size: 48,
        ),
      ),
    );
  }
}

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
    final hasActiveTrack =
        _media.title != 'No Media Playing' && _media.title.isNotEmpty;

    return GestureDetector(
      onTap: widget.onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: const Color(0xFF121212).withOpacity(0.85),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: hasActiveTrack
                ? const Color(0xFF1DB954).withOpacity(0.35)
                : Colors.white.withOpacity(0.12),
            width: 1.2,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.35),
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
                    hasActiveTrack ? _media.title : 'Spotify Car Thing',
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
                    hasActiveTrack ? _media.artist : 'Tap to open player',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withOpacity(0.65),
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: () {
                widget.daemonService.togglePlayback();
              },
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withOpacity(0.1),
                ),
                child: Icon(
                  _media.isPlaying ? Icons.pause : Icons.play_arrow,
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

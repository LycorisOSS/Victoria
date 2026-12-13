//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

part of 'spotify.dart';

extension _SpotifyBrowseExtension on _SpotifyActivityState {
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
                        backgroundColor: _spotifyGreen,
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
                  debugPrint('[INFO] Spotify close tapped');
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
        _updateUi(() {
          _currentTab = index;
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
                _updateUi(() {
                  _currentModal = _SpotifyModal.player;
                });
                final token = _media.accessToken ?? '';
                if (token.isNotEmpty && _queueTracks.isEmpty) {
                  _loadPlayerQueue(token);
                }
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
              color: soloistReady ? _spotifyGreen : scheme.onSurfaceVariant,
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
                  backgroundColor: _spotifyGreen,
                  foregroundColor: Colors.black,
                ),
                child: const Text('Configure'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildHomePlaylistsCarousel(List<_SpotifyCollection> playlists) {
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
    List<_SpotifyCollection> items,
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
            return _SpotifyPressable(
              onTap: () {
                _updateUi(() => _focusedHomeItem = item);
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
                              colors: _likedGradientColors,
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
                      _updateUi(() => _searchQuery = value);
                      _searchDebounce?.cancel();
                      final trimmed = value.trim();
                      if (trimmed.isEmpty) {
                        _updateUi(() => _searchResults = []);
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
                      _updateUi(() => _searchQuery = value);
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
                      _updateUi(() {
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
                        _updateUi(() => _searchQuery = tag);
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
                      return _SpotifyPressable(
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
                                  color: Theme.of(context)
                                      .colorScheme
                                      .surfaceContainerHigh,
                                  child: item.isLikedSongs
                                      ? Container(
                                          decoration: const BoxDecoration(
                                            gradient: LinearGradient(
                                              colors: _likedGradientColors,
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
              color: Theme.of(context).colorScheme.surfaceContainerHigh,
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
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontSize: 14,
            ),
          ),
          trailing: Icon(
            Icons.chevron_right,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          onTap: () => _loadPlaylistTracks(playlist),
        );
      },
    );
  }
}

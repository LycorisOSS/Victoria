//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

part of 'spotify.dart';

extension _SpotifyPlayerExtension on _SpotifyActivityState {
  Widget _buildPlaylistScreen(_SpotifyCollection playlist) {
    final isFollowing = _followedPlaylistIds.contains(playlist.id);
    final topColor = Color.lerp(_playlistAccentColor, Colors.black, 0.72)!;
    final bottomColor = Color.lerp(_playlistAccentColor, Colors.black, 0.56)!;

    Widget buildCover(double size) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(4),
          color: Theme.of(context).colorScheme.surfaceContainerHigh,
        ),
        clipBehavior: Clip.antiAlias,
        child: playlist.isLikedSongs
            ? Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: _likedGradientColors,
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
                    tooltip: isFollowing
                        ? 'Remove from library'
                        : 'Save to library',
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
                      _updateUi(() {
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
                  _updateUi(() {
                    _currentModal = _SpotifyModal.none;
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
      _updateUi(() => _isLiked = nextLiked);
      if (nextLiked) {
        await _api.likeTrack(trackId, token);
      } else {
        await _api.unlikeTrack(trackId, token);
      }
    }

    final soloistActive = _soloist.canControl && _soloist.currentState.isActive;
    final canSeek = _soloist.canControl || token.isNotEmpty;

    Future<void> seekToPosition(int posMs) async {
      final clamped = posMs.clamp(
        0,
        _media.durationMs > 0 ? _media.durationMs : 86400000,
      );
      final duration = _media.durationMs;
      if (duration > 0) {
        _progress.value = (clamped / duration).clamp(0.0, 1.0);
      }
      final lyrics = _lyricsResult;
      if (lyrics != null && lyrics.synced) {
        _activeLyricIndex.value = activeLyricIndex(
          lyrics.lines,
          Duration(milliseconds: clamped),
        );
      }
      _updateUi(() {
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
                tooltip: 'Volume down',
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
                tooltip: 'Volume up',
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
                  _updateUi(() => _playerCardExpanded = !_playerCardExpanded);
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
                        _updateUi(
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
                _updateUi(() {
                  _currentModal = _SpotifyModal.none;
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
              onPressed: () => _updateUi(() => _showLyrics = false),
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
                _updateUi(() => _showLyrics = true);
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
                  ? _buildLyricsPanel(
                      theme,
                      token,
                      onSeek: canSeek ? seekToPosition : null,
                    )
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
                          child: _buildLyricsPanel(
                            theme,
                            token,
                            onSeek: canSeek ? seekToPosition : null,
                          ),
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
    List<_SpotifyTrack> nextTracks;
    if (_queueTracks.isNotEmpty) {
      nextTracks = _queueTracks.where((t) => t.id != _media.trackId).toList();
    } else {
      final playlistTracks =
          _selectedPlaylist?.tracks ?? const <_SpotifyTrack>[];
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

  Widget _buildLyricsPanel(
    ThemeData theme,
    String token, {
    Future<void> Function(int posMs)? onSeek,
  }) {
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
              duration: const Duration(milliseconds: 520),
              curve: const Cubic(0.22, 1.14, 0.36, 1.0),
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
              final distance = activeIdx >= 0 ? (idx - activeIdx).abs() : 1;
              final targetOpacity = isActive
                  ? 1.0
                  : (distance == 1 ? 0.48 : 0.28);
              final targetOffset = isActive
                  ? Offset.zero
                  : Offset(0, activeIdx >= 0 && idx < activeIdx ? -0.05 : 0.06);
              final ts = line.timestamp;
              return Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: (ts != null && onSeek != null)
                      ? () {
                          onSeek(ts.inMilliseconds);
                        }
                      : null,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 72),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 10,
                      ),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: AnimatedSlide(
                          offset: targetOffset,
                          duration: const Duration(milliseconds: 420),
                          curve: Curves.easeOutBack,
                          child: AnimatedScale(
                            scale: isActive ? 1.06 : 0.92,
                            alignment: Alignment.centerLeft,
                            duration: const Duration(milliseconds: 380),
                            curve: Curves.easeOutBack,
                            child: AnimatedOpacity(
                              opacity: targetOpacity,
                              duration: const Duration(milliseconds: 280),
                              curve: Curves.easeOut,
                              child: Text(
                                line.text,
                                style: TextStyle(
                                  fontFamily: 'GoogleSansFlex',
                                  fontSize: 30,
                                  height: 1.28,
                                  color: Colors.white,
                                  fontWeight: isActive
                                      ? FontWeight.w800
                                      : FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ),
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
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      child: Center(
        child: Icon(
          Icons.music_note,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
          size: 48,
        ),
      ),
    );
  }
}

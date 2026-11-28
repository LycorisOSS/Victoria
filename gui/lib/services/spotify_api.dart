//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:convert';
import 'dart:io';

class SpotifyApiClient {
  static const String baseUrl = 'https://api.spotify.com/v1';
  static const Duration _requestTimeout = Duration(seconds: 10);

  final HttpClient _httpClient = HttpClient();

  SpotifyApiClient() {
    _httpClient.connectionTimeout = _requestTimeout;
  }

  void dispose() {
    _httpClient.close(force: true);
  }

  Future<dynamic> _request(
    String method,
    String endpoint,
    String token, {
    Map<String, dynamic>? body,
  }) async {
    if (token.isEmpty) return null;
    try {
      final uri = Uri.parse(
        endpoint.startsWith('http') ? endpoint : '$baseUrl$endpoint',
      );
      final request =
          await _httpClient.openUrl(method, uri).timeout(_requestTimeout);
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');

      if (body != null) {
        request.write(jsonEncode(body));
      }

      final response = await request.close().timeout(_requestTimeout);
      if (response.statusCode == 204) {
        return <String, dynamic>{};
      }

      final bodyString = await response
          .transform(utf8.decoder)
          .join()
          .timeout(_requestTimeout);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        if (bodyString.isEmpty) return <String, dynamic>{};
        return jsonDecode(bodyString);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  String _withDevice(String path, String? deviceId) {
    if (deviceId == null || deviceId.isEmpty) return path;
    final separator = path.contains('?') ? '&' : '?';
    return '$path${separator}device_id=${Uri.encodeQueryComponent(deviceId)}';
  }

  Future<List<Map<String, dynamic>>> getMyPlaylists(String token) async {
    final res = await _request('GET', '/me/playlists?limit=50', token);
    if (res is Map<String, dynamic> && res['items'] is List) {
      return List<Map<String, dynamic>>.from(res['items']);
    }
    return [];
  }

  Future<List<Map<String, dynamic>>> getRecentlyPlayed(String token) async {
    final res =
        await _request('GET', '/me/player/recently-played?limit=10', token);
    if (res is Map<String, dynamic> && res['items'] is List) {
      return List<Map<String, dynamic>>.from(res['items']);
    }
    return [];
  }

  Future<List<Map<String, dynamic>>> getQueue(String token) async {
    final res = await _request('GET', '/me/player/queue', token);
    if (res is Map<String, dynamic> && res['queue'] is List) {
      return List<Map<String, dynamic>>.from(res['queue']);
    }
    return [];
  }

  Future<List<Map<String, dynamic>>> getTopArtists(String token) async {
    final res = await _request('GET', '/me/top/artists?limit=10', token);
    if (res is Map<String, dynamic> && res['items'] is List) {
      return List<Map<String, dynamic>>.from(res['items']);
    }
    return [];
  }

  Future<Map<String, dynamic>?> getTrending(String token) async {
    return await _request(
      'GET',
      '/search?q=Top%20Hits&type=playlist,album,artist&limit=10',
      token,
    ) as Map<String, dynamic>?;
  }

  Future<List<Map<String, dynamic>>> getLikedTracks(String token) async {
    final res = await _request('GET', '/me/tracks?limit=50', token);
    if (res is Map<String, dynamic> && res['items'] is List) {
      return List<Map<String, dynamic>>.from(res['items']);
    }
    return [];
  }

  Future<Map<String, dynamic>?> getPlaylist(
    String playlistId,
    String token,
  ) async {
    final res = await _request('GET', '/playlists/$playlistId', token);
    if (res is Map<String, dynamic>) {
      return res;
    }
    return null;
  }

  Future<Map<String, dynamic>?> search(String query, String token) async {
    final encoded = Uri.encodeComponent(query);
    final res = await _request(
      'GET',
      '/search?q=$encoded&type=playlist,track&limit=10',
      token,
    );
    if (res is Map<String, dynamic>) {
      return res;
    }
    return null;
  }

  Future<bool> play(
    String token, {
    String? contextUri,
    String? trackUri,
    List<String>? uris,
    String? deviceId,
  }) async {
    final Map<String, dynamic> body = {};
    if (contextUri != null) {
      body['context_uri'] = contextUri;
      if (trackUri != null) {
        body['offset'] = {'uri': trackUri};
      }
    } else if (uris != null && uris.isNotEmpty) {
      body['uris'] = uris;
      if (trackUri != null) {
        body['offset'] = {'uri': trackUri};
      }
    } else if (trackUri != null) {
      body['uris'] = [trackUri];
    }

    final res = await _request(
      'PUT',
      _withDevice('/me/player/play', deviceId),
      token,
      body: body.isEmpty ? null : body,
    );
    return res != null;
  }

  Future<bool> pause(String token, {String? deviceId}) async {
    final res = await _request(
      'PUT',
      _withDevice('/me/player/pause', deviceId),
      token,
    );
    return res != null;
  }

  Future<bool> resume(String token, {String? deviceId}) async {
    final res = await _request(
      'PUT',
      _withDevice('/me/player/play', deviceId),
      token,
    );
    return res != null;
  }

  Future<bool> setVolume(
    String token,
    int percent, {
    String? deviceId,
  }) async {
    final vol = percent.clamp(0, 100);
    final res = await _request(
      'PUT',
      _withDevice('/me/player/volume?volume_percent=$vol', deviceId),
      token,
    );
    return res != null;
  }

  Future<bool> next(String token, {String? deviceId}) async {
    final res = await _request(
      'POST',
      _withDevice('/me/player/next', deviceId),
      token,
    );
    return res != null;
  }

  Future<bool> previous(String token, {String? deviceId}) async {
    final res = await _request(
      'POST',
      _withDevice('/me/player/previous', deviceId),
      token,
    );
    return res != null;
  }

  Future<List<Map<String, dynamic>>> getDevices(String token) async {
    final res = await _request('GET', '/me/player/devices', token);
    if (res is Map<String, dynamic> && res['devices'] is List) {
      return List<Map<String, dynamic>>.from(res['devices']);
    }
    return [];
  }

  Future<bool> transferPlayback(
    String token,
    String deviceId, {
    bool play = true,
  }) async {
    final res = await _request(
      'PUT',
      '/me/player',
      token,
      body: {
        'device_ids': [deviceId],
        'play': play,
      },
    );
    return res != null;
  }

  Future<bool> seek(
    String token,
    int positionMs, {
    String? deviceId,
  }) async {
    final pos = positionMs < 0 ? 0 : positionMs;
    final res = await _request(
      'PUT',
      _withDevice('/me/player/seek?position_ms=$pos', deviceId),
      token,
    );
    return res != null;
  }

  Future<bool> followPlaylist(String playlistId, String token) async {
    final res = await _request('PUT', '/playlists/$playlistId/followers', token);
    return res != null;
  }

  Future<bool> unfollowPlaylist(String playlistId, String token) async {
    final res =
        await _request('DELETE', '/playlists/$playlistId/followers', token);
    return res != null;
  }

  Future<bool> checkIsFollowing(
    String playlistId,
    String token, {
    String? userId,
  }) async {
    final user = userId ?? 'me';
    final res = await _request(
      'GET',
      '/playlists/$playlistId/followers/contains?ids=$user',
      token,
    );
    if (res is List && res.isNotEmpty) {
      return res[0] == true;
    }
    return false;
  }

  Future<bool> checkIsTrackLiked(String trackId, String token) async {
    final uri = Uri.encodeQueryComponent('spotify:track:$trackId');
    final res = await _request('GET', '/me/library/contains?uris=$uri', token);
    if (res is List && res.isNotEmpty) {
      return res[0] == true;
    }
    return false;
  }

  Future<bool> likeTrack(String trackId, String token) async {
    final uri = Uri.encodeQueryComponent('spotify:track:$trackId');
    final res = await _request('PUT', '/me/library?uris=$uri', token);
    return res != null;
  }

  Future<bool> unlikeTrack(String trackId, String token) async {
    final uri = Uri.encodeQueryComponent('spotify:track:$trackId');
    final res = await _request('DELETE', '/me/library?uris=$uri', token);
    return res != null;
  }
}

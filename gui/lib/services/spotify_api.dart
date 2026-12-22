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
      final request = await _httpClient
          .openUrl(method, uri)
          .timeout(_requestTimeout);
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

  static List<Map<String, dynamic>> _mapList(dynamic raw) {
    if (raw is! List) return [];
    return raw
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  Future<List<Map<String, dynamic>>> getMyPlaylists(String token) async {
    final res = await _request('GET', '/me/playlists?limit=50', token);
    if (res is Map<String, dynamic>) {
      return _mapList(res['items']);
    }
    return [];
  }

  Future<List<Map<String, dynamic>>> getRecentlyPlayed(String token) async {
    final res = await _request(
      'GET',
      '/me/player/recently-played?limit=10',
      token,
    );
    if (res is Map<String, dynamic>) {
      return _mapList(res['items']);
    }
    return [];
  }

  Future<List<Map<String, dynamic>>> getQueue(String token) async {
    final res = await _request('GET', '/me/player/queue', token);
    if (res is Map<String, dynamic>) {
      return _mapList(res['queue']);
    }
    return [];
  }

  Future<List<Map<String, dynamic>>> getTopArtists(String token) async {
    final res = await _request('GET', '/me/top/artists?limit=10', token);
    if (res is Map<String, dynamic>) {
      return _mapList(res['items']);
    }
    return [];
  }

  Future<Map<String, dynamic>?> getTrending(String token) async {
    final res = await _request(
      'GET',
      '/search?q=Top%20Hits&type=playlist,album,artist&limit=10',
      token,
    );
    return res is Map<String, dynamic> ? res : null;
  }

  Future<List<Map<String, dynamic>>> getLikedTracks(String token) async {
    final res = await _request('GET', '/me/tracks?limit=50', token);
    if (res is Map<String, dynamic>) {
      return _mapList(res['items']);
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

  Future<Map<String, dynamic>?> getAlbum(String albumId, String token) async {
    final res = await _request('GET', '/albums/$albumId', token);
    if (res is Map<String, dynamic>) {
      return res;
    }
    return null;
  }

  Future<Map<String, dynamic>?> getTrack(String trackId, String token) async {
    final res = await _request('GET', '/tracks/$trackId', token);
    if (res is Map<String, dynamic>) {
      return res;
    }
    return null;
  }

  Future<List<Map<String, dynamic>>> getArtistTopTracks(
    String artistId,
    String token,
  ) async {
    final res = await _request('GET', '/artists/$artistId/top-tracks', token);
    if (res is Map<String, dynamic>) {
      return _mapList(res['tracks']);
    }
    return [];
  }

  Future<bool> startPlayback(
    String token, {
    String? contextUri,
    String? offsetUri,
    List<String>? uris,
    String? deviceId,
  }) async {
    final body = <String, dynamic>{};
    if (contextUri != null && contextUri.isNotEmpty) {
      body['context_uri'] = contextUri;
      if (offsetUri != null && offsetUri.isNotEmpty) {
        body['offset'] = {'uri': offsetUri};
      }
    } else if (uris != null && uris.isNotEmpty) {
      body['uris'] = uris;
    }
    final query = (deviceId != null && deviceId.isNotEmpty)
        ? '?device_id=${Uri.encodeQueryComponent(deviceId)}'
        : '';
    final res = await _request(
      'PUT',
      '/me/player/play$query',
      token,
      body: body.isEmpty ? null : body,
    );
    return res != null;
  }

  Future<bool> pausePlayback(String token, {String? deviceId}) async {
    final query = (deviceId != null && deviceId.isNotEmpty)
        ? '?device_id=${Uri.encodeQueryComponent(deviceId)}'
        : '';
    final res = await _request('PUT', '/me/player/pause$query', token);
    return res != null;
  }

  Future<bool> nextTrack(String token, {String? deviceId}) async {
    final query = (deviceId != null && deviceId.isNotEmpty)
        ? '?device_id=${Uri.encodeQueryComponent(deviceId)}'
        : '';
    final res = await _request('POST', '/me/player/next$query', token);
    return res != null;
  }

  Future<bool> previousTrack(String token, {String? deviceId}) async {
    final query = (deviceId != null && deviceId.isNotEmpty)
        ? '?device_id=${Uri.encodeQueryComponent(deviceId)}'
        : '';
    final res = await _request('POST', '/me/player/previous$query', token);
    return res != null;
  }

  Future<bool> seekTo(String token, int positionMs, {String? deviceId}) async {
    final dev = (deviceId != null && deviceId.isNotEmpty)
        ? '&device_id=${Uri.encodeQueryComponent(deviceId)}'
        : '';
    final res = await _request(
      'PUT',
      '/me/player/seek?position_ms=${positionMs.clamp(0, 86400000)}$dev',
      token,
    );
    return res != null;
  }

  Future<Map<String, dynamic>?> search(String query, String token) async {
    final encoded = Uri.encodeComponent(query);
    final res = await _request(
      'GET',
      '/search?q=$encoded&type=playlist,album,track&limit=10',
      token,
    );
    if (res is Map<String, dynamic>) {
      return res;
    }
    return null;
  }

  Future<List<Map<String, dynamic>>> getDevices(String token) async {
    final res = await _request('GET', '/me/player/devices', token);
    if (res is Map<String, dynamic>) {
      return _mapList(res['devices']);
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

  Future<bool> followPlaylist(String playlistId, String token) async {
    final res = await _request(
      'PUT',
      '/playlists/$playlistId/followers',
      token,
    );
    return res != null;
  }

  Future<bool> unfollowPlaylist(String playlistId, String token) async {
    final res = await _request(
      'DELETE',
      '/playlists/$playlistId/followers',
      token,
    );
    return res != null;
  }

  String? _cachedUserToken;
  String? _cachedUserId;

  Future<String?> _getCurrentUserId(String token) async {
    if (_cachedUserToken == token && _cachedUserId != null) {
      return _cachedUserId;
    }
    final me = await _request('GET', '/me', token);
    if (me is Map<String, dynamic>) {
      final id = me['id'] as String?;
      if (id != null && id.isNotEmpty) {
        _cachedUserToken = token;
        _cachedUserId = id;
        return id;
      }
    }
    return null;
  }

  Future<bool> checkIsFollowing(
    String playlistId,
    String token, {
    String? userId,
  }) async {
    final user = userId ?? await _getCurrentUserId(token);
    if (user == null || user.isEmpty) return false;
    final encoded = Uri.encodeQueryComponent(user);
    final res = await _request(
      'GET',
      '/playlists/$playlistId/followers/contains?ids=$encoded',
      token,
    );
    if (res is List && res.isNotEmpty) {
      return res[0] == true;
    }
    return false;
  }

  Future<bool> checkIsTrackLiked(String trackId, String token) async {
    final encoded = Uri.encodeQueryComponent(trackId);
    final res = await _request(
      'GET',
      '/me/tracks/contains?ids=$encoded',
      token,
    );
    if (res is List && res.isNotEmpty) {
      return res[0] == true;
    }
    return false;
  }

  Future<bool> likeTrack(String trackId, String token) async {
    final encoded = Uri.encodeQueryComponent(trackId);
    final res = await _request('PUT', '/me/tracks?ids=$encoded', token);
    return res != null;
  }

  Future<bool> unlikeTrack(String trackId, String token) async {
    final encoded = Uri.encodeQueryComponent(trackId);
    final res = await _request('DELETE', '/me/tracks?ids=$encoded', token);
    return res != null;
  }

  Future<bool> checkIsAlbumSaved(String albumId, String token) async {
    final encoded = Uri.encodeQueryComponent(albumId);
    final res = await _request(
      'GET',
      '/me/albums/contains?ids=$encoded',
      token,
    );
    if (res is List && res.isNotEmpty) {
      return res[0] == true;
    }
    return false;
  }

  Future<bool> saveAlbum(String albumId, String token) async {
    final encoded = Uri.encodeQueryComponent(albumId);
    final res = await _request('PUT', '/me/albums?ids=$encoded', token);
    return res != null;
  }

  Future<bool> removeAlbum(String albumId, String token) async {
    final encoded = Uri.encodeQueryComponent(albumId);
    final res = await _request('DELETE', '/me/albums?ids=$encoded', token);
    return res != null;
  }

  Future<bool> setVolume(String token, int percent, {String? deviceId}) async {
    final clamped = percent.clamp(0, 100);
    final deviceQuery = (deviceId != null && deviceId.isNotEmpty)
        ? '&device_id=${Uri.encodeQueryComponent(deviceId)}'
        : '';
    final res = await _request(
      'PUT',
      '/me/player/volume?volume_percent=$clamped$deviceQuery',
      token,
    );
    return res != null;
  }
}

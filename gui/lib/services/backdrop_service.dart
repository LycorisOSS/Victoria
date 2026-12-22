//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

enum BackdropMode { froggy, googleBackdrop, minimalDark }

BackdropMode backdropModeFromString(String raw) {
  switch (raw.trim().toLowerCase()) {
    case 'google_backdrop':
    case 'backdrop':
      return BackdropMode.googleBackdrop;
    case 'minimal_dark':
    case 'dark':
      return BackdropMode.minimalDark;
    default:
      return BackdropMode.froggy;
  }
}

String backdropModeToString(BackdropMode mode) {
  switch (mode) {
    case BackdropMode.froggy:
      return 'froggy';
    case BackdropMode.googleBackdrop:
      return 'google_backdrop';
    case BackdropMode.minimalDark:
      return 'minimal_dark';
  }
}

File _backdropPrefFile() {
  final home = Platform.environment['HOME'] ?? '';
  if (home.isNotEmpty) {
    return File('$home/.config/victoria/backdrop.json');
  }
  return File('/tmp/.victoria_backdrop.json');
}

BackdropMode loadBackdropMode() {
  try {
    final file = _backdropPrefFile();
    if (!file.existsSync()) return BackdropMode.froggy;
    final data = jsonDecode(file.readAsStringSync());
    if (data is Map && data['mode'] is String) {
      return backdropModeFromString(data['mode'] as String);
    }
  } catch (_) {}
  return BackdropMode.froggy;
}

void saveBackdropMode(BackdropMode mode) {
  try {
    final file = _backdropPrefFile();
    if (!file.parent.existsSync()) {
      file.parent.createSync(recursive: true);
    }
    final existing = _readBackdropPrefs();
    existing['mode'] = backdropModeToString(mode);
    file.writeAsStringSync(jsonEncode(existing));
  } catch (_) {}
}

Map<String, dynamic> _readBackdropPrefs() {
  try {
    final file = _backdropPrefFile();
    if (!file.existsSync()) return <String, dynamic>{};
    final data = jsonDecode(file.readAsStringSync());
    if (data is Map) return Map<String, dynamic>.from(data);
  } catch (_) {}
  return <String, dynamic>{};
}

bool loadSpotifyAlbumWallpaper() {
  return _readBackdropPrefs()['spotify_album_wallpaper'] == true;
}

void saveSpotifyAlbumWallpaper(bool enabled) {
  try {
    final file = _backdropPrefFile();
    if (!file.parent.existsSync()) {
      file.parent.createSync(recursive: true);
    }
    final existing = _readBackdropPrefs();
    existing['spotify_album_wallpaper'] = enabled;
    file.writeAsStringSync(jsonEncode(existing));
  } catch (_) {}
}

class BackdropPhoto {
  final String url;
  final String attribution;

  const BackdropPhoto({required this.url, this.attribution = ''});
}

class BackdropService {
  static const String feedUrl =
      'https://clients3.google.com/cast/chromecast/home';
  static const Duration _timeout = Duration(seconds: 8);

  final HttpClient _httpClient = HttpClient();

  BackdropService() {
    _httpClient.connectionTimeout = _timeout;
  }

  void dispose() {
    _httpClient.close(force: true);
  }

  Future<List<BackdropPhoto>> fetchPhotos() async {
    try {
      final request = await _httpClient
          .getUrl(Uri.parse(feedUrl))
          .timeout(_timeout);
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'Mozilla/5.0 (X11; Linux aarch64) AppleWebKit/537.36',
      );
      final response = await request.close().timeout(_timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await response.drain<void>();
        debugPrint('[WARN] Backdrop HTTP ${response.statusCode}');
        return const [];
      }
      final html = await response
          .transform(utf8.decoder)
          .join()
          .timeout(_timeout);
      final photos = await Isolate.run(() => parseBackdropHtml(html));
      debugPrint('[INFO] Backdrop fetched ${photos.length} photos');
      return photos;
    } catch (e) {
      debugPrint('[WARN] Backdrop fetch failed: $e');
      return const [];
    }
  }

  static List<BackdropPhoto> parseBackdropHtml(String html) {
    final normalized = html
        .replaceAll(r'\x22', '"')
        .replaceAll(r'\x27', "'")
        .replaceAll(r'\\u002F', '/')
        .replaceAll(r'\\u002f', '/')
        .replaceAll(r'\u002F', '/')
        .replaceAll(r'\u002f', '/')
        .replaceAll(r'\\u003d', '=')
        .replaceAll(r'\\u003D', '=')
        .replaceAll(r'\u003d', '=')
        .replaceAll(r'\u003D', '=')
        .replaceAll(r'\\u0026', '&')
        .replaceAll(r'\u0026', '&')
        .replaceAll(r'\/', '/');

    final urlRegex = RegExp(
      r'https://[a-z0-9-]+\.googleusercontent\.com/[A-Za-z0-9_\-/=%.]+',
    );

    final seen = <String>{};
    final results = <BackdropPhoto>[];
    for (final match in urlRegex.allMatches(normalized)) {
      var url = match.group(0) ?? '';
      if (url.isEmpty) continue;
      final eqIdx = url.indexOf('=');
      if (eqIdx > 0) {
        url = '${url.substring(0, eqIdx)}=w1280-h720-p-k-no-nd-mv';
      }
      if (seen.add(url)) {
        results.add(BackdropPhoto(url: url));
        if (results.length >= 30) break;
      }
    }
    return results;
  }
}

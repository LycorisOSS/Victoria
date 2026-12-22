//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:convert';
import 'dart:io';

class LyricLine {
  final Duration? timestamp;
  final String text;

  const LyricLine({this.timestamp, required this.text});
}

class LyricsResult {
  final List<LyricLine> lines;
  final bool synced;

  const LyricsResult({required this.lines, required this.synced});
}

List<LyricLine> parseLrcLines(String raw) {
  final tagPattern = RegExp(r'\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\]');
  final parsed = <LyricLine>[];
  for (final rawLine in raw.split('\n')) {
    final trimmed = rawLine.trim();
    if (trimmed.isEmpty) continue;
    final matches = tagPattern.allMatches(trimmed).toList();
    if (matches.isEmpty) continue;
    final text = trimmed.replaceAll(tagPattern, '').trim();
    if (text.isEmpty) continue;
    for (final match in matches) {
      final minutes = int.parse(match.group(1)!);
      final seconds = int.parse(match.group(2)!);
      final fracRaw = match.group(3) ?? '0';
      final millis = int.parse(fracRaw.padRight(3, '0').substring(0, 3));
      parsed.add(
        LyricLine(
          timestamp: Duration(
            minutes: minutes,
            seconds: seconds,
            milliseconds: millis,
          ),
          text: text,
        ),
      );
    }
  }
  parsed.sort((a, b) => a.timestamp!.compareTo(b.timestamp!));
  return parsed;
}

int activeLyricIndex(List<LyricLine> lines, Duration position) {
  var active = -1;
  for (var i = 0; i < lines.length; i++) {
    final ts = lines[i].timestamp;
    if (ts == null) continue;
    if (ts <= position) {
      active = i;
    } else {
      break;
    }
  }
  return active;
}

class LyricsService {
  static const Duration _timeout = Duration(seconds: 6);

  final HttpClient _httpClient = HttpClient();

  LyricsService() {
    _httpClient.connectionTimeout = _timeout;
  }

  void dispose() {
    _httpClient.close(force: true);
  }

  Future<LyricsResult?> fetchLyrics({
    required String artist,
    required String title,
    String album = '',
    int durationMs = 0,
  }) async {
    final cleanArtist = artist.trim();
    final cleanTitle = title.trim();
    if (cleanArtist.isEmpty || cleanTitle.isEmpty) return null;

    final params = <String, String>{
      'artist_name': cleanArtist,
      'track_name': cleanTitle,
      if (album.trim().isNotEmpty) 'album_name': album.trim(),
      if (durationMs > 0) 'duration': (durationMs / 1000).round().toString(),
    };
    final uri = Uri.https('lrclib.net', '/api/get', params);
    try {
      final req = await _httpClient.getUrl(uri).timeout(_timeout);
      req.headers.set(HttpHeaders.userAgentHeader, 'Victoria/1.0');
      final resp = await req.close().timeout(_timeout);
      if (resp.statusCode != 200) {
        await resp.drain<void>();
        return null;
      }
      final body = await resp.transform(utf8.decoder).join().timeout(_timeout);
      final data = jsonDecode(body);
      if (data is! Map<String, dynamic>) return null;

      final syncedRaw = data['syncedLyrics'] as String?;
      if (syncedRaw != null && syncedRaw.trim().isNotEmpty) {
        final lines = parseLrcLines(syncedRaw);
        if (lines.isNotEmpty) {
          return LyricsResult(lines: lines, synced: true);
        }
      }

      final plainRaw = data['plainLyrics'] as String?;
      if (plainRaw != null && plainRaw.trim().isNotEmpty) {
        final lines = plainRaw
            .split('\n')
            .map((l) => l.trim())
            .where((l) => l.isNotEmpty)
            .map((l) => LyricLine(text: l))
            .toList();
        if (lines.isNotEmpty) {
          return LyricsResult(lines: lines, synced: false);
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }
}

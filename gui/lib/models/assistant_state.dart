//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

enum AssistantState { idle, listening, thinking, speaking }

class AssistantEvent {
  final AssistantState state;
  final String? query;
  final String? response;
  final Map<String, dynamic>? card;

  const AssistantEvent({
    required this.state,
    this.query,
    this.response,
    this.card,
  });
}

class AudioLevel {
  final double rms;
  final bool virtualSource;
  final bool unavailable;

  const AudioLevel({
    required this.rms,
    this.virtualSource = false,
    this.unavailable = false,
  });
}

class ActiveTimer {
  final int id;
  final String label;
  final double triggerAtEpoch;

  const ActiveTimer({
    required this.id,
    required this.label,
    required this.triggerAtEpoch,
  });

  factory ActiveTimer.fromJson(Map<String, dynamic> json) {
    return ActiveTimer(
      id: (json['id'] as num?)?.toInt() ?? 0,
      label: json['label'] as String? ?? 'Timer',
      triggerAtEpoch: (json['trigger_at'] as num?)?.toDouble() ?? 0,
    );
  }

  int remainingSeconds(DateTime now) {
    final nowEpoch = now.millisecondsSinceEpoch / 1000.0;
    final remaining = (triggerAtEpoch - nowEpoch).ceil();
    return remaining < 0 ? 0 : remaining;
  }
}

class MediaState {
  final bool isConfigured;
  final bool isPlaying;
  final String title;
  final String artist;
  final String album;
  final String? albumArtUrl;
  final String? trackId;
  final int progressMs;
  final int durationMs;
  final int volumePercent;
  final String? deviceName;
  final String deviceId;
  final String? accessToken;
  final DateTime? receivedAt;

  const MediaState({
    this.isConfigured = false,
    this.isPlaying = false,
    this.title = 'No Media Playing',
    this.artist = 'Victoria Assistant',
    this.album = '',
    this.albumArtUrl,
    this.trackId,
    this.progressMs = 0,
    this.durationMs = 180000,
    this.volumePercent = 50,
    this.deviceName,
    this.deviceId = '',
    this.accessToken,
    this.receivedAt,
  });

  int progressAt(DateTime now) {
    if (!isPlaying || receivedAt == null) {
      return progressMs;
    }
    final current = progressMs + now.difference(receivedAt!).inMilliseconds;
    if (current <= 0) return 0;
    if (durationMs > 0 && current > durationMs) return durationMs;
    return current;
  }

  factory MediaState.fromJson(Map<String, dynamic> json) {
    final rawTrack = json['current_track'];
    final track = rawTrack is Map ? Map<String, dynamic>.from(rawTrack) : null;
    final rawArtUrl = track?['album_art_url'] as String?;
    return MediaState(
      isConfigured: json['is_configured'] as bool? ?? true,
      isPlaying: json['is_playing'] as bool? ?? false,
      title: track?['title'] as String? ?? 'No Media Playing',
      artist: track?['artist'] as String? ?? 'Spotify',
      album: track?['album'] as String? ?? '',
      albumArtUrl: (rawArtUrl != null && rawArtUrl.isNotEmpty)
          ? rawArtUrl
          : null,
      trackId: track?['id'] as String?,
      progressMs: (json['progress_ms'] as num?)?.toInt() ?? 0,
      durationMs: (track?['duration_ms'] as num?)?.toInt() ?? 180000,
      volumePercent: (json['volume_percent'] as num?)?.toInt() ?? 50,
      deviceName: json['device_name'] as String?,
      deviceId: json['device_id'] as String? ?? '',
      accessToken: json['access_token'] as String?,
      receivedAt: DateTime.now(),
    );
  }
}

class SmartHomeDeviceState {
  final String id;
  final String name;
  final String deviceType;
  final String state;
  final String room;
  final Map<String, dynamic> attributes;

  const SmartHomeDeviceState({
    required this.id,
    required this.name,
    required this.deviceType,
    required this.state,
    this.room = 'general',
    this.attributes = const {},
  });

  bool get isOn => state == 'on' || state == 'open' || state == 'unlocked';

  factory SmartHomeDeviceState.fromJson(Map<String, dynamic> json) {
    final rawAttributes = json['attributes'];
    return SmartHomeDeviceState(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      deviceType: json['device_type'] as String? ?? 'switch',
      state: json['state'] as String? ?? 'off',
      room: json['room'] as String? ?? 'general',
      attributes: rawAttributes is Map
          ? Map<String, dynamic>.from(rawAttributes)
          : const {},
    );
  }
}

enum OtaUpdatePhase {
  idle,
  checking,
  upToDate,
  available,
  installing,
  installed,
  error,
}

class OtaUpdateState {
  final OtaUpdatePhase phase;
  final String currentVersion;
  final String latestVersion;
  final String releaseNotes;
  final int assetSizeBytes;
  final String message;

  const OtaUpdateState({
    this.phase = OtaUpdatePhase.idle,
    this.currentVersion = '',
    this.latestVersion = '',
    this.releaseNotes = '',
    this.assetSizeBytes = 0,
    this.message = '',
  });

  bool get isBusy =>
      phase == OtaUpdatePhase.checking || phase == OtaUpdatePhase.installing;

  static OtaUpdatePhase parsePhase(String raw) {
    switch (raw.trim().toLowerCase()) {
      case 'checking':
        return OtaUpdatePhase.checking;
      case 'up_to_date':
        return OtaUpdatePhase.upToDate;
      case 'available':
        return OtaUpdatePhase.available;
      case 'installing':
        return OtaUpdatePhase.installing;
      case 'installed':
        return OtaUpdatePhase.installed;
      case 'error':
        return OtaUpdatePhase.error;
      default:
        return OtaUpdatePhase.idle;
    }
  }

  factory OtaUpdateState.fromJson(Map<String, dynamic> json) {
    return OtaUpdateState(
      phase: parsePhase(json['state'] as String? ?? 'idle'),
      currentVersion: json['current_version'] as String? ?? '',
      latestVersion: json['latest_version'] as String? ?? '',
      releaseNotes: json['release_notes'] as String? ?? '',
      assetSizeBytes: (json['asset_size_bytes'] as num?)?.toInt() ?? 0,
      message: json['message'] as String? ?? '',
    );
  }
}

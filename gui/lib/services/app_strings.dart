//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'package:flutter/services.dart';

class AppStrings {
  static final Map<String, Map<String, String>> _bundles = {};
  static Future<void>? _loadFuture;

  static Future<void> preload() {
    return _loadFuture ??= _loadAll();
  }

  static List<String> get availableLanguages =>
      List.unmodifiable(_bundles.keys.toList()..sort());

  static Future<Map<String, String>> _discoverLocales() async {
    const fallback = {
      'en': 'assets/strings/values/strings.xml',
      'vi': 'assets/strings/values-vi/strings.xml',
      'ja': 'assets/strings/values-ja/strings.xml',
    };
    try {
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      final discovered = <String, String>{};
      final pattern = RegExp(
        r'^assets/strings/values(?:-([a-zA-Z0-9_]+))?/strings\.xml$',
      );
      for (final asset in manifest.listAssets()) {
        final match = pattern.firstMatch(asset);
        if (match != null) {
          final code = (match.group(1) ?? 'en').toLowerCase();
          discovered[code] = asset;
        }
      }
      return discovered.isNotEmpty ? discovered : fallback;
    } catch (_) {
      return fallback;
    }
  }

  static Future<void> _loadAll() async {
    final locales = await _discoverLocales();
    for (final entry in locales.entries) {
      try {
        final raw = await rootBundle.loadString(entry.value);
        _bundles[entry.key] = parseXml(raw);
      } catch (_) {}
    }
  }

  static Map<String, String> parseXml(String xml) {
    final map = <String, String>{};
    final pattern = RegExp(
      r'<string\s+name="([^"]+)"[^>]*>([\s\S]*?)</string>',
    );
    for (final match in pattern.allMatches(xml)) {
      final key = match.group(1)!;
      final value = match
          .group(2)!
          .replaceAll('&amp;', '&')
          .replaceAll('&lt;', '<')
          .replaceAll('&gt;', '>')
          .replaceAll('&quot;', '"')
          .replaceAll('&#39;', "'")
          .replaceAll(r'\n', '\n')
          .trim();
      map[key] = value;
    }
    return map;
  }

  static String get(String language, String key, {String? fallback}) {
    final short = language.split(RegExp(r'[-_]')).first.toLowerCase();
    final localized = _bundles[short]?[key];
    if (localized != null && localized.isNotEmpty) return localized;
    final en = _bundles['en']?[key];
    if (en != null && en.isNotEmpty) return en;
    return fallback ?? key;
  }
}

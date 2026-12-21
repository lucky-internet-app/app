import 'dart:convert';

import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/services/lucky_api.dart';
import 'package:shared_preferences/shared_preferences.dart';

class LuckySelections {
  LuckySelections._();

  static const _prefKey = 'lucky_proxy_selections_v1';
  static const _luckyFallbackKey = '__lucky__';

  static String? _profileKey(Profile profile) {
    final url = profile.url.trim();
    if (url.contains('/custom/tg-auth.yaml') ||
        profile.label == 'Telegram Auth (temp)') {
      return null;
    }
    if (url.isNotEmpty) return url;
    final label = profile.label.trim();
    return label.isNotEmpty ? 'label:$label' : null;
  }

  static Future<Map<String, Map<String, String>>> _readAll() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefKey);
      if (raw == null || raw.isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final out = <String, Map<String, String>>{};
      for (final entry in decoded.entries) {
        if (entry.value is Map) {
          final inner = <String, String>{};
          for (final item in (entry.value as Map).entries) {
            final k = item.key.toString();
            final v = item.value?.toString() ?? '';
            if (k.isNotEmpty && v.isNotEmpty) {
              inner[k] = v;
            }
          }
          if (inner.isNotEmpty) {
            out[entry.key.toString()] = inner;
          }
        }
      }
      return out;
    } catch (_) {
      return {};
    }
  }

  static Future<void> save(
    Profile profile,
    Map<String, String> selectedMap,
  ) async {
    final key = _profileKey(profile);
    if (key == null) return;
    final cleaned = <String, String>{
      for (final e in selectedMap.entries)
        if (e.key.isNotEmpty && e.value.isNotEmpty) e.key: e.value,
    };
    if (cleaned.isEmpty) return;
    try {
      final all = await _readAll();
      all[key] = {...?all[key], ...cleaned};
      if (isLuckyManagedProfileUrl(profile.url)) {
        all[_luckyFallbackKey] = {...?all[_luckyFallbackKey], ...cleaned};
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefKey, jsonEncode(all));
    } catch (_) {}
  }

  static Future<Map<String, String>> loadFor(Profile profile) async {
    final key = _profileKey(profile);
    if (key == null) return const {};
    final all = await _readAll();
    final exact = all[key];
    if (exact != null && exact.isNotEmpty) {
      return Map<String, String>.from(exact);
    }
    if (isLuckyManagedProfileUrl(profile.url)) {
      final fallback = all[_luckyFallbackKey];
      if (fallback != null && fallback.isNotEmpty) {
        return Map<String, String>.from(fallback);
      }
    }
    return const {};
  }
}

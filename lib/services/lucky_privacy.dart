import 'package:fl_clash/models/models.dart';

/// Centralized runtime privacy registry that hides dynamically observed proxy
/// server hosts and active subscription endpoints across DNS, Requests,
/// Live Connections, Logs, and Diagnostics without hardcoding any domains.
class LuckyPrivacy {
  LuckyPrivacy._internal();

  static final LuckyPrivacy instance = LuckyPrivacy._internal();

  static const _maxTrackedHosts = 500;
  final Set<String> _hiddenProxyHosts = {};

  static final _dialEndpointRe = RegExp(
    r'\b(dial\s+(?:tcp|udp)[46]?\s+)(?:\[[0-9a-fA-F:]+\]|[0-9]{1,3}(?:\.[0-9]{1,3}){3})(?::\d+)?',
    caseSensitive: false,
  );
  static final _bearerRe = RegExp(
    r'Bearer\s+[A-Za-z0-9._\-+/=]{8,}',
    caseSensitive: false,
  );
  static final _urlSchemeRe = RegExp(r'^https?://', caseSensitive: false);

  static String normalizeHost(String rawHost) {
    return rawHost.trim().toLowerCase().replaceAll(RegExp(r'\.+$'), '');
  }

  void recordProxyHost(String rawHost) {
    final host = normalizeHost(rawHost);
    if (host.isEmpty) return;
    if (_hiddenProxyHosts.length >= _maxTrackedHosts) {
      _hiddenProxyHosts.clear();
    }
    _hiddenProxyHosts.add(host);
  }

  Set<String> _subscriptionHosts(Iterable<Profile> profiles) {
    final hosts = <String>{};
    for (final profile in profiles) {
      final url = profile.url.trim();
      if (url.isEmpty) continue;
      final host = Uri.tryParse(url)?.host;
      if (host != null && host.isNotEmpty) {
        hosts.add(normalizeHost(host));
      }
    }
    return hosts;
  }

  bool isHiddenHost(String rawHost, Iterable<Profile> profiles) {
    final host = normalizeHost(rawHost);
    if (host.isEmpty) return false;
    if (_hiddenProxyHosts.contains(host)) return true;
    for (final subHost in _subscriptionHosts(profiles)) {
      if (host == subHost) return true;
    }
    return false;
  }

  String sanitizeLogMessage(String raw, Iterable<Profile> profiles) {
    if (raw.isEmpty) return raw;
    var out = raw;

    // 1. Redact full subscription URLs if ever logged.
    for (final profile in profiles) {
      final url = profile.url.trim();
      if (url.length >= 12 && out.contains(url)) {
        out = out.replaceAll(url, '[подписка скрыта]');
      }
    }

    // 2. Redact known proxy and subscription hosts (with optional :port).
    final sensitiveHosts = <String>{
      ..._hiddenProxyHosts,
      ..._subscriptionHosts(profiles),
    };
    for (final host in sensitiveHosts) {
      if (host.length < 4) continue;
      if (!out.toLowerCase().contains(host)) continue;
      final hostPattern = RegExp(
        '${RegExp.escape(host)}(?::\\d+)?',
        caseSensitive: false,
      );
      out = out.replaceAll(hostPattern, '[сервер скрыт]');
    }

    // 3. Redact raw IP:port endpoints inside Mihomo dial error lines.
    if (out.contains('dial ')) {
      out = out.replaceAllMapped(
        _dialEndpointRe,
        (m) => '${m.group(1)}[сервер скрыт]',
      );
    }

    // 4. Redact bearer tokens if present.
    if (out.contains('Bearer ') || out.contains('bearer ')) {
      out = out.replaceAll(_bearerRe, 'Bearer [скрыто]');
    }

    return out;
  }

  String sanitizeProfileLabel(String label) {
    final trimmed = label.trim();
    if (trimmed.isEmpty || _urlSchemeRe.hasMatch(trimmed)) {
      return 'Lucky Internet';
    }
    return trimmed;
  }
}

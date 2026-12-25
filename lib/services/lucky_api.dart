import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:shared_preferences/shared_preferences.dart';

const luckySiteUrl = 'https://lucky-internet.com';
const luckyCabinetUrl = 'https://lucky-internet.com/cabinet';
const luckyHelpUrl = 'https://lucky-internet.com/cabinet/help';
const luckyBotUrl = 'https://t.me/luckyinternetbot';
const luckyTelegramProxyConfigUrl = 'https://lucky-internet.com/custom/tg-auth.yaml';
const luckyNewsFeedUrl = 'https://lucky-internet.com/custom/news.json';

bool isLuckyManagedProfileUrl(String url) {
  final uri = Uri.tryParse(url.trim());
  final host = uri?.host.toLowerCase() ?? '';
  if (host.isEmpty) return false;
  return host == 'lucky-internet.com' ||
      host.endsWith('.lucky-internet.com');
}

class LuckyApiException implements Exception {
  const LuckyApiException(this.message, {this.statusCode, this.code});

  final String message;
  final int? statusCode;
  final String? code;

  @override
  String toString() => message;
}

class LuckyClientUser {
  const LuckyClientUser({
    required this.id,
    this.email,
    this.telegramUsername,
    this.name,
    this.status,
    this.balance,
    this.currency,
    this.supportUnread = 0,
  });

  final String id;
  final String? email;
  final String? telegramUsername;
  final String? name;
  final String? status;
  final String? balance;
  final String? currency;
  final int supportUnread;

  String get displayName {
    if (name != null && name!.trim().isNotEmpty) return name!.trim();
    if (telegramUsername != null && telegramUsername!.trim().isNotEmpty) {
      final tg = telegramUsername!.trim();
      return tg.startsWith('@') ? tg : '@$tg';
    }
    if (email != null && email!.trim().isNotEmpty) return email!.trim();
    return 'ID $id';
  }
}

class LuckyTelegramAuth {
  const LuckyTelegramAuth({
    required this.pollToken,
    required this.botLink,
    this.expiresAt,
  });

  final String pollToken;
  final String botLink;
  final String? expiresAt;
}

class LuckyAuthResult {
  const LuckyAuthResult({required this.status, this.challenge});

  final String status;
  final String? challenge;

  bool get isConfirmed =>
      status == 'confirmed' || status == 'ok' || status == 'authenticated';
  bool get isTotpRequired => status == 'totp_required';
  bool get isPending => status == 'pending';
}

class LuckySubscription {
  const LuckySubscription({
    required this.id,
    required this.title,
    this.tariffId,
    this.status,
    this.kind,
    this.subscriptionUrl,
    this.expiresAt,
    this.daysLeft,
    this.devicesUsed,
    this.devicesLimit,
    this.extraDevices,
    this.trafficUsed,
    this.trafficLimit,
    this.autorenewEnabled = false,
    this.autorenewPeriodId,
    this.externalRenewalStatus,
    this.tariffBlocked = false,
  });

  final String id;
  final String title;
  final int? tariffId;
  final String? status;
  final String? kind;
  final String? subscriptionUrl;
  final String? expiresAt;
  final int? daysLeft;
  final int? devicesUsed;
  final int? devicesLimit;
  final int? extraDevices;
  final String? trafficUsed;
  final String? trafficLimit;
  final bool autorenewEnabled;
  final int? autorenewPeriodId;
  final String? externalRenewalStatus;
  final bool tariffBlocked;

  bool get hasExternalActiveRenewal =>
      (externalRenewalStatus ?? '').toLowerCase() == 'active';

  LuckySubscription copyWith({
    String? title,
    int? tariffId,
    String? status,
    String? kind,
    String? subscriptionUrl,
    String? expiresAt,
    int? daysLeft,
    int? devicesUsed,
    int? devicesLimit,
    int? extraDevices,
    String? trafficUsed,
    String? trafficLimit,
    bool? autorenewEnabled,
    int? autorenewPeriodId,
    String? externalRenewalStatus,
    bool? tariffBlocked,
  }) {
    return LuckySubscription(
      id: id,
      title: title ?? this.title,
      tariffId: tariffId ?? this.tariffId,
      status: status ?? this.status,
      kind: kind ?? this.kind,
      subscriptionUrl: subscriptionUrl ?? this.subscriptionUrl,
      expiresAt: expiresAt ?? this.expiresAt,
      daysLeft: daysLeft ?? this.daysLeft,
      devicesUsed: devicesUsed ?? this.devicesUsed,
      devicesLimit: devicesLimit ?? this.devicesLimit,
      extraDevices: extraDevices ?? this.extraDevices,
      trafficUsed: trafficUsed ?? this.trafficUsed,
      trafficLimit: trafficLimit ?? this.trafficLimit,
      autorenewEnabled: autorenewEnabled ?? this.autorenewEnabled,
      autorenewPeriodId: autorenewPeriodId ?? this.autorenewPeriodId,
      externalRenewalStatus:
          externalRenewalStatus ?? this.externalRenewalStatus,
      tariffBlocked: tariffBlocked ?? this.tariffBlocked,
    );
  }
}

class LuckyDevice {
  const LuckyDevice({
    required this.hwid,
    required this.label,
    this.platform,
    this.model,
    this.lastSeen,
  });

  final String hwid;
  final String label;
  final String? platform;
  final String? model;
  final String? lastSeen;
}

class LuckyTrialInfo {
  const LuckyTrialInfo({required this.available, this.days});

  final bool available;
  final int? days;
}

class LuckyReferralInfo {
  const LuckyReferralInfo({
    required this.code,
    this.botLink,
    required this.invited,
    this.earned,
    this.balance,
    this.levels = const [],
  });

  final String code;
  final String? botLink;
  final int invited;
  final LuckyMoney? earned;
  final LuckyMoney? balance;
  final List<int> levels;

  String get siteLink => '$luckySiteUrl/?ref=${Uri.encodeComponent(code)}';

  int get firstLevelPercent => levels.isNotEmpty ? levels.first : 25;

  String get shareText =>
      'Пользуюсь Lucky Internet — подключайся по моей ссылке: ${botLink ?? siteLink}';

  String get telegramShareUrl {
    final target = botLink ?? siteLink;
    final text = 'Пользуюсь Lucky Internet — подключайся по моей ссылке';
    return 'https://t.me/share/url?url=${Uri.encodeComponent(target)}&text=${Uri.encodeComponent(text)}';
  }
}

class LuckyAccountSnapshot {
  const LuckyAccountSnapshot({
    this.user,
    this.subscriptions = const [],
    this.trial = const LuckyTrialInfo(available: false),
    this.referral,
  });

  final LuckyClientUser? user;
  final List<LuckySubscription> subscriptions;
  final LuckyTrialInfo trial;
  final LuckyReferralInfo? referral;

  bool get isLoggedIn => user != null;

  LuckySubscription? get primarySubscription {
    if (subscriptions.isEmpty) return null;
    for (final s in subscriptions) {
      final st = (s.status ?? '').toLowerCase();
      if (st == 'active' || st == 'trial' || st == 'enabled') return s;
    }
    return subscriptions.first;
  }
}

class LuckyAppBonus {
  const LuckyAppBonus({
    required this.code,
    required this.days,
    required this.title,
    required this.subtitle,
    this.minConnectedMinutes = 0,
    this.countFromDrop = false,
  });

  final String code;
  final int days;
  final String title;
  final String subtitle;
  final int minConnectedMinutes;
  final bool countFromDrop;

  int get requiredSeconds =>
      minConnectedMinutes > 0 ? minConnectedMinutes * 60 : 0;
}

class LuckyNewsItem {
  const LuckyNewsItem({
    required this.id,
    required this.title,
    required this.body,
    this.badge,
    this.date,
    this.pinned = false,
    this.imageUrl,
    this.actionLabel,
    this.actionUrl,
    this.expiresAt,
  });

  final String id;
  final String title;
  final String body;
  final String? badge;
  final String? date;
  final bool pinned;
  final String? imageUrl;
  final String? actionLabel;
  final String? actionUrl;
  final String? expiresAt;

  bool get isExpired {
    final raw = expiresAt;
    if (raw == null || raw.isEmpty) return false;
    final dt = DateTime.tryParse(raw);
    if (dt == null) return false;
    return dt.isBefore(DateTime.now());
  }
}

class LuckyMoney {
  const LuckyMoney({required this.minor, required this.currency});

  final int minor;
  final String currency;

  static LuckyMoney? fromJson(Object? raw, {String fallbackCurrency = 'RUB'}) {
    if (raw is Map) {
      final minorVal = raw['minor'];
      final minor = minorVal is int
          ? minorVal
          : minorVal is num
          ? minorVal.toInt()
          : int.tryParse(minorVal?.toString() ?? '');
      if (minor == null) return null;
      final cur = raw['currency']?.toString().trim();
      return LuckyMoney(
        minor: minor,
        currency: (cur != null && cur.isNotEmpty) ? cur : fallbackCurrency,
      );
    }
    return null;
  }

  String format() {
    final absMinor = minor.abs();
    final whole = absMinor ~/ 100;
    final frac = absMinor % 100;
    final sign = minor < 0 ? '-' : '';
    final number = frac == 0
        ? '$sign$whole'
        : '$sign$whole.${frac.toString().padLeft(2, '0')}';
    return switch (currency.toUpperCase()) {
      'RUB' => '$number ₽',
      'USD' => '\$$number',
      'EUR' => '€$number',
      _ => '$number $currency',
    };
  }
}

class LuckyCatalogPeriod {
  const LuckyCatalogPeriod({
    required this.periodId,
    required this.months,
    required this.days,
    required this.price,
    this.perMonth,
    this.savingsPercent,
    this.promoPercent,
    this.promoFullPrice,
  });

  final int periodId;
  final int months;
  final int days;
  final LuckyMoney price;
  final LuckyMoney? perMonth;
  final int? savingsPercent;
  final int? promoPercent;
  final LuckyMoney? promoFullPrice;

  String get title {
    if (days > 0 && days < 28) {
      return '$days дн.';
    }
    if (months > 0) {
      return '$months мес.';
    }
    return '$days дн.';
  }
}

class LuckyCatalogOffer {
  const LuckyCatalogOffer({
    required this.tariffId,
    required this.name,
    required this.periods,
    this.categoryName,
    this.description,
    this.includedDevices = 0,
    this.extraDevicesMax = 0,
    this.trafficLimitBytes,
  });

  final int tariffId;
  final String name;
  final List<LuckyCatalogPeriod> periods;
  final String? categoryName;
  final String? description;
  final int includedDevices;
  final int extraDevicesMax;
  final int? trafficLimitBytes;
}

class LuckyCatalog {
  const LuckyCatalog({
    required this.currency,
    required this.offers,
    this.featuredTariffId,
    this.renewalAllowedBySub = const {},
  });

  final String currency;
  final List<LuckyCatalogOffer> offers;
  final int? featuredTariffId;
  final Map<String, List<int>> renewalAllowedBySub;

  List<LuckyCatalogOffer> offersForSubscription(int? subscriptionId) {
    if (subscriptionId == null) return offers;
    final allowed = renewalAllowedBySub[subscriptionId.toString()];
    if (allowed == null || allowed.isEmpty) return offers;
    final filtered = offers
        .where((o) => allowed.contains(o.tariffId))
        .toList();
    return filtered.isNotEmpty ? filtered : offers;
  }
}

class LuckyQuoteLine {
  const LuckyQuoteLine({required this.label, required this.amount});

  final String label;
  final LuckyMoney amount;
}

class LuckyPaymentMethod {
  const LuckyPaymentMethod({
    required this.provider,
    required this.title,
    this.method,
    this.kind,
    this.hint,
    this.needsEmail = false,
    this.receiptOptional = false,
    this.unavailableReason,
  });

  final String provider;
  final String title;
  final String? method;
  final String? kind;
  final String? hint;
  final bool needsEmail;
  final bool receiptOptional;
  final String? unavailableReason;

  String get selectionKey =>
      (method != null && method!.isNotEmpty) ? '$provider:$method' : provider;

  bool get isAvailable => unavailableReason == null;
}

class LuckyQuote {
  const LuckyQuote({
    required this.total,
    required this.lines,
    required this.methods,
    this.expirePreview,
    this.promotionName,
  });

  final LuckyMoney total;
  final List<LuckyQuoteLine> lines;
  final List<LuckyPaymentMethod> methods;
  final String? expirePreview;
  final String? promotionName;
}

class LuckyCheckoutResult {
  const LuckyCheckoutResult({
    required this.type,
    required this.paymentId,
    this.payUrl,
  });

  final String type;
  final String paymentId;
  final String? payUrl;

  bool get isRedirect =>
      type == 'redirect' && payUrl != null && payUrl!.isNotEmpty;

  bool get isCompleted =>
      type == 'completed' || (paymentId.isEmpty && !isRedirect);
}

class LuckyDevicesAddonOffer {
  const LuckyDevicesAddonOffer({
    required this.subscriptionId,
    required this.included,
    required this.extraNow,
    required this.canAdd,
    required this.days,
    this.monthly,
    this.perDevice,
    this.expireAt,
    this.unavailableMessage,
  });

  final int subscriptionId;
  final int included;
  final int extraNow;
  final int canAdd;
  final int days;
  final LuckyMoney? monthly;
  final LuckyMoney? perDevice;
  final String? expireAt;
  final String? unavailableMessage;

  bool get isAvailable => canAdd > 0 && unavailableMessage == null;
}

class LuckyPaymentStatus {
  const LuckyPaymentStatus({
    required this.paymentId,
    required this.status,
    required this.orderStatus,
    this.subscriptionId,
    this.payUrl,
  });

  final String paymentId;
  final String status;
  final String orderStatus;
  final String? subscriptionId;
  final String? payUrl;

  bool get isFulfilled => orderStatus == 'fulfilled';
  bool get isReview => orderStatus == 'review';
  bool get isFailed => orderStatus == 'canceled' || orderStatus == 'refunded';
  bool get isTerminal => isFulfilled || isReview || isFailed;
}

class LuckySupportAttachment {
  const LuckySupportAttachment({
    required this.id,
    required this.name,
    required this.size,
    required this.kind,
    this.removed = false,
  });

  final int id;
  final String name;
  final int size;
  final String kind;
  final bool removed;
}

class LuckySupportTicket {
  const LuckySupportTicket({
    required this.id,
    required this.status,
    required this.lastAuthor,
    this.subject,
    this.createdAt,
    this.updatedAt,
    this.closedAt,
    this.unread = 0,
    this.previewText,
    this.previewAuthor,
    this.previewFile,
    this.previewAt,
  });

  final int id;
  final String status;
  final String lastAuthor;
  final String? subject;
  final String? createdAt;
  final String? updatedAt;
  final String? closedAt;
  final int unread;
  final String? previewText;
  final String? previewAuthor;
  final String? previewFile;
  final String? previewAt;

  bool get isOpen => status == 'open';
  bool get isClosed => status == 'closed';
  String get displayTitle {
    final s = subject?.trim();
    if (s != null && s.isNotEmpty) return s;
    return 'Обращение #$id';
  }
}

class LuckySupportMessage {
  const LuckySupportMessage({
    required this.author,
    required this.body,
    this.attachments = const [],
    this.createdAt,
  });

  final String author;
  final String body;
  final List<LuckySupportAttachment> attachments;
  final String? createdAt;

  bool get isClient => author == 'client';
  bool get isAi => author == 'ai';
  bool get isSystem => author == 'system';
  bool get isSupport => author == 'support';
}

class LuckySupportThread {
  const LuckySupportThread({
    required this.ticket,
    required this.messages,
    this.aiActive = false,
    this.unread = 0,
  });

  final LuckySupportTicket ticket;
  final List<LuckySupportMessage> messages;
  final bool aiActive;
  final int unread;
}

class LuckyTopupMethodBonus {
  const LuckyTopupMethodBonus({
    required this.percent,
    this.min,
    this.max,
  });

  final int percent;
  final LuckyMoney? min;
  final LuckyMoney? max;
}

class LuckyTopupMethod {
  const LuckyTopupMethod({
    required this.provider,
    required this.title,
    this.method,
    this.hint,
    this.amounts,
    this.bonus,
    this.needsEmail = false,
  });

  final String provider;
  final String title;
  final String? method;
  final String? hint;
  final List<LuckyMoney>? amounts;
  final LuckyTopupMethodBonus? bonus;
  final bool needsEmail;

  String get key => '$provider:${method ?? ''}';
}

class LuckyTopupOptions {
  const LuckyTopupOptions({
    required this.currency,
    required this.balance,
    required this.min,
    required this.max,
    required this.presets,
    required this.methods,
  });

  final String currency;
  final LuckyMoney balance;
  final LuckyMoney min;
  final LuckyMoney max;
  final List<LuckyMoney> presets;
  final List<LuckyTopupMethod> methods;
}

class LuckySavedCard {
  const LuckySavedCard({
    required this.id,
    required this.provider,
    required this.title,
  });

  final int id;
  final String provider;
  final String title;
}

class LuckyPaymentPurchase {
  const LuckyPaymentPurchase({
    required this.kind,
    this.tariff,
    this.days,
    this.months,
    this.label,
    this.extraDevices = 0,
  });

  final String kind;
  final String? tariff;
  final int? days;
  final int? months;
  final String? label;
  final int extraDevices;

  String displayTitle() {
    final k = kind.toLowerCase();
    if (k == 'topup' || k == 'balance_topup') {
      return 'Пополнение баланса';
    }
    if (k == 'gift') {
      return tariff != null ? 'Подарок · $tariff' : 'Подарочная подписка';
    }
    if (k == 'addon' || k == 'devices' || k == 'extra_devices') {
      if (label != null && label!.isNotEmpty) return label!;
      if (extraDevices > 0) return 'Доп. устройства (+$extraDevices)';
      return 'Дополнение к подписке';
    }
    final prefix = switch (k) {
      'renew' || 'renewal' => 'Продление',
      'new' || 'subscription' || 'purchase' => 'Подписка',
      'upgrade' => 'Смена тарифа',
      _ => label != null && label!.isNotEmpty ? label! : 'Оплата',
    };
    final parts = <String>[
      prefix,
      if (tariff != null && tariff!.isNotEmpty) tariff!,
      if (months != null && months! > 0) '$months мес.'
      else if (days != null && days! > 0) '$days дн.',
    ];
    return parts.join(' · ');
  }
}

class LuckyPaymentItem {
  const LuckyPaymentItem({
    required this.id,
    required this.status,
    required this.amount,
    this.refunded,
    this.bonus,
    required this.method,
    this.autorenew = false,
    this.purchase,
    required this.createdAt,
    this.paidAt,
    this.payUrl,
  });

  final String id;
  final String status;
  final LuckyMoney amount;
  final LuckyMoney? refunded;
  final LuckyMoney? bonus;
  final String method;
  final bool autorenew;
  final LuckyPaymentPurchase? purchase;
  final String createdAt;
  final String? paidAt;
  final String? payUrl;
}

class LuckyPaymentBonus {
  const LuckyPaymentBonus({
    required this.kind,
    required this.amount,
    required this.createdAt,
  });

  final String kind;
  final LuckyMoney amount;
  final String createdAt;

  String displayTitle() {
    return switch (kind.toLowerCase()) {
      'email_bonus' => 'Бонус за подтверждение почты',
      'channel_bonus' => 'Бонус за подписку на канал',
      'telegram_bonus' => 'Бонус за привязку Telegram',
      _ => 'Бонусное начисление',
    };
  }
}

class LuckyPaymentsPage {
  const LuckyPaymentsPage({
    this.items = const [],
    this.bonuses = const [],
    this.nextCursor,
  });

  final List<LuckyPaymentItem> items;
  final List<LuckyPaymentBonus> bonuses;
  final String? nextCursor;
}

class LuckyApiClient {
  LuckyApiClient._internal()
    : _dio = Dio(
        BaseOptions(
          baseUrl: luckySiteUrl,
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 20),
          headers: const {
            'Accept': 'application/json',
            'x-sn-lang': 'ru',
            'Origin': luckySiteUrl,
            'Referer': luckyCabinetUrl,
          },
          validateStatus: (status) => status != null && status < 500,
        ),
      );

  static final LuckyApiClient instance = LuckyApiClient._internal();

  static const _cookiesPrefKey = 'lucky_api_cookies_v1';
  static const _tokenPrefKey = 'lucky_api_token_v1';

  final Dio _dio;
  final Map<String, String> _cookies = {};
  String? _bearerToken;
  bool _loaded = false;

  Future<void> _ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    final prefs = await SharedPreferences.getInstance();
    final rawCookies = prefs.getString(_cookiesPrefKey);
    if (rawCookies != null && rawCookies.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawCookies);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            final k = entry.key.toString();
            final v = entry.value?.toString() ?? '';
            if (k.isNotEmpty && v.isNotEmpty) {
              _cookies[k] = v;
            }
          }
        }
      } catch (_) {}
    }
    final token = prefs.getString(_tokenPrefKey);
    if (token != null && token.isNotEmpty) {
      _bearerToken = token;
    }
  }

  Future<void> _persistAuth() async {
    final prefs = await SharedPreferences.getInstance();
    if (_cookies.isEmpty) {
      await prefs.remove(_cookiesPrefKey);
    } else {
      await prefs.setString(_cookiesPrefKey, jsonEncode(_cookies));
    }
    if (_bearerToken == null || _bearerToken!.isEmpty) {
      await prefs.remove(_tokenPrefKey);
    } else {
      await prefs.setString(_tokenPrefKey, _bearerToken!);
    }
  }

  Future<void> clearSession() async {
    await _ensureLoaded();
    _cookies.clear();
    _bearerToken = null;
    await _persistAuth();
  }

  Map<String, dynamic> _authHeaders() {
    final headers = <String, dynamic>{};
    if (_cookies.isNotEmpty) {
      headers['Cookie'] = _cookies.entries
          .map((e) => '${e.key}=${e.value}')
          .join('; ');
    }
    if (_bearerToken != null && _bearerToken!.isNotEmpty) {
      headers['Authorization'] = 'Bearer $_bearerToken';
    }
    return headers;
  }

  Future<void> _captureAuth(Response<dynamic> response) async {
    var changed = false;
    final setCookies = response.headers['set-cookie'];
    if (setCookies != null) {
      for (final raw in setCookies) {
        final parts = raw.split(';');
        if (parts.isEmpty) continue;
        final pair = parts.first.trim();
        final eq = pair.indexOf('=');
        if (eq <= 0) continue;
        final name = pair.substring(0, eq).trim();
        final value = pair.substring(eq + 1).trim();
        final lower = raw.toLowerCase();
        final expired = lower.contains('max-age=0') || value.isEmpty;
        if (expired) {
          if (_cookies.remove(name) != null) changed = true;
        } else {
          if (_cookies[name] != value) {
            _cookies[name] = value;
            changed = true;
          }
        }
      }
    }
    final data = response.data;
    if (data is Map) {
      final token = _str(data['token']) ?? _str(data['access_token']);
      if (token != null && token.isNotEmpty && _bearerToken != token) {
        _bearerToken = token;
        changed = true;
      }
    }
    if (changed) {
      await _persistAuth();
    }
  }

  Future<dynamic> _request(
    String method,
    String path, {
    Object? data,
    bool allowUnauthorized = false,
  }) async {
    await _ensureLoaded();
    try {
      final response = await _dio.request<dynamic>(
        path,
        data: data,
        options: Options(
          method: method,
          headers: {
            ..._authHeaders(),
            if (data != null) 'Content-Type': 'application/json',
          },
        ),
      );
      await _captureAuth(response);
      final status = response.statusCode ?? 0;
      if (status == 401 && allowUnauthorized) {
        return null;
      }
      if (status >= 200 && status < 300) {
        return response.data;
      }
      throw LuckyApiException(
        _extractError(response.data, status),
        statusCode: status,
        code: response.data is Map ? _str(response.data['code']) : null,
      );
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status == 401 && allowUnauthorized) {
        return null;
      }
      final fallbackMsg = switch (e.type) {
        DioExceptionType.connectionTimeout ||
        DioExceptionType.sendTimeout ||
        DioExceptionType.receiveTimeout =>
          'Превышено время ожидания ответа от сервера',
        DioExceptionType.connectionError =>
          'Нет связи с сервером — проверьте подключение к интернету',
        DioExceptionType.badCertificate =>
          'Ошибка проверки защищённого соединения',
        DioExceptionType.cancel => 'Запрос отменён',
        _ => 'Ошибка сети при обращении к серверу',
      };
      throw LuckyApiException(
        _extractError(
          e.response?.data,
          status ?? 0,
          fallback: fallbackMsg,
        ),
        statusCode: status,
      );
    }
  }

  Future<LuckyClientUser?> getMe() async {
    final data = await _request('GET', '/api/client/me', allowUnauthorized: true);
    if (data == null || data is! Map) return null;
    final client = data['client'] is Map
        ? Map<String, dynamic>.from(data['client'] as Map)
        : Map<String, dynamic>.from(data);
    final id = _str(client['id']) ?? _str(data['id']) ?? '';
    if (id.isEmpty && client.isEmpty) return null;

    String? balanceStr;
    String? currencyStr;
    final rawBalance =
        data['balance'] ?? client['balance'] ?? client['balance_display'];
    final balanceMoney = LuckyMoney.fromJson(rawBalance);
    if (balanceMoney != null) {
      balanceStr = balanceMoney.format();
      currencyStr = null; // format() already includes the currency symbol
    } else if (rawBalance != null) {
      balanceStr = rawBalance.toString();
      currencyStr = _str(client['currency']) ?? _str(data['currency']);
    }

    return LuckyClientUser(
      id: id.isEmpty ? 'user' : id,
      email: _str(data['email']) ?? _str(client['email']),
      telegramUsername:
          _str(data['telegram_username']) ??
          _str(client['telegram_username']) ??
          _str(client['username']) ??
          _str(client['tg_username']),
      name:
          _str(data['name']) ??
          _str(client['name']) ??
          _str(client['display_name']) ??
          _str(client['first_name']),
      status: _str(client['status']),
      balance: balanceStr,
      currency: currencyStr,
      supportUnread: _int(data['support_unread']) ?? 0,
    );
  }

  Future<LuckyTelegramAuth> startTelegramAuth() async {
    final data = await _request('POST', '/api/client/auth/telegram', data: {});
    if (data is! Map) {
      throw const LuckyApiException('Неожиданный ответ от сервера авторизации');
    }
    final pollToken = _str(data['poll_token']);
    final botLink =
        _str(data['link']) ?? _str(data['bot_link']) ?? _str(data['url']);
    if (pollToken == null || botLink == null) {
      throw const LuckyApiException('Сервер не вернул ссылку Telegram-бота');
    }
    return LuckyTelegramAuth(
      pollToken: pollToken,
      botLink: botLink,
      expiresAt: _str(data['expires_at']),
    );
  }

  Future<LuckyAuthResult> pollTelegramAuth(String pollToken) async {
    final data = await _request(
      'POST',
      '/api/client/auth/telegram/status',
      data: {'poll_token': pollToken},
    );
    if (data is! Map) {
      return const LuckyAuthResult(status: 'pending');
    }
    return LuckyAuthResult(
      status: _str(data['status']) ?? 'pending',
      challenge: _str(data['challenge']),
    );
  }

  Future<LuckyAuthResult> loginWithEmail({
    required String email,
    required String password,
  }) async {
    final data = await _request(
      'POST',
      '/api/client/auth/email/password',
      data: {'email': email.trim(), 'password': password},
    );
    if (data is Map) {
      final status = _str(data['status']) ?? 'confirmed';
      return LuckyAuthResult(
        status: status,
        challenge: _str(data['challenge']),
      );
    }
    return const LuckyAuthResult(status: 'confirmed');
  }

  Future<LuckyAuthResult> verifyTotp({
    required String challenge,
    required String code,
  }) async {
    final data = await _request(
      'POST',
      '/api/client/auth/totp',
      data: {'challenge': challenge, 'code': code.trim()},
    );
    if (data is Map) {
      return LuckyAuthResult(status: _str(data['status']) ?? 'confirmed');
    }
    return const LuckyAuthResult(status: 'confirmed');
  }

  Future<void> logout() async {
    try {
      await _request('POST', '/api/client/auth/logout', data: {});
    } catch (_) {}
    await clearSession();
    snapshotNotifier.value = const LuckyAccountSnapshot();
    appBonusNotifier.value = null;
    supportUnreadNotifier.value = 0;
  }

  final ValueNotifier<LuckyAccountSnapshot?> snapshotNotifier = ValueNotifier(
    null,
  );

  void updateSnapshot(LuckyAccountSnapshot snapshot) {
    snapshotNotifier.value = snapshot;
    supportUnreadNotifier.value = snapshot.user?.supportUnread ?? 0;
  }

  Future<LuckyAccountSnapshot> refreshSnapshot({
    bool includeReferral = false,
  }) async {
    try {
      final user = await getMe();
      if (user == null) {
        const empty = LuckyAccountSnapshot();
        snapshotNotifier.value = empty;
        supportUnreadNotifier.value = 0;
        return empty;
      }
      List<LuckySubscription> subs = const [];
      LuckyTrialInfo trial = const LuckyTrialInfo(available: false);
      LuckyReferralInfo? referral;
      try {
        subs = await getSubscriptions();
      } catch (_) {}
      if (subs.isEmpty) {
        try {
          trial = await getTrialInfo();
        } catch (_) {}
      }
      if (includeReferral) {
        referral = await getReferral();
      }
      final snap = LuckyAccountSnapshot(
        user: user,
        subscriptions: subs,
        trial: trial,
        referral: referral,
      );
      snapshotNotifier.value = snap;
      supportUnreadNotifier.value = user.supportUnread;
      return snap;
    } catch (_) {
      return snapshotNotifier.value ?? const LuckyAccountSnapshot();
    }
  }

  Future<LuckyReferralInfo?> getReferral() async {
    try {
      final data = await _request('GET', '/api/client/m/referral/me');
      if (data is! Map) return null;
      final code = _str(data['code']);
      if (code == null || code.isEmpty) return null;
      final levelsRaw = data['levels'];
      final levels = <int>[];
      if (levelsRaw is List) {
        for (final item in levelsRaw) {
          final n = _int(item);
          if (n != null) levels.add(n);
        }
      }
      return LuckyReferralInfo(
        code: code,
        botLink: _str(data['bot_link']),
        invited: _int(data['invited']) ?? 0,
        earned: LuckyMoney.fromJson(data['earned']),
        balance: LuckyMoney.fromJson(data['balance']),
        levels: levels,
      );
    } catch (_) {
      return null;
    }
  }

  Future<List<LuckySubscription>> getSubscriptions() async {
    final data = await _request('GET', '/api/client/subscriptions');
    final rawList = switch (data) {
      List list => list,
      Map map when map['items'] is List => map['items'] as List,
      Map map when map['subscriptions'] is List => map['subscriptions'] as List,
      _ => const <dynamic>[],
    };

    final result = <LuckySubscription>[];
    for (final item in rawList) {
      if (item is! Map) continue;
      final root = Map<String, dynamic>.from(item);
      final nested = root['subscription'] is Map
          ? Map<String, dynamic>.from(root['subscription'] as Map)
          : root;
      if (_str(nested['ended_at']) != null) continue;
      final id =
          _str(nested['id']) ??
          _str(root['id']) ??
          _str(nested['uuid']) ??
          _str(root['uuid']) ??
          '';
      if (id.isEmpty) continue;
      var sub = _parseSubscription(id, nested, root: root);
      if (sub.subscriptionUrl == null || sub.subscriptionUrl!.isEmpty) {
        try {
          sub = await getSubscriptionDetail(id, fallback: sub);
        } catch (_) {}
      }
      result.add(sub);
    }
    return result;
  }

  Future<LuckySubscription> getSubscriptionDetail(
    String id, {
    LuckySubscription? fallback,
  }) async {
    final data = await _request('GET', '/api/client/subscriptions/$id');
    if (data is! Map) {
      return fallback ?? LuckySubscription(id: id, title: 'Lucky Internet');
    }
    final root = Map<String, dynamic>.from(data);
    final nested = root['subscription'] is Map
        ? Map<String, dynamic>.from(root['subscription'] as Map)
        : root;
    final parsed = _parseSubscription(id, nested, root: root);
    if (fallback == null) return parsed;
    return fallback.copyWith(
      title: parsed.title,
      tariffId: parsed.tariffId ?? fallback.tariffId,
      status: parsed.status ?? fallback.status,
      kind: parsed.kind ?? fallback.kind,
      subscriptionUrl: parsed.subscriptionUrl ?? fallback.subscriptionUrl,
      expiresAt: parsed.expiresAt ?? fallback.expiresAt,
      daysLeft: parsed.daysLeft ?? fallback.daysLeft,
      devicesUsed: parsed.devicesUsed ?? fallback.devicesUsed,
      devicesLimit: parsed.devicesLimit ?? fallback.devicesLimit,
      extraDevices: parsed.extraDevices ?? fallback.extraDevices,
      trafficUsed: parsed.trafficUsed ?? fallback.trafficUsed,
      trafficLimit: parsed.trafficLimit ?? fallback.trafficLimit,
      autorenewEnabled: parsed.autorenewEnabled,
      autorenewPeriodId: parsed.autorenewPeriodId ?? fallback.autorenewPeriodId,
      externalRenewalStatus:
          parsed.externalRenewalStatus ?? fallback.externalRenewalStatus,
      tariffBlocked: parsed.tariffBlocked,
    );
  }

  Future<void> setSubscriptionAutorenew(
    String subscriptionId, {
    required bool enabled,
    int? periodId,
  }) async {
    await _request(
      'PUT',
      '/api/client/subscriptions/$subscriptionId/autorenew',
      data: {
        'enabled': enabled,
        if (periodId != null) 'period_id': periodId,
      },
    );
  }

  Future<List<LuckySavedCard>> getSavedPaymentMethods() async {
    final data = await _request('GET', '/api/client/payment-methods');
    final rawList = switch (data) {
      Map map when map['items'] is List => map['items'] as List,
      List list => list,
      _ => const <dynamic>[],
    };
    final result = <LuckySavedCard>[];
    for (final item in rawList) {
      if (item is! Map) continue;
      final m = Map<String, dynamic>.from(item);
      final id = _int(m['id']);
      if (id == null) continue;
      final provider = _str(m['provider']) ?? '';
      final title = _str(m['title']) ?? (provider.isNotEmpty ? provider : 'Карта');
      result.add(LuckySavedCard(id: id, provider: provider, title: title));
    }
    return result;
  }

  Future<void> unlinkPaymentMethod(int id) async {
    try {
      await _request('DELETE', '/api/client/payment-methods/$id');
    } on LuckyApiException catch (e) {
      if (e.statusCode == 404) return;
      rethrow;
    }
  }

  Future<LuckyPaymentsPage> getPayments({
    String? before,
    int limit = 20,
  }) async {
    final query = before != null && before.isNotEmpty
        ? '?limit=$limit&before=${Uri.encodeQueryComponent(before)}'
        : '?limit=$limit';
    final data = await _request('GET', '/api/client/payments$query');
    if (data is! Map) return const LuckyPaymentsPage();
    final map = Map<String, dynamic>.from(data);

    final items = <LuckyPaymentItem>[];
    final rawItems = map['items'];
    if (rawItems is List) {
      for (final raw in rawItems) {
        if (raw is! Map) continue;
        final m = Map<String, dynamic>.from(raw);
        final id = _str(m['id']) ?? '';
        final amount = LuckyMoney.fromJson(m['amount']);
        if (id.isEmpty || amount == null) continue;
        LuckyPaymentPurchase? purchase;
        if (m['purchase'] is Map) {
          final p = Map<String, dynamic>.from(m['purchase'] as Map);
          purchase = LuckyPaymentPurchase(
            kind: _str(p['kind']) ?? '',
            tariff: _str(p['tariff']),
            days: _int(p['days']),
            months: _int(p['months']),
            label: _str(p['label']),
            extraDevices: _int(p['extra_devices']) ?? 0,
          );
        }
        items.add(
          LuckyPaymentItem(
            id: id,
            status: _str(m['status']) ?? 'pending',
            amount: amount,
            refunded: LuckyMoney.fromJson(m['refunded']),
            bonus: LuckyMoney.fromJson(m['bonus']),
            method: _str(m['method']) ?? 'Оплата',
            autorenew: m['autorenew'] == true,
            purchase: purchase,
            createdAt: _str(m['created_at']) ?? '',
            paidAt: _str(m['paid_at']),
            payUrl: _str(m['pay_url']),
          ),
        );
      }
    }

    final bonuses = <LuckyPaymentBonus>[];
    final rawBonuses = map['bonuses'];
    if (rawBonuses is List) {
      for (final raw in rawBonuses) {
        if (raw is! Map) continue;
        final m = Map<String, dynamic>.from(raw);
        final amount = LuckyMoney.fromJson(m['amount']);
        if (amount == null) continue;
        bonuses.add(
          LuckyPaymentBonus(
            kind: _str(m['kind']) ?? '',
            amount: amount,
            createdAt: _str(m['created_at']) ?? '',
          ),
        );
      }
    }

    return LuckyPaymentsPage(
      items: items,
      bonuses: bonuses,
      nextCursor: _str(map['next']),
    );
  }

  Future<LuckyTrialInfo> getTrialInfo() async {
    try {
      final data = await _request('GET', '/api/client/trial');
      if (data is Map) {
        final available =
            data['available'] == true ||
            data['eligible'] == true ||
            data['can_activate'] == true ||
            (data['variants'] is List && (data['variants'] as List).isNotEmpty);
        final days = _int(data['days']) ?? _int(data['trial_days']);
        return LuckyTrialInfo(available: available, days: days);
      }
    } catch (_) {}
    return const LuckyTrialInfo(available: false);
  }

  Future<void> activateTrial() async {
    await _request('POST', '/api/client/trial', data: {});
  }

  Future<List<LuckyDevice>> getDevices(String subscriptionId) async {
    final data = await _request(
      'GET',
      '/api/client/subscriptions/$subscriptionId/devices',
    );
    final rawList = switch (data) {
      List list => list,
      Map map when map['items'] is List => map['items'] as List,
      Map map when map['devices'] is List => map['devices'] as List,
      _ => const <dynamic>[],
    };
    final devices = <LuckyDevice>[];
    for (final item in rawList) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      final hwid = _str(map['hwid']) ?? _str(map['id']) ?? '';
      if (hwid.isEmpty) continue;
      final title = _str(map['title']);
      final model = _str(map['device_model']) ?? _str(map['model']);
      final platform =
          _str(map['platform']) ?? _str(map['device_os']) ?? _str(map['os']);
      final app = _str(map['app']);
      final primaryName = title ?? model ?? platform;
      final label = [
        if (primaryName != null && primaryName.isNotEmpty) primaryName,
        if (platform != null &&
            platform.isNotEmpty &&
            platform != primaryName)
          platform,
        if (app != null && app.isNotEmpty) app,
      ].join(' · ');
      devices.add(
        LuckyDevice(
          hwid: hwid,
          label: label.isNotEmpty ? label : hwid,
          platform: platform,
          model: title ?? model,
          lastSeen:
              _str(map['added_at']) ??
              _str(map['updated_at']) ??
              _str(map['last_seen']) ??
              _str(map['created_at']),
        ),
      );
    }
    return devices;
  }

  Future<void> removeDevice(String subscriptionId, String hwid) async {
    await _request(
      'DELETE',
      '/api/client/subscriptions/$subscriptionId/devices/${Uri.encodeComponent(hwid)}',
    );
  }

  Future<String> activatePromo(String code, {String? subscriptionId}) async {
    final parsedSubId = subscriptionId != null
        ? int.tryParse(subscriptionId.trim())
        : null;
    final data = await _request(
      'POST',
      '/api/client/m/promo/activate',
      data: {
        'code': code.trim(),
        if (parsedSubId != null)
          'subscription_id': parsedSubId
        else if (subscriptionId != null && subscriptionId.isNotEmpty)
          'subscription_id': subscriptionId,
      },
    );
    if (data is Map) {
      final addedDays = _int(data['days']);
      if (addedDays != null && addedDays > 0) {
        return 'Промокод применён: +$addedDays дн. к подписке!';
      }
      return _str(data['message']) ?? 'Промокод успешно активирован';
    }
    return 'Промокод успешно активирован';
  }

  Future<bool> checkPromoEligible(String code) async {
    try {
      await _request(
        'POST',
        '/api/client/m/promo/check',
        data: {'code': code.trim()},
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<LuckyCatalog> getCatalog() async {
    final data = await _request('GET', '/api/client/catalog?step=opened');
    if (data is! Map) {
      throw const LuckyApiException('Не удалось загрузить каталог тарифов');
    }
    final currency = _str(data['currency']) ?? 'RUB';
    final featured = _int(data['featured']);
    final renewalAllowed = <String, List<int>>{};
    final renewal = data['renewal'];
    if (renewal is Map && renewal['subscriptions'] is Map) {
      for (final entry in (renewal['subscriptions'] as Map).entries) {
        if (entry.value is List) {
          renewalAllowed[entry.key.toString()] = [
            for (final v in entry.value as List)
              if (_int(v) != null) _int(v)!,
          ];
        }
      }
    }

    final offers = <LuckyCatalogOffer>[];
    final rawTariffs = data['tariffs'];
    if (rawTariffs is List) {
      for (final item in rawTariffs) {
        if (item is! Map) continue;
        final tariff = item['tariff'] is Map
            ? Map<String, dynamic>.from(item['tariff'] as Map)
            : null;
        if (tariff == null) continue;
        final tariffId = _int(tariff['id']);
        final name = _str(tariff['name']);
        if (tariffId == null || name == null) continue;

        final category = item['category'] is Map
            ? Map<String, dynamic>.from(item['category'] as Map)
            : null;
        final devices = tariff['devices'] is Map
            ? Map<String, dynamic>.from(tariff['devices'] as Map)
            : null;
        final extraDevices = devices?['extra'] is Map
            ? Map<String, dynamic>.from(devices!['extra'] as Map)
            : null;
        final traffic = tariff['traffic'] is Map
            ? Map<String, dynamic>.from(tariff['traffic'] as Map)
            : null;

        final periods = <LuckyCatalogPeriod>[];
        final rawPeriods = item['periods'];
        if (rawPeriods is List) {
          for (final p in rawPeriods) {
            if (p is! Map) continue;
            final periodId = _int(p['period_id']);
            final price = LuckyMoney.fromJson(
              p['price'],
              fallbackCurrency: currency,
            );
            if (periodId == null || price == null) continue;
            final promo = p['promotion'] is Map
                ? Map<String, dynamic>.from(p['promotion'] as Map)
                : null;
            periods.add(
              LuckyCatalogPeriod(
                periodId: periodId,
                months: _int(p['months']) ?? 0,
                days: _int(p['days']) ?? 0,
                price: price,
                perMonth: LuckyMoney.fromJson(
                  p['per_month'],
                  fallbackCurrency: currency,
                ),
                savingsPercent: _int(p['savings_percent']),
                promoPercent: _int(promo?['percent']),
                promoFullPrice: LuckyMoney.fromJson(
                  promo?['full_price'],
                  fallbackCurrency: currency,
                ),
              ),
            );
          }
        }
        if (periods.isEmpty) continue;
        offers.add(
          LuckyCatalogOffer(
            tariffId: tariffId,
            name: name,
            periods: periods,
            categoryName: _str(category?['name']),
            description: _str(tariff['description']),
            includedDevices: _int(devices?['included']) ?? 0,
            extraDevicesMax: _int(extraDevices?['max']) ?? 0,
            trafficLimitBytes: _int(traffic?['limit_bytes']),
          ),
        );
      }
    }

    return LuckyCatalog(
      currency: currency,
      offers: offers,
      featuredTariffId: featured,
      renewalAllowedBySub: renewalAllowed,
    );
  }

  Future<LuckyQuote> getQuote({
    required int tariffId,
    required int periodId,
    int extraDevices = 0,
    int? subscriptionId,
    String? promoCode,
  }) async {
    final trimmedPromo = promoCode?.trim();
    final data = await _request(
      'POST',
      '/api/client/quote?step=checkout',
      data: {
        'tariff_id': tariffId,
        'period_id': periodId,
        'extra_devices': extraDevices,
        'subscription_id': subscriptionId,
        'promo_code': (trimmedPromo != null && trimmedPromo.isNotEmpty)
            ? trimmedPromo
            : null,
      },
    );
    if (data is! Map) {
      throw const LuckyApiException('Не удалось рассчитать стоимость');
    }
    return _parseQuoteResponse(Map<String, dynamic>.from(data));
  }

  Future<LuckyDevicesAddonOffer?> getDevicesAddonOffer(
    int subscriptionId,
  ) async {
    try {
      final data = await _request(
        'GET',
        '/api/client/m/options/offer/$subscriptionId',
      );
      if (data is! Map) return null;
      final devicesWrap = data['devices'];
      if (devicesWrap is! Map) return null;
      final offer = devicesWrap['offer'];
      final unavail = devicesWrap['unavailable'];
      final unavailMsg = unavail is Map ? _str(unavail['message']) : null;
      if (offer is! Map) {
        return LuckyDevicesAddonOffer(
          subscriptionId: subscriptionId,
          included: 0,
          extraNow: 0,
          canAdd: 0,
          days: 0,
          unavailableMessage:
              unavailMsg ?? 'Докупка устройств недоступна для этой подписки',
        );
      }
      return LuckyDevicesAddonOffer(
        subscriptionId: _int(offer['subscription_id']) ?? subscriptionId,
        included: _int(offer['included']) ?? 0,
        extraNow: _int(offer['extra_now']) ?? 0,
        canAdd: _int(offer['can_add']) ?? 0,
        days: _int(offer['days']) ?? 0,
        monthly: LuckyMoney.fromJson(offer['monthly']),
        perDevice: LuckyMoney.fromJson(offer['per_device']),
        expireAt: _str(offer['expire_at']),
        unavailableMessage: unavailMsg,
      );
    } catch (_) {
      return null;
    }
  }

  Future<LuckyQuote> getDevicesAddonQuote({
    required int subscriptionId,
    required int count,
  }) async {
    final data = await _request(
      'POST',
      '/api/client/items/quote',
      data: {
        'module': 'options',
        'kind': 'devices',
        'payload': {'subscription_id': subscriptionId, 'count': count},
        'subscription_id': subscriptionId,
      },
    );
    if (data is! Map) {
      throw const LuckyApiException('Не удалось рассчитать стоимость');
    }
    return _parseQuoteResponse(Map<String, dynamic>.from(data));
  }

  Future<LuckyCheckoutResult> checkoutDevicesAddon({
    required int subscriptionId,
    required int count,
    required String provider,
    String? method,
    String? email,
    bool noReceipt = false,
  }) async {
    final trimmedEmail = email?.trim();
    final payload = <String, dynamic>{
      if (trimmedEmail != null && trimmedEmail.isNotEmpty)
        'email': trimmedEmail,
      if (noReceipt) 'no_receipt': true,
      'item': {
        'module': 'options',
        'kind': 'devices',
        'payload': {'subscription_id': subscriptionId, 'count': count},
        'subscription_id': subscriptionId,
      },
      'provider': provider,
      if (method != null && method.isNotEmpty) 'method': method,
      'return_url': '$luckyCabinetUrl/addons',
    };
    final data = await _request(
      'POST',
      '/api/client/items/checkout',
      data: payload,
    );
    if (data is! Map) {
      throw const LuckyApiException('Сервер не вернул данные платежа');
    }
    return LuckyCheckoutResult(
      type: _str(data['type']) ?? 'completed',
      paymentId: _str(data['payment_id']) ?? '',
      payUrl: _str(data['pay_url']),
    );
  }

  LuckyQuote _parseQuoteResponse(Map<String, dynamic> data) {
    final quoteObj = data['quote'] is Map
        ? Map<String, dynamic>.from(data['quote'] as Map)
        : Map<String, dynamic>.from(data);
    final currency = _str(quoteObj['currency']) ?? 'RUB';
    final total =
        LuckyMoney.fromJson(quoteObj['total'], fallbackCurrency: currency) ??
        LuckyMoney(minor: 0, currency: currency);

    final lines = <LuckyQuoteLine>[];
    if (quoteObj['lines'] is List) {
      for (final l in quoteObj['lines'] as List) {
        if (l is! Map) continue;
        final label = _str(l['label']);
        final amount = LuckyMoney.fromJson(
          l['amount'],
          fallbackCurrency: currency,
        );
        if (label != null && amount != null) {
          lines.add(LuckyQuoteLine(label: label, amount: amount));
        }
      }
    }

    final methods = <LuckyPaymentMethod>[];
    if (data['methods'] is List) {
      for (final m in data['methods'] as List) {
        if (m is! Map) continue;
        final provider = _str(m['provider']);
        final title = _str(m['title']);
        if (provider == null || title == null) continue;
        String? unavailableReason;
        final unavail = m['unavailable'];
        if (unavail is Map) {
          final type = _str(unavail['type']);
          if (type == 'insufficient_balance') {
            final bal = LuckyMoney.fromJson(
              unavail['balance'],
              fallbackCurrency: currency,
            );
            unavailableReason = bal != null
                ? 'Недостаточно средств (баланс: ${bal.format()})'
                : 'Недостаточно средств на балансе';
          } else if (type == 'no_stars_price') {
            unavailableReason = 'Недоступно для этого тарифа';
          } else if (type != null) {
            unavailableReason = 'Временно недоступно';
          }
        }
        methods.add(
          LuckyPaymentMethod(
            provider: provider,
            title: title,
            method: _str(m['method']),
            kind: _str(m['kind']),
            hint: _str(m['hint']),
            needsEmail: m['needs_email'] == true,
            receiptOptional: m['receipt_optional'] == true,
            unavailableReason: unavailableReason,
          ),
        );
      }
    }

    final promo = data['promotion'] is Map
        ? Map<String, dynamic>.from(data['promotion'] as Map)
        : null;

    return LuckyQuote(
      total: total,
      lines: lines,
      methods: methods,
      expirePreview: _str(data['expire_preview']),
      promotionName: _str(promo?['name']),
    );
  }

  Future<LuckyCheckoutResult> checkout({
    required int tariffId,
    required int periodId,
    required String provider,
    String? method,
    int extraDevices = 0,
    int? subscriptionId,
    String? promoCode,
    String? email,
    bool noReceipt = false,
  }) async {
    final trimmedPromo = promoCode?.trim();
    final trimmedEmail = email?.trim();
    final payload = <String, dynamic>{
      if (trimmedEmail != null && trimmedEmail.isNotEmpty)
        'email': trimmedEmail,
      if (noReceipt) 'no_receipt': true,
      'cart': {
        'tariff_id': tariffId,
        'period_id': periodId,
        'extra_devices': extraDevices,
        'subscription_id': subscriptionId,
        'promo_code': (trimmedPromo != null && trimmedPromo.isNotEmpty)
            ? trimmedPromo
            : null,
      },
      'provider': provider,
      if (method != null && method.isNotEmpty) 'method': method,
      'return_url': '$luckyCabinetUrl/pay',
    };
    final data = await _request('POST', '/api/client/checkout', data: payload);
    if (data is! Map) {
      throw const LuckyApiException('Сервер не вернул данные платежа');
    }
    final paymentId = _str(data['payment_id']) ?? '';
    if (paymentId.isEmpty) {
      throw const LuckyApiException('Не получен номер платежа');
    }
    return LuckyCheckoutResult(
      type: _str(data['type']) ?? 'paid',
      paymentId: paymentId,
      payUrl: _str(data['pay_url']) ?? _str(data['url']),
    );
  }

  Future<LuckyTopupOptions> getTopupOptions() async {
    final data = await _request('GET', '/api/client/topup');
    if (data is! Map) {
      throw const LuckyApiException('Пополнение баланса недоступно');
    }
    final currency = _str(data['currency']) ?? 'RUB';
    final balance =
        LuckyMoney.fromJson(data['balance'], fallbackCurrency: currency) ??
        LuckyMoney(minor: 0, currency: currency);
    final min =
        LuckyMoney.fromJson(data['min'], fallbackCurrency: currency) ??
        LuckyMoney(minor: 10000, currency: currency);
    final max =
        LuckyMoney.fromJson(data['max'], fallbackCurrency: currency) ??
        LuckyMoney(minor: 10000000, currency: currency);

    final presets = <LuckyMoney>[];
    if (data['presets'] is List) {
      for (final p in data['presets'] as List) {
        final m = LuckyMoney.fromJson(p, fallbackCurrency: currency);
        if (m != null && m.minor > 0) presets.add(m);
      }
    }

    final methods = <LuckyTopupMethod>[];
    if (data['methods'] is List) {
      for (final raw in data['methods'] as List) {
        if (raw is! Map) continue;
        final m = Map<String, dynamic>.from(raw);
        final provider = _str(m['provider']);
        final title = _str(m['title']);
        if (provider == null || title == null) continue;
        List<LuckyMoney>? amounts;
        if (m['amounts'] is List) {
          final parsed = <LuckyMoney>[];
          for (final a in m['amounts'] as List) {
            final money = LuckyMoney.fromJson(a, fallbackCurrency: currency);
            if (money != null && money.minor > 0) parsed.add(money);
          }
          if (parsed.isNotEmpty) amounts = parsed;
        }
        LuckyTopupMethodBonus? bonus;
        if (m['bonus'] is Map) {
          final b = Map<String, dynamic>.from(m['bonus'] as Map);
          final pct = _int(b['percent']) ?? 0;
          if (pct > 0) {
            bonus = LuckyTopupMethodBonus(
              percent: pct,
              min: LuckyMoney.fromJson(b['min'], fallbackCurrency: currency),
              max: LuckyMoney.fromJson(b['max'], fallbackCurrency: currency),
            );
          }
        }
        methods.add(
          LuckyTopupMethod(
            provider: provider,
            title: title,
            method: _str(m['method']),
            hint: _str(m['hint']),
            amounts: amounts,
            bonus: bonus,
            needsEmail: m['needs_email'] == true,
          ),
        );
      }
    }

    return LuckyTopupOptions(
      currency: currency,
      balance: balance,
      min: min,
      max: max,
      presets: presets,
      methods: methods,
    );
  }

  Future<LuckyCheckoutResult> topupBalance({
    required String amount,
    required String provider,
    String? method,
    String? email,
  }) async {
    final trimmedEmail = email?.trim();
    final payload = <String, dynamic>{
      'amount': amount.trim(),
      'provider': provider,
      if (method != null && method.isNotEmpty) 'method': method,
      if (trimmedEmail != null && trimmedEmail.isNotEmpty)
        'email': trimmedEmail,
      'return_url': luckyCabinetUrl,
    };
    final data = await _request('POST', '/api/client/topup', data: payload);
    if (data is! Map) {
      throw const LuckyApiException('Сервер не вернул данные платежа');
    }
    return LuckyCheckoutResult(
      type: _str(data['type']) ?? 'completed',
      paymentId: _str(data['payment_id']) ?? '',
      payUrl: _str(data['pay_url']) ?? _str(data['url']),
    );
  }

  Future<LuckyPaymentStatus> getPaymentStatus(String paymentId) async {
    final data = await _request(
      'GET',
      '/api/client/payments/${Uri.encodeComponent(paymentId)}',
    );
    if (data is! Map) {
      return LuckyPaymentStatus(
        paymentId: paymentId,
        status: 'pending',
        orderStatus: 'pending',
      );
    }
    return LuckyPaymentStatus(
      paymentId: _str(data['payment_id']) ?? paymentId,
      status: _str(data['status']) ?? 'pending',
      orderStatus: _str(data['order_status']) ?? 'pending',
      subscriptionId: _str(data['subscription_id']),
      payUrl: _str(data['pay_url']),
    );
  }

  Future<void> cancelPayment(String paymentId) async {
    await _request(
      'POST',
      '/api/client/payments/${Uri.encodeComponent(paymentId)}/cancel',
      data: {},
    );
  }

  Future<String?> fetchTelegramAuthProxyConfig() async {
    try {
      final response = await _dio.get<String>(
        luckyTelegramProxyConfigUrl,
        options: Options(
          responseType: ResponseType.plain,
          receiveTimeout: const Duration(seconds: 5),
          sendTimeout: const Duration(seconds: 5),
          headers: const {'Accept': 'text/plain, application/x-yaml, */*'},
        ),
      );
      if (response.statusCode == 200) {
        final body = response.data?.trim();
        if (body != null && body.isNotEmpty && body.contains('proxies:')) {
          return body;
        }
      }
    } catch (_) {}
    return null;
  }

  static const _seenNewsKey = 'lucky_news_seen_ids';
  static const _dismissedBannerKey = 'lucky_news_dismissed_banner_ids';
  static const _claimedBonusCodesKey = 'lucky_app_bonus_claimed_codes';
  static const _connectedSecondsKey = 'lucky_connected_seconds_v1';
  static const _bonusSecondsPrefix = 'lucky_bonus_secs_v1_';

  LuckyAppBonus? _configuredAppBonus;
  bool _connectedSecsLoaded = false;
  final Map<String, int> _bonusSeconds = {};
  final ValueNotifier<int> connectedSecondsNotifier = ValueNotifier(0);
  final ValueNotifier<LuckyAppBonus?> appBonusNotifier = ValueNotifier(null);
  final ValueNotifier<List<LuckyNewsItem>> newsNotifier = ValueNotifier(
    const [],
  );
  final ValueNotifier<Set<String>> seenNewsIdsNotifier = ValueNotifier(
    const {},
  );
  final ValueNotifier<Set<String>> dismissedBannerIdsNotifier = ValueNotifier(
    const {},
  );
  final ValueNotifier<int> supportUnreadNotifier = ValueNotifier(0);

  Future<int> refreshSupportUnread() async {
    try {
      final data = await _request('GET', '/api/client/support/unread');
      if (data is Map) {
        final count = _int(data['tickets']) ?? 0;
        supportUnreadNotifier.value = count;
        return count;
      }
    } catch (_) {}
    return supportUnreadNotifier.value;
  }

  Future<List<LuckySupportTicket>> getSupportTickets() async {
    final data = await _request('GET', '/api/client/support/tickets');
    final rawList = switch (data) {
      List list => list,
      Map map when map['tickets'] is List => map['tickets'] as List,
      Map map when map['items'] is List => map['items'] as List,
      _ => const <dynamic>[],
    };
    final result = <LuckySupportTicket>[];
    var totalUnread = 0;
    for (final item in rawList) {
      if (item is! Map) continue;
      final parsed = _parseSupportTicket(Map<String, dynamic>.from(item));
      if (parsed != null) {
        if (parsed.unread > 0) totalUnread++;
        result.add(parsed);
      }
    }
    supportUnreadNotifier.value = totalUnread;
    return result;
  }

  Future<int> createSupportTicket({
    String? subject,
    required String body,
    int? subscriptionId,
  }) async {
    final trimmedSubject = subject?.trim();
    final payload = <String, dynamic>{
      if (trimmedSubject != null && trimmedSubject.isNotEmpty)
        'subject': trimmedSubject,
      'body': body.trim(),
      if (subscriptionId != null) 'subscription_id': subscriptionId,
      'files': const <int>[],
    };
    final data = await _request(
      'POST',
      '/api/client/support/tickets',
      data: payload,
    );
    if (data is Map) {
      final id = _int(data['ticket_id']) ?? _int(data['id']);
      if (id != null && id > 0) return id;
    }
    throw const LuckyApiException('Не удалось создать обращение');
  }

  Future<LuckySupportThread> getSupportTicket(int id) async {
    final data = await _request('GET', '/api/client/support/tickets/$id');
    if (data is! Map) {
      throw const LuckyApiException('Не удалось загрузить обращение');
    }
    final thread = _parseSupportThread(Map<String, dynamic>.from(data));
    unawaited(refreshSupportUnread());
    return thread;
  }

  Future<LuckySupportThread> replySupportTicket(
    int id, {
    required String body,
  }) async {
    final data = await _request(
      'POST',
      '/api/client/support/tickets/$id',
      data: {'body': body.trim(), 'files': const <int>[]},
    );
    if (data is! Map) {
      throw const LuckyApiException('Не удалось отправить сообщение');
    }
    return _parseSupportThread(Map<String, dynamic>.from(data));
  }

  Future<LuckySupportThread> askSupportOperator(int id) async {
    final data = await _request(
      'POST',
      '/api/client/support/tickets/$id/operator',
      data: const <String, dynamic>{},
    );
    if (data is! Map) {
      throw const LuckyApiException('Не удалось переключить на оператора');
    }
    return _parseSupportThread(Map<String, dynamic>.from(data));
  }

  Future<void> closeSupportTicket(int id) async {
    await _request(
      'POST',
      '/api/client/support/tickets/$id/close',
      data: const <String, dynamic>{},
    );
    unawaited(refreshSupportUnread());
  }

  LuckySupportTicket? _parseSupportTicket(Map<String, dynamic> map) {
    final id = _int(map['id']);
    if (id == null || id <= 0) return null;
    final preview = map['preview'] is Map
        ? Map<String, dynamic>.from(map['preview'] as Map)
        : null;
    return LuckySupportTicket(
      id: id,
      status: _str(map['status']) ?? 'open',
      lastAuthor: _str(map['last_author']) ?? 'client',
      subject: _str(map['subject']),
      createdAt: _str(map['created_at']),
      updatedAt: _str(map['updated_at']),
      closedAt: _str(map['closed_at']),
      unread: _int(map['unread']) ?? 0,
      previewText: _str(preview?['text']),
      previewAuthor: _str(preview?['author']),
      previewFile: _str(preview?['file']),
      previewAt: _str(preview?['at']),
    );
  }

  LuckySupportThread _parseSupportThread(Map<String, dynamic> map) {
    final ticketRaw = map['ticket'] is Map
        ? Map<String, dynamic>.from(map['ticket'] as Map)
        : map;
    final ticket =
        _parseSupportTicket(ticketRaw) ??
        const LuckySupportTicket(id: 0, status: 'open', lastAuthor: 'client');
    final messages = <LuckySupportMessage>[];
    if (map['messages'] is List) {
      for (final item in map['messages'] as List) {
        if (item is! Map) continue;
        final m = Map<String, dynamic>.from(item);
        final attachments = <LuckySupportAttachment>[];
        if (m['attachments'] is List) {
          for (final att in m['attachments'] as List) {
            if (att is! Map) continue;
            final a = Map<String, dynamic>.from(att);
            final attId = _int(a['id']);
            final name = _str(a['name']);
            if (attId != null && name != null) {
              attachments.add(
                LuckySupportAttachment(
                  id: attId,
                  name: name,
                  size: _int(a['size']) ?? 0,
                  kind: _str(a['kind']) ?? 'file',
                  removed: a['removed'] == true,
                ),
              );
            }
          }
        }
        messages.add(
          LuckySupportMessage(
            author: _str(m['author']) ?? 'support',
            body: m['body']?.toString() ?? '',
            attachments: attachments,
            createdAt: _str(m['created_at']),
          ),
        );
      }
    }
    final ai = map['ai'] is Map
        ? Map<String, dynamic>.from(map['ai'] as Map)
        : null;
    final aiActive = _str(ai?['state']) == 'active';
    return LuckySupportThread(
      ticket: ticket,
      messages: messages,
      aiActive: aiActive,
      unread: _int(map['unread']) ?? 0,
    );
  }

  int get unreadNewsCount {
    final seen = seenNewsIdsNotifier.value;
    var count = 0;
    for (final item in newsNotifier.value) {
      if (!seen.contains(item.id)) count++;
    }
    return count;
  }

  Future<void> _loadNewsPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      seenNewsIdsNotifier.value =
          (prefs.getStringList(_seenNewsKey) ?? const []).toSet();
      dismissedBannerIdsNotifier.value =
          (prefs.getStringList(_dismissedBannerKey) ?? const []).toSet();
    } catch (_) {}
  }

  Future<List<LuckyNewsItem>> refreshNews() async {
    await _loadNewsPrefs();
    try {
      final response = await _dio.get<dynamic>(
        luckyNewsFeedUrl,
        options: Options(
          receiveTimeout: const Duration(seconds: 6),
          sendTimeout: const Duration(seconds: 6),
          headers: const {'Accept': 'application/json'},
        ),
      );
      if (response.statusCode == 200) {
        dynamic data = response.data;
        if (data is String) {
          data = jsonDecode(data);
        }
        if (data is Map && data['app_bonus'] is Map) {
          final b = Map<String, dynamic>.from(data['app_bonus'] as Map);
          final code = _str(b['code']);
          final days = _int(b['days']) ?? 3;
          final minMinutes = _int(b['min_connected_minutes']) ?? 0;
          final countFromDrop = b['count_from_drop'] == true;
          if (code != null && code.isNotEmpty) {
            _configuredAppBonus = LuckyAppBonus(
              code: code,
              days: days,
              title: _str(b['title']) ?? 'Подарок за приложение: +$days дн.',
              subtitle:
                  _str(b['subtitle']) ??
                  'Разовый бонус за установку Lucky Internet',
              minConnectedMinutes: minMinutes > 0 ? minMinutes : 0,
              countFromDrop: countFromDrop,
            );
            await _ensureConnectedSecondsLoaded(bonusCode: code);
          } else {
            _configuredAppBonus = null;
          }
        } else {
          _configuredAppBonus = null;
        }
        final rawList = switch (data) {
          Map map when map['items'] is List => map['items'] as List,
          List list => list,
          _ => const <dynamic>[],
        };
        final items = <LuckyNewsItem>[];
        for (final entry in rawList) {
          if (entry is! Map) continue;
          final map = Map<String, dynamic>.from(entry);
          final id = _str(map['id']);
          final title = _str(map['title']);
          final body = _str(map['body']);
          if (id == null || title == null || body == null) continue;
          final item = LuckyNewsItem(
            id: id,
            title: title,
            body: body,
            badge: _str(map['badge']),
            date: _str(map['date']),
            pinned: map['pinned'] == true,
            imageUrl: _str(map['image_url']),
            actionLabel: _str(map['action_label']),
            actionUrl: _str(map['action_url']),
            expiresAt: _str(map['expires_at']),
          );
          if (!item.isExpired) items.add(item);
        }
        items.sort((a, b) {
          if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
          return 0;
        });
        newsNotifier.value = items;
        unawaited(refreshAppBonus());
        return items;
      }
    } catch (_) {}
    return newsNotifier.value;
  }

  Future<void> _ensureConnectedSecondsLoaded({String? bonusCode}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!_connectedSecsLoaded) {
        _connectedSecsLoaded = true;
        connectedSecondsNotifier.value =
            prefs.getInt(_connectedSecondsKey) ?? 0;
      }
      if (bonusCode != null &&
          bonusCode.isNotEmpty &&
          !_bonusSeconds.containsKey(bonusCode)) {
        _bonusSeconds[bonusCode] =
            prefs.getInt('$_bonusSecondsPrefix$bonusCode') ?? 0;
      }
    } catch (_) {}
  }

  int connectedSecondsFor(LuckyAppBonus bonus) {
    if (bonus.countFromDrop) {
      return _bonusSeconds[bonus.code] ?? 0;
    }
    return connectedSecondsNotifier.value;
  }

  bool isBonusUnlocked(LuckyAppBonus bonus) {
    final req = bonus.requiredSeconds;
    if (req <= 0) return true;
    return connectedSecondsFor(bonus) >= req;
  }

  double bonusProgress(LuckyAppBonus bonus) {
    final req = bonus.requiredSeconds;
    if (req <= 0) return 1.0;
    return (connectedSecondsFor(bonus) / req).clamp(0.0, 1.0).toDouble();
  }

  Future<void> recordConnectedTick(int deltaSeconds) async {
    if (deltaSeconds <= 0) return;
    final bonus = _configuredAppBonus;
    await _ensureConnectedSecondsLoaded(bonusCode: bonus?.code);
    final nextTotal = connectedSecondsNotifier.value + deltaSeconds;
    if (bonus != null && bonus.countFromDrop) {
      final nextBonus = (_bonusSeconds[bonus.code] ?? 0) + deltaSeconds;
      _bonusSeconds[bonus.code] = nextBonus;
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt('$_bonusSecondsPrefix${bonus.code}', nextBonus);
      } catch (_) {}
    }
    connectedSecondsNotifier.value = nextTotal;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_connectedSecondsKey, nextTotal);
    } catch (_) {}
  }

  Future<void> refreshAppBonus() async {
    final bonus = _configuredAppBonus;
    final snap = snapshotNotifier.value;
    final sub = snap?.primarySubscription;
    if (bonus == null || snap == null || !snap.isLoggedIn || sub == null) {
      appBonusNotifier.value = null;
      return;
    }
    await _ensureConnectedSecondsLoaded(bonusCode: bonus.code);
    final statusLower = (sub.status ?? '').toLowerCase();
    if (statusLower == 'expired' || statusLower == 'disabled') {
      appBonusNotifier.value = null;
      return;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final claimed = prefs.getStringList(_claimedBonusCodesKey) ?? const [];
      if (claimed.contains('${snap.user!.id}:${bonus.code}')) {
        appBonusNotifier.value = null;
        return;
      }
    } catch (_) {}
    final eligible = await checkPromoEligible(bonus.code);
    appBonusNotifier.value = eligible ? bonus : null;
  }

  Future<String> claimAppBonus(LuckySubscription sub) async {
    final bonus = appBonusNotifier.value ?? _configuredAppBonus;
    if (bonus == null) {
      throw const LuckyApiException('Бонус сейчас недоступен');
    }
    await _ensureConnectedSecondsLoaded(bonusCode: bonus.code);
    if (!isBonusUnlocked(bonus)) {
      final leftMins =
          ((bonus.requiredSeconds - connectedSecondsFor(bonus)) / 60)
              .ceil()
              .clamp(1, 999999)
              .toInt();
      throw LuckyApiException(
        'Бонус откроется через ~$leftMins мин. работы с включённым VPN',
      );
    }
    final userId = snapshotNotifier.value?.user?.id ?? '';
    try {
      final msg = await activatePromo(bonus.code, subscriptionId: sub.id);
      await _markBonusClaimed(userId, bonus.code);
      appBonusNotifier.value = null;
      unawaited(refreshSnapshot(includeReferral: true));
      return msg;
    } on LuckyApiException catch (e) {
      if (e.code == 'promo.already_used') {
        await _markBonusClaimed(userId, bonus.code);
        appBonusNotifier.value = null;
      }
      rethrow;
    }
  }

  Future<void> _markBonusClaimed(String userId, String code) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = (prefs.getStringList(_claimedBonusCodesKey) ?? const [])
          .toSet();
      list.add('$userId:$code');
      await prefs.setStringList(_claimedBonusCodesKey, list.toList());
    } catch (_) {}
  }

  Future<void> markAllNewsSeen() async {
    final ids = {
      ...seenNewsIdsNotifier.value,
      for (final item in newsNotifier.value) item.id,
    };
    seenNewsIdsNotifier.value = ids;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_seenNewsKey, ids.toList());
    } catch (_) {}
  }

  Future<void> dismissNewsBanner(String id) async {
    final ids = {...dismissedBannerIdsNotifier.value, id};
    dismissedBannerIdsNotifier.value = ids;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_dismissedBannerKey, ids.toList());
    } catch (_) {}
  }

  LuckySubscription _parseSubscription(
    String id,
    Map<String, dynamic> map, {
    Map<String, dynamic>? root,
  }) {
    final mirror = map['mirror'] is Map
        ? Map<String, dynamic>.from(map['mirror'] as Map)
        : null;
    final tariff = root?['tariff'] is Map
        ? Map<String, dynamic>.from(root!['tariff'] as Map)
        : (map['tariff'] is Map
            ? Map<String, dynamic>.from(map['tariff'] as Map)
            : null);
    final progress = root?['progress'] is Map
        ? Map<String, dynamic>.from(root!['progress'] as Map)
        : null;
    final url =
        _str(root?['subscription_url']) ??
        _str(map['subscription_url']) ??
        _str(root?['url']) ??
        _str(map['url']);
    final title =
        _str(tariff?['name']) ??
        _str(root?['trial_name']) ??
        _str(map['tariff_name']) ??
        _str(map['name']) ??
        _str(map['title']) ??
        _str(root?['tariff_name']) ??
        'Lucky Internet';
    final autorenewMap = map['autorenew'] is Map
        ? Map<String, dynamic>.from(map['autorenew'] as Map)
        : null;
    final renewalMap = root?['renewal'] is Map
        ? Map<String, dynamic>.from(root!['renewal'] as Map)
        : null;
    return LuckySubscription(
      id: id,
      title: title,
      tariffId: _int(map['tariff_id']) ?? _int(tariff?['id']),
      status: _str(root?['status']) ?? _str(map['status']),
      kind: _str(map['kind']),
      subscriptionUrl: url,
      expiresAt:
          _str(mirror?['expire_at']) ??
          _str(map['expires_at']) ??
          _str(map['expire_at']) ??
          _str(map['valid_until']) ??
          _str(root?['expires_at']),
      daysLeft: _int(progress?['days_left']),
      devicesUsed:
          _int(mirror?['devices_count']) ??
          _int(map['devices_used']) ??
          _int(root?['devices_used']),
      devicesLimit:
          _int(mirror?['hwid_limit']) ??
          _int(map['devices_limit']) ??
          _int(map['hwid_device_limit']) ??
          _int(root?['devices_limit']),
      extraDevices:
          _int(map['extra_devices']) ??
          _int(root?['extra_devices']),
      trafficUsed:
          _str(mirror?['traffic_used_bytes']) ??
          _str(map['traffic_used']) ??
          _str(root?['traffic_used']),
      trafficLimit:
          _str(mirror?['traffic_limit_bytes']) ??
          _str(map['traffic_limit']) ??
          _str(root?['traffic_limit']),
      autorenewEnabled: autorenewMap?['enabled'] == true,
      autorenewPeriodId: _int(autorenewMap?['period_id']),
      externalRenewalStatus: _str(renewalMap?['status']),
      tariffBlocked: root?['tariff_blocked'] == true,
    );
  }

  static String? _str(Object? value) {
    if (value == null) return null;
    final s = value.toString().trim();
    return s.isEmpty ? null : s;
  }

  static int? _int(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  static String _extractError(
    dynamic data,
    int status, {
    String fallback = 'Ошибка запроса',
  }) {
    if (data is Map) {
      final msg =
          _str(data['message']) ??
          _str(data['error']) ??
          _str(data['detail']);
      if (msg != null) return msg;
    }
    if (status == 401) return 'Требуется вход в аккаунт';
    if (status == 403) return 'Доступ ограничен';
    if (status == 429) return 'Слишком много запросов, попробуйте позже';
    return status > 0 ? '$fallback (HTTP $status)' : fallback;
  }
}

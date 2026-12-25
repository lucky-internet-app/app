import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/services/lucky_api.dart';
import 'package:fl_clash/services/lucky_diagnostics.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/views/lucky_device_limit.dart';
import 'package:fl_clash/views/lucky_news.dart';
import 'package:fl_clash/views/lucky_payments.dart';
import 'package:fl_clash/views/lucky_store.dart';
import 'package:fl_clash/views/lucky_support.dart';
import 'package:fl_clash/views/lucky_topup.dart';
import 'package:fl_clash/widgets/lucky_meters.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

class LuckyAccountView extends ConsumerStatefulWidget {
  const LuckyAccountView({super.key, this.autoStartTelegram = false});

  final bool autoStartTelegram;

  @override
  ConsumerState<LuckyAccountView> createState() => _LuckyAccountViewState();
}

class _LuckyAccountViewState extends ConsumerState<LuckyAccountView> {
  final _api = LuckyApiClient.instance;
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _totpController = TextEditingController();
  final _promoController = TextEditingController();

  bool _loading = true;
  bool _busy = false;
  bool _didAutoStartTelegram = false;
  String? _error;

  LuckyClientUser? _user;
  List<LuckySubscription> _subscriptions = const [];
  LuckyTrialInfo _trial = const LuckyTrialInfo(available: false);
  LuckyReferralInfo? _referral;
  final Map<String, List<LuckyDevice>> _devicesBySub = {};
  final Set<String> _expandedDeviceSubs = {};
  final Set<String> _togglingAutorenewSubs = {};

  late final ProfilesAction _profilesAction;
  late final void Function(bool) _setTunEnabled;
  LuckyTelegramAuth? _pendingTelegram;
  Timer? _telegramPollTimer;
  Timer? _tempProxyTimeout;
  int? _tempProxyProfileId;
  int? _previousProfileId;
  bool _enabledTunForTempProxy = false;
  String? _totpChallenge;

  @override
  void initState() {
    super.initState();
    _profilesAction = ref.read(profilesActionProvider.notifier);
    final patchNotifier = ref.read(patchClashConfigProvider.notifier);
    _setTunEnabled = (enabled) {
      patchNotifier.update((state) => state.copyWith.tun(enable: enabled));
    };
    unawaited(_initView());
  }

  Future<void> _initView() async {
    await _profilesAction.cleanupTempTelegramProfiles(
      stopCoreIfRunningTemp: true,
    );
    if (!mounted) return;
    await _loadAccount();
  }

  @override
  void dispose() {
    _telegramPollTimer?.cancel();
    _tempProxyTimeout?.cancel();
    if (_enabledTunForTempProxy) {
      _enabledTunForTempProxy = false;
      _setTunEnabled(false);
    }
    if (_tempProxyProfileId != null) {
      final prevId = _previousProfileId;
      _tempProxyProfileId = null;
      _previousProfileId = null;
      unawaited(
        _profilesAction.cleanupTempTelegramProfiles(
          switchToProfileId: prevId,
          stopCoreIfRunningTemp: true,
        ),
      );
    }
    _emailController.dispose();
    _passwordController.dispose();
    _totpController.dispose();
    _promoController.dispose();
    super.dispose();
  }

  Future<void> _loadAccount({bool autoSyncFirst = false}) async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final user = await _api.getMe();
      if (!mounted) return;
      if (user == null) {
        _api.updateSnapshot(const LuckyAccountSnapshot());
        setState(() {
          _user = null;
          _subscriptions = const [];
          _devicesBySub.clear();
          _trial = const LuckyTrialInfo(available: false);
          _referral = null;
          _loading = false;
        });
        if (widget.autoStartTelegram && !_didAutoStartTelegram) {
          _didAutoStartTelegram = true;
          unawaited(_startTelegramLogin());
        }
        return;
      }

      List<LuckySubscription> subs = const [];
      LuckyTrialInfo trial = const LuckyTrialInfo(available: false);
      LuckyReferralInfo? referral;
      try {
        subs = await _api.getSubscriptions();
      } catch (_) {}
      if (subs.isEmpty) {
        trial = await _api.getTrialInfo();
      }
      try {
        referral = await _api.getReferral();
      } catch (_) {}

      final devicesMap = <String, List<LuckyDevice>>{};
      for (final sub in subs) {
        try {
          devicesMap[sub.id] = await _api.getDevices(sub.id);
        } catch (_) {}
      }

      if (!mounted) return;
      _api.updateSnapshot(
        LuckyAccountSnapshot(
          user: user,
          subscriptions: subs,
          trial: trial,
          referral: referral,
        ),
      );
      unawaited(_api.refreshAppBonus());
      setState(() {
        _user = user;
        _subscriptions = subs;
        _trial = trial;
        _referral = referral;
        _devicesBySub
          ..clear()
          ..addAll(devicesMap);
        _loading = false;
      });

      if (autoSyncFirst && subs.isNotEmpty) {
        final firstWithUrl = subs.where(
          (s) => s.subscriptionUrl != null && s.subscriptionUrl!.isNotEmpty,
        );
        if (firstWithUrl.isNotEmpty) {
          await _syncSubscription(
            firstWithUrl.first,
            silentIfExists: true,
            selectAsCurrent: true,
          );
        }
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<bool> _enableTempTelegramProxy() async {
    if (ref.read(isStartProvider)) return false;
    final yaml = await _api.fetchTelegramAuthProxyConfig();
    if (yaml == null || !mounted) return false;
    try {
      final profile =
          await Profile.normal(
            label: ProfilesAction.tempTelegramAuthLabel,
          ).saveFile(
            Uint8List.fromList(utf8.encode(yaml)),
            validate: (path, key) =>
                ref.read(coreHandlerProvider).validateProfile(path, key),
          );
      if (!mounted) return false;
      final currentId = ref.read(currentProfileIdProvider);
      final currentProfile = currentId == null
          ? null
          : ref.read(profilesProvider).getProfile(currentId);
      _previousProfileId =
          (currentProfile != null &&
              !_profilesAction.isTempTelegramProfile(currentProfile))
          ? currentId
          : null;
      _tempProxyProfileId = profile.id;
      await _profilesAction.cleanupTempTelegramProfiles(excludeId: profile.id);
      if (!mounted) return false;
      _profilesAction.putProfile(profile);
      ref.read(currentProfileIdProvider.notifier).value = profile.id;
      if (system.isDesktop) {
        if (!ref.read(networkSettingProvider).systemProxy &&
            ref.read(systemProxyAllowedProvider)) {
          ref
              .read(networkSettingProvider.notifier)
              .update((state) => state.copyWith(systemProxy: true));
        }
        // Telegram Desktop ignores Windows/macOS system proxy by default,
        // so temporarily enable TUN so Telegram.exe routes through the auth proxy.
        if (!ref.read(patchClashConfigProvider).tun.enable) {
          _enabledTunForTempProxy = true;
          _setTunEnabled(true);
        }
      }
      await ref.read(setupActionProvider.notifier).applyProfile(force: true);
      if (!mounted) return false;
      await ref
          .read(setupActionProvider.notifier)
          .setRunning(true, initialize: !ref.read(initProvider));
      _tempProxyTimeout?.cancel();
      _tempProxyTimeout = Timer(
        const Duration(minutes: 2),
        () => unawaited(_cleanupTempTelegramProxy()),
      );
      if (mounted) {
        final tunActive = ref.read(patchClashConfigProvider).tun.enable;
        context.showNotifier(
          system.isDesktop && !tunActive
              ? 'Включён временный прокси для входа (без TUN)'
              : 'Включён временный прокси для входа через Telegram',
          level: MessageLevel.info,
        );
      }
      return true;
    } catch (e) {
      commonPrint.log(
        'temp telegram proxy failed: $e',
        logLevel: LogLevel.warning,
      );
      await _cleanupTempTelegramProxy();
      return false;
    }
  }

  Future<void> _cleanupTempTelegramProxy({
    bool restorePrevious = true,
    bool restoreTun = true,
  }) async {
    _tempProxyTimeout?.cancel();
    _tempProxyTimeout = null;
    final prevId = _previousProfileId;
    final shouldRestoreTun = restoreTun && _enabledTunForTempProxy;
    _tempProxyProfileId = null;
    _previousProfileId = null;
    if (shouldRestoreTun) {
      _enabledTunForTempProxy = false;
      _setTunEnabled(false);
    }
    try {
      await _profilesAction.cleanupTempTelegramProfiles(
        switchToProfileId: restorePrevious ? prevId : null,
        stopCoreIfRunningTemp: true,
      );
    } catch (_) {}
  }

  Future<void> _launchExternal(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && mounted) {
      await Clipboard.setData(ClipboardData(text: url));
      if (mounted) {
        context.showNotifier(
          'Ссылка скопирована в буфер обмена',
          level: MessageLevel.info,
        );
      }
    }
  }

  Future<void> _startTelegramLogin() async {
    _cancelTelegramPolling();
    setState(() {
      _busy = true;
      _error = null;
      _totpChallenge = null;
    });
    try {
      final auth = await _api.startTelegramAuth();
      if (!mounted) return;
      await _enableTempTelegramProxy();
      if (!mounted) return;
      setState(() {
        _pendingTelegram = auth;
        _busy = false;
      });
      unawaited(_launchExternal(auth.botLink));
      _telegramPollTimer = Timer.periodic(
        const Duration(milliseconds: 2500),
        (_) => unawaited(_pollTelegramOnce()),
      );
    } catch (e) {
      await _cleanupTempTelegramProxy();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _pollTelegramOnce() async {
    final pending = _pendingTelegram;
    if (pending == null || !mounted) return;
    try {
      final res = await _api.pollTelegramAuth(pending.pollToken);
      if (!mounted) return;
      if (res.isConfirmed) {
        _cancelTelegramPolling(cleanupProxy: false);
        final prevId = _previousProfileId;
        _tempProxyTimeout?.cancel();
        _tempProxyTimeout = null;
        _tempProxyProfileId = null;
        _previousProfileId = null;
        // Keep TUN enabled after successful desktop login so Telegram/Discord/games
        // work seamlessly once the user connects their synced subscription.
        _enabledTunForTempProxy = false;
        if (!mounted) return;
        context.showNotifier(
          'Вход через Telegram выполнен',
          level: MessageLevel.success,
        );
        await _loadAccount(autoSyncFirst: true);
        await _profilesAction.cleanupTempTelegramProfiles(
          switchToProfileId: prevId,
          stopCoreIfRunningTemp: true,
        );
      } else if (res.isTotpRequired && res.challenge != null) {
        _cancelTelegramPolling();
        setState(() {
          _totpChallenge = res.challenge;
        });
      } else if (res.status == 'rejected' || res.status == 'expired') {
        _cancelTelegramPolling();
        setState(() {
          _error = res.status == 'rejected'
              ? 'Вход отклонён в Telegram'
              : 'Время подтверждения истекло, попробуйте ещё раз';
        });
      }
    } catch (_) {}
  }

  void _cancelTelegramPolling({bool cleanupProxy = true}) {
    _telegramPollTimer?.cancel();
    _telegramPollTimer = null;
    if (cleanupProxy && _tempProxyProfileId != null) {
      unawaited(_cleanupTempTelegramProxy());
    }
    if (mounted && _pendingTelegram != null) {
      setState(() => _pendingTelegram = null);
    }
  }

  Future<void> _loginWithEmail() async {
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    if (email.isEmpty || password.isEmpty) {
      setState(() => _error = 'Введите почту и пароль');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = await _api.loginWithEmail(email: email, password: password);
      if (!mounted) return;
      if (res.isTotpRequired && res.challenge != null) {
        setState(() {
          _totpChallenge = res.challenge;
          _busy = false;
        });
        return;
      }
      _passwordController.clear();
      setState(() => _busy = false);
      context.showNotifier('Вы вошли в аккаунт', level: MessageLevel.success);
      await _loadAccount(autoSyncFirst: true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _submitTotp() async {
    final challenge = _totpChallenge;
    final code = _totpController.text.trim();
    if (challenge == null || code.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _api.verifyTotp(challenge: challenge, code: code);
      if (!mounted) return;
      _totpController.clear();
      setState(() {
        _totpChallenge = null;
        _busy = false;
      });
      context.showNotifier('Вход подтверждён', level: MessageLevel.success);
      await _loadAccount(autoSyncFirst: true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _logout() async {
    setState(() => _busy = true);
    await _api.logout();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _user = null;
      _subscriptions = const [];
      _devicesBySub.clear();
      _error = null;
    });
    context.showNotifier('Вы вышли из аккаунта', level: MessageLevel.info);
  }

  Future<void> _syncSubscription(
    LuckySubscription sub, {
    bool silentIfExists = false,
    bool selectAsCurrent = false,
  }) async {
    final url = sub.subscriptionUrl;
    if (url == null || url.isEmpty) {
      context.showNotifier(
        'Ссылка подписки не найдена. Откройте личный кабинет.',
        level: MessageLevel.warning,
      );
      return;
    }
    setState(() => _busy = true);
    try {
      final profiles = ref.read(profilesProvider);
      Profile? existing;
      for (final p in profiles) {
        if (p.url.trim() == url.trim()) {
          existing = p;
          break;
        }
      }
      Profile? syncedProfile;
      if (existing != null) {
        if (!silentIfExists) {
          await _profilesAction.updateProfile(existing, showLoading: true);
          syncedProfile = ref.read(profilesProvider).getProfile(existing.id);
          if (mounted && syncedProfile?.headers.deviceLimitReached != true) {
            context.showNotifier(
              'Подписка «${existing.realLabel}» обновлена',
              level: MessageLevel.success,
            );
          }
        } else {
          syncedProfile = existing;
        }
        if (mounted && selectAsCurrent) {
          final hasTemp = ref
              .read(profilesProvider)
              .any(_profilesAction.isTempTelegramProfile);
          if (hasTemp) {
            await _profilesAction.cleanupTempTelegramProfiles(
              switchToProfileId: existing.id,
              stopCoreIfRunningTemp: true,
            );
          } else if (ref.read(currentProfileIdProvider) != existing.id) {
            ref.read(currentProfileIdProvider.notifier).value = existing.id;
            await ref
                .read(setupActionProvider.notifier)
                .applyProfile(force: true);
          }
        }
      } else {
        final added = await _profilesAction.addProfileFromLink(
          url,
          label: sub.title,
          showProfiles: false,
        );
        syncedProfile = added;
        if (mounted && added != null && selectAsCurrent) {
          if (ref.read(currentProfileIdProvider) != added.id) {
            ref.read(currentProfileIdProvider.notifier).value = added.id;
            await ref
                .read(setupActionProvider.notifier)
                .applyProfile(force: true);
          }
        }
        if (mounted &&
            added != null &&
            !added.headers.deviceLimitReached) {
          context.showNotifier(
            'Подписка «${added.realLabel}» добавлена в приложение',
            level: MessageLevel.success,
          );
        }
      }
      if (mounted && syncedProfile?.headers.deviceLimitReached == true) {
        final resolved = await BaseNavigator.push<bool>(
          context,
          LuckyDeviceLimitView(
            subscription: sub,
            userEmail: _user?.email,
          ),
        );
        if (resolved == true && mounted) {
          unawaited(_loadAccount());
        }
      }
    } catch (e) {
      if (mounted) {
        context.showNotifier(e.toString(), level: MessageLevel.error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _activateTrial() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _api.activateTrial();
      if (!mounted) return;
      context.showNotifier(
        'Пробный период активирован!',
        level: MessageLevel.success,
      );
      await _loadAccount(autoSyncFirst: true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removeDevice(String subId, LuckyDevice device) async {
    setState(() => _busy = true);
    try {
      await _api.removeDevice(subId, device.hwid);
      if (!mounted) return;
      context.showNotifier(
        'Устройство отвязано',
        level: MessageLevel.success,
      );
      await _loadAccount();
    } catch (e) {
      if (!mounted) return;
      context.showNotifier(e.toString(), level: MessageLevel.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _claimAppBonus(LuckySubscription sub) async {
    setState(() => _busy = true);
    try {
      final msg = await _api.claimAppBonus(sub);
      if (!mounted) return;
      context.showNotifier(msg, level: MessageLevel.success);
      await _loadAccount();
    } catch (e) {
      if (!mounted) return;
      context.showNotifier(e.toString(), level: MessageLevel.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _activatePromo() async {
    final code = _promoController.text.trim();
    if (code.isEmpty) return;
    setState(() => _busy = true);
    try {
      final subId = _subscriptions.isNotEmpty ? _subscriptions.first.id : null;
      final msg = await _api.activatePromo(code, subscriptionId: subId);
      if (!mounted) return;
      _promoController.clear();
      context.showNotifier(msg, level: MessageLevel.success);
      await _loadAccount();
    } catch (e) {
      if (!mounted) return;
      context.showNotifier(e.toString(), level: MessageLevel.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openTopup() async {
    final done = await BaseNavigator.push<bool>(
      context,
      LuckyTopupView(userEmail: _user?.email),
    );
    if (done == true && mounted) {
      await _loadAccount();
    }
  }

  Future<void> _openPayments() async {
    await BaseNavigator.push(context, const LuckyPaymentsView());
    if (mounted) {
      unawaited(_loadAccount());
    }
  }

  Future<void> _toggleAutorenew(LuckySubscription sub, bool enabled) async {
    if (_togglingAutorenewSubs.contains(sub.id)) return;
    final previous = _subscriptions;
    setState(() {
      _togglingAutorenewSubs.add(sub.id);
      _subscriptions = _subscriptions
          .map(
            (s) => s.id == sub.id ? s.copyWith(autorenewEnabled: enabled) : s,
          )
          .toList();
    });
    try {
      await _api.setSubscriptionAutorenew(
        sub.id,
        enabled: enabled,
        periodId: sub.autorenewPeriodId,
      );
      LuckySubscription? updated;
      try {
        updated = await _api.getSubscriptionDetail(sub.id, fallback: sub);
      } catch (_) {}
      if (!mounted) return;
      if (updated != null) {
        final refreshed = updated;
        setState(() {
          _subscriptions = _subscriptions
              .map((s) => s.id == sub.id ? refreshed : s)
              .toList();
        });
      }
      _api.updateSnapshot(
        LuckyAccountSnapshot(
          user: _user,
          subscriptions: _subscriptions,
          trial: _trial,
          referral: _referral,
        ),
      );
      context.showNotifier(
        enabled ? 'Автопродление включено' : 'Автопродление выключено',
        level: MessageLevel.success,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _subscriptions = previous);
      context.showNotifier(e.toString(), level: MessageLevel.error);
    } finally {
      if (mounted) {
        setState(() => _togglingAutorenewSubs.remove(sub.id));
      }
    }
  }

  Future<void> _openStore({
    int? subscriptionId,
    String? title,
    LuckySubscription? subscription,
    bool addonsOnly = false,
  }) async {
    final purchased = await BaseNavigator.push<bool>(
      context,
      LuckyStoreView(
        subscriptionId: subscriptionId,
        currentTitle: title,
        userEmail: _user?.email,
        currentSubscription: subscription,
        initialAddonsMode: addonsOnly,
      ),
    );
    if (purchased == true && mounted) {
      await _loadAccount();
    }
  }

  @override
  Widget build(BuildContext context) {
    return CommonScaffold(
      title: 'Lucky Internet',
      isLoading: _loading || _busy,
      iconActions: [
        if (_user != null)
          IconButtonData(
            glyph: AppGlyphs.sync,
            tooltip: 'Обновить данные',
            onPressed: _busy ? null : () => unawaited(_loadAccount()),
          ),
      ],
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _user == null
          ? _buildLoginView(context)
          : _buildAccountView(context, _user!),
    );
  }

  Widget _buildLoginView(BuildContext context) {
    final cs = context.colorScheme;
    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        context.contentTopPadding + 8,
        16,
        32 + context.bottomInset,
      ),
      children: [
        Column(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: Image.asset(
                'assets/images/icon.png',
                width: 76,
                height: 76,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Личный кабинет',
              style: AppTextStyle.title2.of(context, emphasized: true),
            ),
            const SizedBox(height: 6),
            Text(
              'Войдите в Lucky Internet, чтобы автоматически подтянуть подписку и управлять устройствами.',
              textAlign: TextAlign.center,
              style: AppTextStyle.subheadline
                  .of(context)
                  .copyWith(color: cs.onSurfaceVariant),
            ),
          ],
        ),
        const SizedBox(height: 20),
        if (_error != null) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: cs.errorContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              _error!,
              style: TextStyle(color: cs.onErrorContainer),
            ),
          ),
          const SizedBox(height: 14),
        ],
        if (_totpChallenge != null) ...[
          generateSection(
            title: 'Двухфакторная проверка (2FA)',
            items: [
              _SectionCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _totpController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: '6-значный код из приложения 2FA',
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: _busy ? null : _submitTotp,
                      child: const Text('Подтвердить вход'),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
        ],
        generateSection(
          title: 'Быстрый вход через Telegram',
          items: [
            _SectionCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_pendingTelegram != null) ...[
                    Text(
                      'Откройте @luckyinternetbot в Telegram и нажмите «Подтвердить». Приложение войдёт автоматически.',
                      style: AppTextStyle.footnote
                          .of(context)
                          .copyWith(color: cs.onSurfaceVariant),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton(
                            onPressed: () => unawaited(
                              _launchExternal(_pendingTelegram!.botLink),
                            ),
                            child: const Text('Открыть Telegram'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: () async {
                            await Clipboard.setData(
                              ClipboardData(text: _pendingTelegram!.botLink),
                            );
                            if (mounted) {
                              context.showNotifier(
                                'Ссылка скопирована',
                                level: MessageLevel.success,
                              );
                            }
                          },
                          child: const Text('Копировать'),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: _cancelTelegramPolling,
                          child: const Text('Отмена'),
                        ),
                      ],
                    ),
                    if (system.isDesktop &&
                        !ref.watch(
                          patchClashConfigProvider.select((s) => s.tun.enable),
                        ) &&
                        ref.watch(isStartProvider)) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Telegram Desktop не подключается без TUN? Нажмите, чтобы временно подключить локальный прокси:',
                              style: AppTextStyle.caption1
                                  .of(context)
                                  .copyWith(color: cs.onSurfaceVariant),
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton(
                            onPressed: () {
                              final port = ref
                                  .read(patchClashConfigProvider)
                                  .mixedPort;
                              final effectivePort = port > 0 ? port : 7890;
                              unawaited(
                                _launchExternal(
                                  'tg://socks?server=127.0.0.1&port=$effectivePort',
                                ),
                              );
                            },
                            child: const Text('Прокси в TG'),
                          ),
                        ],
                      ),
                    ],
                  ] else
                    TonalButton(
                      size: TonalButtonSize.bar,
                      glyph: AppGlyphs.send,
                      label: 'Войти через Telegram',
                      onPressed: _busy ? null : _startTelegramLogin,
                    ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        generateSection(
          title: 'Вход по почте и паролю',
          items: [
            _SectionCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _emailController,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'Email',
                      hintText: 'you@example.com',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _passwordController,
                    obscureText: true,
                    decoration: const InputDecoration(labelText: 'Пароль'),
                    onSubmitted: (_) => unawaited(_loginWithEmail()),
                  ),
                  const SizedBox(height: 14),
                  FilledButton(
                    onPressed: _busy ? null : _loginWithEmail,
                    child: const Text('Войти'),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        generateSection(
          title: 'Нет аккаунта или нужен Google / Яндекс?',
          items: [
            ListItem(
              leading: const GlyphIcon(AppGlyphs.globe),
              title: const Text('Открыть кабинет в браузере'),
              subtitle: const Text('lucky-internet.com/cabinet'),
              trailing: const GlyphIcon(AppGlyphs.openExternal),
              onTap: () => unawaited(_launchExternal(luckyCabinetUrl)),
            ),
            ListItem(
              leading: const GlyphIcon(AppGlyphs.send),
              title: const Text('Telegram-бот Lucky Internet'),
              subtitle: const Text('@luckyinternetbot'),
              trailing: const GlyphIcon(AppGlyphs.openExternal),
              onTap: () => unawaited(_launchExternal(luckyBotUrl)),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildAccountView(BuildContext context, LuckyClientUser user) {
    final cs = context.colorScheme;
    final subSubtitleParts = <String>[
      if (user.email != null && user.email != user.displayName) user.email!,
      if (user.balance != null)
        'Баланс: ${user.balance}${user.currency != null ? ' ${user.currency}' : ''}',
    ];

    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        context.contentTopPadding + 8,
        16,
        32 + context.bottomInset,
      ),
      children: [
        if (_error != null) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: cs.errorContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              _error!,
              style: TextStyle(color: cs.onErrorContainer),
            ),
          ),
          const SizedBox(height: 14),
        ],
        generateSection(
          title: 'Профиль',
          items: [
            ListItem(
              leading: const GlyphIcon(AppGlyphs.account),
              title: Text(user.displayName),
              subtitle: Text(
                subSubtitleParts.isNotEmpty
                    ? subSubtitleParts.join(' · ')
                    : 'Авторизован в lucky-internet.com',
              ),
              trailing: TextButton(
                onPressed: _busy ? null : _logout,
                child: const Text('Выйти'),
              ),
            ),
            ListItem(
              leading: const GlyphIcon(AppGlyphs.add),
              title: const Text('Пополнить баланс'),
              subtitle: Text(
                user.balance != null && user.balance!.isNotEmpty
                    ? 'Текущий баланс: ${user.balance}'
                    : 'Пополнение счёта в приложении',
              ),
              trailing: const GlyphIcon(AppGlyphs.chevronForward),
              onTap: _busy ? null : () => unawaited(_openTopup()),
            ),
            ListItem(
              leading: const GlyphIcon(AppGlyphs.clock),
              title: const Text('Оплаты и карты'),
              subtitle: const Text(
                'История платежей и привязанные способы оплаты',
              ),
              trailing: const GlyphIcon(AppGlyphs.chevronForward),
              onTap: _busy ? null : () => unawaited(_openPayments()),
            ),
          ],
        ),
        ValueListenableBuilder<LuckyAppBonus?>(
          valueListenable: _api.appBonusNotifier,
          builder: (context, bonus, _) {
            final primary = _subscriptions.isNotEmpty
                ? _subscriptions.firstWhere(
                    (s) => (s.status ?? '').toLowerCase() != 'expired',
                    orElse: () => _subscriptions.first,
                  )
                : null;
            if (bonus == null ||
                primary == null ||
                (primary.status ?? '').toLowerCase() == 'expired') {
              return const SizedBox.shrink();
            }
            final isRunning = ref.watch(isStartProvider);
            return ValueListenableBuilder<int>(
              valueListenable: _api.connectedSecondsNotifier,
              builder: (context, _, _) {
                final unlocked = _api.isBonusUnlocked(bonus);
                final progress = _api.bonusProgress(bonus);
                final secs = _api.connectedSecondsFor(bonus);
                final curMins = (secs ~/ 60)
                    .clamp(
                      0,
                      bonus.minConnectedMinutes > 0
                          ? bonus.minConnectedMinutes
                          : 999999,
                    )
                    .toInt();
                final leftMins = bonus.requiredSeconds > secs
                    ? ((bonus.requiredSeconds - secs) / 60).ceil()
                    : 0;
                return Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: generateSection(
                    title: 'Бонус за приложение',
                    items: [
                      _SectionCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                GlyphIcon(
                                  AppGlyphs.sparkle,
                                  color: unlocked
                                      ? cs.primary
                                      : cs.onSurfaceVariant,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        bonus.title,
                                        style: AppTextStyle.subheadline.of(
                                          context,
                                          emphasized: true,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        unlocked
                                            ? bonus.subtitle
                                            : (isRunning
                                                ? 'С VPN: $curMins / ${bonus.minConnectedMinutes} мин · осталось ~$leftMins мин'
                                                : 'Включите VPN в приложении — нужно ${bonus.minConnectedMinutes} мин. работы'),
                                        style: AppTextStyle.footnote
                                            .of(context)
                                            .copyWith(
                                              color: cs.onSurfaceVariant,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (unlocked) ...[
                                  const SizedBox(width: 10),
                                  FilledButton(
                                    onPressed: _busy
                                        ? null
                                        : () =>
                                            unawaited(_claimAppBonus(primary)),
                                    child: const Text('Забрать'),
                                  ),
                                ],
                              ],
                            ),
                            if (!unlocked && bonus.minConnectedMinutes > 0) ...[
                              const SizedBox(height: 10),
                              LuckyGradientBar(
                                value: progress,
                                colors: const [
                                  Color(0xFF18B86A),
                                  Color(0xFF22D3EE),
                                ],
                                height: 6,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        ),
        const SizedBox(height: 16),
        if (_subscriptions.isEmpty)
          generateSection(
            title: 'Подписки',
            items: [
              _SectionCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Активных подписок пока нет.',
                      style: AppTextStyle.subheadline.of(context),
                    ),
                    const SizedBox(height: 12),
                    if (_trial.available) ...[
                      FilledButton(
                        onPressed: _busy ? null : _activateTrial,
                        child: Text(
                          _trial.days != null
                              ? 'Активировать триал (${_trial.days} дн.)'
                              : 'Активировать бесплатный триал',
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    FilledButton(
                      onPressed: _busy ? null : () => unawaited(_openStore()),
                      child: const Text('Выбрать тариф и купить'),
                    ),
                  ],
                ),
              ),
            ],
          )
        else
          generateSection(
            title: 'Подписки',
            items: [
              for (final sub in _subscriptions)
                _SectionCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const GlyphIcon(AppGlyphs.bolt),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  sub.title,
                                  style: AppTextStyle.headline.of(
                                    context,
                                    emphasized: true,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  _formatSubSubtitle(sub),
                                  style: AppTextStyle.footnote
                                      .of(context)
                                      .copyWith(color: cs.onSurfaceVariant),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      Builder(
                        builder: (context) {
                          final profileInfo = ref.watch(
                            currentProfileProvider.select(
                              (p) => p?.subscriptionInfo,
                            ),
                          );
                          final traffic = LuckyTrafficStats.resolve(
                            subscription: sub,
                            subscriptionInfo: _subscriptions.length == 1
                                ? profileInfo
                                : null,
                          );
                          final statusLower = (sub.status ?? '').toLowerCase();
                          final expired =
                              statusLower == 'expired' ||
                              statusLower == 'disabled' ||
                              (sub.daysLeft != null && sub.daysLeft! <= 0);
                          final devUsed =
                              sub.devicesUsed ?? _devicesBySub[sub.id]?.length;
                          if (traffic == null &&
                              sub.daysLeft == null &&
                              !expired &&
                              devUsed == null &&
                              sub.devicesLimit == null) {
                            return const SizedBox.shrink();
                          }
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (traffic != null) ...[
                                const SizedBox(height: 12),
                                LuckyTrafficBar(stats: traffic),
                              ],
                              if (sub.daysLeft != null ||
                                  expired ||
                                  devUsed != null ||
                                  sub.devicesLimit != null) ...[
                                const SizedBox(height: 10),
                                LuckyMiniMetersRow(
                                  daysLeft: sub.daysLeft,
                                  isExpired: expired,
                                  devicesUsed: devUsed,
                                  devicesLimit: sub.devicesLimit,
                                ),
                              ],
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton(
                              onPressed: _busy
                                  ? null
                                  : () => _syncSubscription(sub),
                              child: const Text('Подключить'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton(
                              onPressed: _busy
                                  ? null
                                  : () => unawaited(
                                      _openStore(
                                        subscriptionId: int.tryParse(sub.id),
                                        title: sub.title,
                                        subscription: sub,
                                      ),
                                    ),
                              child: const Text('Продлить'),
                            ),
                          ),
                        ],
                      ),
                      if (int.tryParse(sub.id) != null &&
                          (sub.status ?? '').toLowerCase() != 'expired') ...[
                        const SizedBox(height: 8),
                        OutlinedButton(
                          onPressed: _busy
                              ? null
                              : () => unawaited(
                                  _openStore(
                                    subscriptionId: int.tryParse(sub.id),
                                    title: sub.title,
                                    subscription: sub,
                                    addonsOnly: true,
                                  ),
                                ),
                          child: const Text('Докупить устройства'),
                        ),
                        if ((sub.kind ?? '').toLowerCase() != 'trial' &&
                            !sub.tariffBlocked) ...[
                          const SizedBox(height: 12),
                          Divider(
                            height: 1,
                            color: cs.outlineVariant.withValues(alpha: 0.4),
                          ),
                          const SizedBox(height: 10),
                          if (sub.hasExternalActiveRenewal)
                            Row(
                              children: [
                                GlyphIcon(
                                  AppGlyphs.sync,
                                  size: 18,
                                  color: cs.primary,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Автопродление активно',
                                        style: AppTextStyle.subheadline.of(
                                          context,
                                          emphasized: true,
                                        ),
                                      ),
                                      Text(
                                        'Управляется через платёжный сервис',
                                        style: AppTextStyle.caption1
                                            .of(context)
                                            .copyWith(
                                              color: cs.onSurfaceVariant,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            )
                          else
                            Row(
                              children: [
                                GlyphIcon(
                                  AppGlyphs.sync,
                                  size: 18,
                                  color: sub.autorenewEnabled
                                      ? cs.primary
                                      : cs.onSurfaceVariant,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Автопродление',
                                        style: AppTextStyle.subheadline.of(
                                          context,
                                          emphasized: true,
                                        ),
                                      ),
                                      Text(
                                        sub.autorenewEnabled
                                            ? 'Спишется с баланса или привязанной карты'
                                            : 'Подписка не продлится автоматически',
                                        style: AppTextStyle.caption1
                                            .of(context)
                                            .copyWith(
                                              color: cs.onSurfaceVariant,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                CommonSwitch(
                                  value: sub.autorenewEnabled,
                                  onChanged:
                                      _togglingAutorenewSubs.contains(sub.id)
                                      ? null
                                      : (value) => unawaited(
                                          _toggleAutorenew(sub, value),
                                        ),
                                ),
                              ],
                            ),
                        ],
                      ],
                    ],
                  ),
                ),
            ],
          ),
        if (_referral != null) ...[
          const SizedBox(height: 16),
          _buildReferralSection(context, _referral!),
        ],
        for (final sub in _subscriptions)
          if ((_devicesBySub[sub.id] ?? const []).isNotEmpty) ...[
            const SizedBox(height: 16),
            _buildDevicesSection(sub.id, _devicesBySub[sub.id]!),
          ],
        const SizedBox(height: 16),
        generateSection(
          title: 'Промокод',
          items: [
            _SectionCard(
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _promoController,
                      decoration: const InputDecoration(
                        labelText: 'Введите промокод',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton(
                    onPressed: _busy ? null : _activatePromo,
                    child: const Text('Применить'),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        generateSection(
          title: 'Управление и оплата',
          items: [
            ListItem(
              leading: const GlyphIcon(AppGlyphs.sparkle),
              title: const Text('Акции и конкурсы'),
              subtitle: const Text('Активные розыгрыши, призы и бонусы'),
              trailing: const GlyphIcon(AppGlyphs.chevronForward),
              onTap: () => unawaited(
                BaseNavigator.push(context, const LuckyNewsView()),
              ),
            ),
            ListItem(
              leading: const GlyphIcon(AppGlyphs.bolt),
              title: const Text('Тарифы и покупка подписки'),
              subtitle: const Text('Выбор тарифа, продление и оплата в приложении'),
              trailing: const GlyphIcon(AppGlyphs.openExternal),
              onTap: () => unawaited(_openStore()),
            ),
            ValueListenableBuilder<int>(
              valueListenable: _api.supportUnreadNotifier,
              builder: (context, unread, _) {
                return ListItem(
                  leading: const GlyphIcon(AppGlyphs.support),
                  title: const Text('Поддержка и обращения'),
                  subtitle: Text(
                    unread > 0
                        ? 'Есть новые ответы ($unread) · Чат в приложении'
                        : 'Мои обращения и чат с поддержкой в приложении',
                  ),
                  trailing: const GlyphIcon(AppGlyphs.chevronForward),
                  onTap: () => unawaited(
                    BaseNavigator.push(context, const LuckySupportView()),
                  ),
                );
              },
            ),
            ListItem(
              leading: const GlyphIcon(AppGlyphs.globe),
              title: const Text('Помощь и тикеты на сайте'),
              subtitle: const Text('lucky-internet.com/cabinet/help'),
              trailing: const GlyphIcon(AppGlyphs.openExternal),
              onTap: () => unawaited(_launchExternal(luckyHelpUrl)),
            ),
            ListItem(
              leading: const GlyphIcon(AppGlyphs.globe),
              title: const Text('Веб-кабинет и пополнение баланса'),
              subtitle: const Text('lucky-internet.com/cabinet'),
              trailing: const GlyphIcon(AppGlyphs.openExternal),
              onTap: () => unawaited(_launchExternal(luckyCabinetUrl)),
            ),
            ListItem(
              leading: const GlyphIcon(AppGlyphs.send),
              title: const Text('Telegram-бот'),
              subtitle: const Text('@luckyinternetbot'),
              trailing: const GlyphIcon(AppGlyphs.openExternal),
              onTap: () => unawaited(_launchExternal(luckyBotUrl)),
            ),
            ListItem(
              leading: const GlyphIcon(AppGlyphs.info),
              title: const Text('Диагностика для поддержки'),
              subtitle: const Text(
                'Создать обращение с диагностикой устройства',
              ),
              trailing: const GlyphIcon(AppGlyphs.chevronForward),
              onTap: () =>
                  unawaited(copyDiagnosticsAndOpenSupport(context, ref)),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildDevicesSection(String subId, List<LuckyDevice> devices) {
    final expanded = _expandedDeviceSubs.contains(subId);
    const previewLimit = 3;
    final hasMore = devices.length > previewLimit;
    final visible = (!hasMore || expanded)
        ? devices
        : devices.take(previewLimit).toList();
    return generateSection(
      title: 'Устройства (${devices.length})',
      items: [
        for (final dev in visible)
          ListItem(
            leading: const GlyphIcon(AppGlyphs.devices),
            title: Text(dev.label),
            subtitle: Text(
              dev.hwid,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: IconButton(
              tooltip: 'Отвязать устройство',
              icon: const GlyphIcon(AppGlyphs.delete),
              onPressed: _busy ? null : () => _removeDevice(subId, dev),
            ),
          ),
        if (hasMore)
          ListItem(
            leading: GlyphIcon(
              expanded ? AppGlyphs.chevronUp : AppGlyphs.chevronDown,
            ),
            title: Text(
              expanded
                  ? 'Свернуть список'
                  : 'Показать все устройства (${devices.length})',
            ),
            onTap: () {
              setState(() {
                if (expanded) {
                  _expandedDeviceSubs.remove(subId);
                } else {
                  _expandedDeviceSubs.add(subId);
                }
              });
            },
          ),
      ],
    );
  }

  Widget _buildReferralSection(BuildContext context, LuckyReferralInfo info) {
    final cs = context.colorScheme;
    final earnedText = info.earned?.format() ?? '0 ₽';
    final balanceText =
        info.balance != null && info.balance!.minor > 0
        ? ' · На реф. балансе: ${info.balance!.format()}'
        : '';

    Future<void> copyLink(String value, String label) async {
      await Clipboard.setData(ClipboardData(text: value));
      if (mounted) {
        context.showNotifier('$label скопирована', level: MessageLevel.success);
      }
    }

    return generateSection(
      title: 'Пригласить друга · ${info.firstLevelPercent}%',
      items: [
        _SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  GlyphIcon(AppGlyphs.sparkle, color: cs.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Получайте ${info.firstLevelPercent}% от оплат друзей на баланс',
                      style: AppTextStyle.subheadline.of(
                        context,
                        emphasized: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Приглашено: ${info.invited} · Заработано: $earnedText$balanceText',
                style: AppTextStyle.footnote.of(context).copyWith(
                  color: cs.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      onPressed: () =>
                          unawaited(_launchExternal(info.telegramShareUrl)),
                      child: const Text('Поделиться в Telegram'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: () => unawaited(
                      copyLink(
                        info.botLink ?? info.siteLink,
                        'Реферальная ссылка',
                      ),
                    ),
                    child: const Text('Копировать'),
                  ),
                ],
              ),
              if (info.botLink != null) ...[
                const SizedBox(height: 8),
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () =>
                      unawaited(copyLink(info.siteLink, 'Ссылка на сайт')),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 6,
                      horizontal: 4,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Ссылка на сайт: ${info.siteLink.replaceFirst("https://", "")}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.caption1.of(context).copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        GlyphIcon(
                          AppGlyphs.copy,
                          size: 16,
                          color: cs.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  String _formatSubSubtitle(LuckySubscription sub) {
    final statusLabel = switch (sub.status) {
      'active' => 'Активна',
      'expiring' => 'Скоро истекает',
      'trial' => 'Триал',
      'expired' => 'Истекла',
      'limited' => 'Лимит трафика',
      'blocked' => 'Заблокирована',
      _ => sub.status,
    };
    String? expFormatted;
    if (sub.expiresAt != null) {
      final dt = DateTime.tryParse(sub.expiresAt!);
      if (dt != null) {
        final local = dt.toLocal();
        final dd = local.day.toString().padLeft(2, '0');
        final mm = local.month.toString().padLeft(2, '0');
        expFormatted = 'до $dd.$mm.${local.year}';
      } else {
        expFormatted = 'до ${sub.expiresAt}';
      }
    }
    final parts = <String>[
      if (statusLabel != null) statusLabel,
      if (sub.daysLeft != null && sub.daysLeft! > 0) '${sub.daysLeft} дн.',
      if (expFormatted != null) expFormatted,
      if (sub.devicesUsed != null && sub.devicesLimit != null)
        'устр. ${sub.devicesUsed}/${sub.devicesLimit}',
    ];
    return parts.isNotEmpty ? parts.join(' · ') : 'Готова к подключению';
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: context.colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(padding: const EdgeInsets.all(14), child: child),
    );
  }
}

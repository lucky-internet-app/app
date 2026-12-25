import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/services/lucky_api.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/views/dashboard/layout.dart';
import 'package:fl_clash/views/dashboard/style.dart';
import 'package:fl_clash/views/lucky_account.dart';
import 'package:fl_clash/views/lucky_device_limit.dart';
import 'package:fl_clash/views/lucky_news.dart';
import 'package:fl_clash/views/lucky_store.dart';
import 'package:fl_clash/views/lucky_support.dart';
import 'package:fl_clash/views/lucky_topup.dart';
import 'package:fl_clash/widgets/lucky_meters.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'card.dart';

const _lastUpdateCheckKey = 'lucky_last_update_check_ms';
const _updateCheckIntervalMs = 24 * 60 * 60 * 1000;

final ValueNotifier<Map<String, dynamic>?> _availableReleaseNotifier =
    ValueNotifier(null);
bool _snapshotBootstrapped = false;
bool _newsBootstrapped = false;
bool _updateCheckScheduled = false;
String? _dismissedReleaseTag;

class LuckyDashboardHub extends ConsumerStatefulWidget {
  const LuckyDashboardHub({super.key});

  @override
  ConsumerState<LuckyDashboardHub> createState() => _LuckyDashboardHubState();
}

class _LuckyDashboardHubState extends ConsumerState<LuckyDashboardHub> {
  bool _claimingBonus = false;
  Timer? _supportUnreadTimer;

  @override
  void initState() {
    super.initState();
    if (!_snapshotBootstrapped) {
      _snapshotBootstrapped = true;
      unawaited(
        LuckyApiClient.instance
            .refreshSnapshot(includeReferral: true)
            .then((_) => LuckyApiClient.instance.refreshAppBonus()),
      );
    }
    if (!_newsBootstrapped) {
      _newsBootstrapped = true;
      unawaited(LuckyApiClient.instance.refreshNews());
    }
    if (!_updateCheckScheduled) {
      _updateCheckScheduled = true;
      unawaited(_silentDailyUpdateCheck());
    }
    _supportUnreadTimer = Timer.periodic(
      const Duration(minutes: 2),
      (_) {
        if (!mounted) return;
        if (!ref.read(appVisibleProvider)) return;
        if (LuckyApiClient.instance.snapshotNotifier.value?.isLoggedIn !=
            true) {
          return;
        }
        unawaited(LuckyApiClient.instance.refreshSupportUnread());
      },
    );
  }

  @override
  void dispose() {
    _supportUnreadTimer?.cancel();
    super.dispose();
  }

  Future<void> _claimAppBonus(LuckySubscription sub) async {
    if (_claimingBonus) return;
    setState(() => _claimingBonus = true);
    try {
      final msg = await LuckyApiClient.instance.claimAppBonus(sub);
      if (!mounted) return;
      context.showNotifier(msg, level: MessageLevel.success);
      unawaited(ref.read(profilesActionProvider.notifier).autoUpdateProfiles());
    } catch (e) {
      if (!mounted) return;
      context.showNotifier(e.toString(), level: MessageLevel.error);
    } finally {
      if (mounted) setState(() => _claimingBonus = false);
    }
  }

  Future<void> _silentDailyUpdateCheck() async {
    try {
      await Future<void>.delayed(const Duration(seconds: 4));
      if (!mounted) return;
      final prefs = await SharedPreferences.getInstance();
      final lastMs = prefs.getInt(_lastUpdateCheckKey) ?? 0;
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      if (nowMs - lastMs < _updateCheckIntervalMs) return;
      await prefs.setInt(_lastUpdateCheckKey, nowMs);
      final release = await ref
          .read(commonActionProvider.notifier)
          .checkForUpdate();
      if (release == null) return;
      final tag = release['tag_name']?.toString();
      if (tag == null || tag.isEmpty) return;
      if (tag == ref.read(appSettingProvider).hiddenUpdate) return;
      _availableReleaseNotifier.value = release;
    } catch (_) {}
  }

  Future<void> _openSupport() async {
    await BaseNavigator.push<void>(context, const LuckySupportView());
    unawaited(LuckyApiClient.instance.refreshSupportUnread());
  }

  Future<void> _openTopup(LuckyAccountSnapshot snap) async {
    final done = await BaseNavigator.push<bool>(
      context,
      LuckyTopupView(userEmail: snap.user?.email),
    );
    if (done == true) {
      unawaited(LuckyApiClient.instance.refreshSnapshot());
    }
  }

  Future<void> _openStore(LuckyAccountSnapshot snap) async {
    final sub = snap.primarySubscription;
    final purchased = await BaseNavigator.push<bool>(
      context,
      LuckyStoreView(
        subscriptionId: sub != null ? int.tryParse(sub.id) : null,
        currentTitle: sub?.title,
        userEmail: snap.user?.email,
        currentSubscription: sub,
      ),
    );
    if (purchased == true) {
      unawaited(LuckyApiClient.instance.refreshSnapshot());
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasProfiles = ref.watch(
      profilesProvider.select((list) => list.isNotEmpty),
    );
    final subscriptionInfo = ref.watch(
      currentProfileProvider.select((profile) => profile?.subscriptionInfo),
    );
    final deviceLimitReached = ref.watch(
      currentProfileProvider.select(
        (profile) => profile?.headers.deviceLimitReached ?? false,
      ),
    );
    final isRunning = ref.watch(isStartProvider);
    final systemProxy = ref.watch(
      networkSettingProvider.select((state) => state.systemProxy),
    );
    final systemProxyAllowed = ref.watch(systemProxyAllowedProvider);
    final tunEnable = ref.watch(
      patchClashConfigProvider.select((state) => state.tun.enable),
    );
    final showNoTakeoverWarning =
        system.isDesktop && isRunning && !systemProxy && !tunEnable;

    return ValueListenableBuilder<Map<String, dynamic>?>(
      valueListenable: _availableReleaseNotifier,
      builder: (context, release, _) {
        final releaseTag = release?['tag_name']?.toString();

        return ValueListenableBuilder<LuckyAccountSnapshot?>(
          valueListenable: LuckyApiClient.instance.snapshotNotifier,
          builder: (context, snap, _) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (release != null &&
                    releaseTag != null &&
                    releaseTag != _dismissedReleaseTag) ...[
                  _UpdateBanner(
                    tag: releaseTag,
                    onUpdate: () => unawaited(
                      ref
                          .read(commonActionProvider.notifier)
                          .checkUpdateResultHandle(data: release, isUser: true),
                    ),
                    onDismiss: () {
                      setState(() {
                        _dismissedReleaseTag = releaseTag;
                      });
                    },
                  ),
                  const SizedBox(height: 10),
                ],
                if (deviceLimitReached) ...[
                  _DeviceLimitBanner(
                    isLoggedIn: snap?.isLoggedIn == true,
                    onResolve: () {
                      final sub = snap?.primarySubscription;
                      if (snap?.isLoggedIn == true && sub != null) {
                        unawaited(
                          BaseNavigator.push<bool>(
                            context,
                            LuckyDeviceLimitView(
                              subscription: sub,
                              userEmail: snap?.user?.email,
                            ),
                          ),
                        );
                      } else {
                        unawaited(
                          BaseNavigator.push(
                            context,
                            const LuckyAccountView(autoStartTelegram: true),
                          ),
                        );
                      }
                    },
                  ),
                  const SizedBox(height: 10),
                ],
                if (showNoTakeoverWarning) ...[
                  _NoTakeoverBanner(
                    canEnableSystemProxy: systemProxyAllowed,
                    onEnableSystemProxy: () {
                      ref
                          .read(networkSettingProvider.notifier)
                          .update((state) => state.copyWith(systemProxy: true));
                      context.showNotifier(
                        'Системный прокси включён',
                        level: MessageLevel.success,
                      );
                    },
                  ),
                  const SizedBox(height: 10),
                ],
                if (!hasProfiles)
                  _OnboardingCard(
                    onTelegramLogin: () => unawaited(
                      BaseNavigator.push(
                        context,
                        const LuckyAccountView(autoStartTelegram: true),
                      ),
                    ),
                    onEmailLogin: () => unawaited(
                      BaseNavigator.push(context, const LuckyAccountView()),
                    ),
                    onManualAdd: () {
                      ref.read(currentPageLabelProvider.notifier).toProfiles();
                    },
                  )
                else if (snap != null && snap.isLoggedIn)
                  _SubscriptionStatusCard(
                    snapshot: snap,
                    subscriptionInfo: subscriptionInfo,
                    isVpnRunning: isRunning,
                    onOpenAccount: () => unawaited(
                      BaseNavigator.push(context, const LuckyAccountView()),
                    ),
                    onRenew: () => unawaited(_openStore(snap)),
                    onTopup: () => unawaited(_openTopup(snap)),
                    onSupport: () => unawaited(_openSupport()),
                  )
                else
                  _SignInInviteCard(
                    onTap: () => unawaited(
                      BaseNavigator.push(context, const LuckyAccountView()),
                    ),
                  ),
                const _QuickControlsSection(),
                ValueListenableBuilder<LuckyAppBonus?>(
                  valueListenable: LuckyApiClient.instance.appBonusNotifier,
                  builder: (context, bonus, _) {
                    final sub = snap?.primarySubscription;
                    if (bonus == null || sub == null) {
                      return const SizedBox.shrink();
                    }
                    return ValueListenableBuilder<int>(
                      valueListenable:
                          LuckyApiClient.instance.connectedSecondsNotifier,
                      builder: (context, _, _) {
                        final api = LuckyApiClient.instance;
                        return Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: _AppBonusBanner(
                            bonus: bonus,
                            connectedSeconds: api.connectedSecondsFor(bonus),
                            unlocked: api.isBonusUnlocked(bonus),
                            progress: api.bonusProgress(bonus),
                            isVpnRunning: isRunning,
                            busy: _claimingBonus,
                            onClaim: () => unawaited(_claimAppBonus(sub)),
                          ),
                        );
                      },
                    );
                  },
                ),
                ValueListenableBuilder<List<LuckyNewsItem>>(
                  valueListenable: LuckyApiClient.instance.newsNotifier,
                  builder: (context, items, _) {
                    return ValueListenableBuilder<Set<String>>(
                      valueListenable:
                          LuckyApiClient.instance.dismissedBannerIdsNotifier,
                      builder: (context, dismissed, _) {
                        LuckyNewsItem? pinned;
                        for (final item in items) {
                          if (item.pinned && !dismissed.contains(item.id)) {
                            pinned = item;
                            break;
                          }
                        }
                        if (pinned == null) return const SizedBox.shrink();
                        final bannerItem = pinned;
                        return Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: _PinnedContestBanner(
                            item: bannerItem,
                            onOpen: () => unawaited(
                              BaseNavigator.push(
                                context,
                                const LuckyNewsView(),
                              ),
                            ),
                            onDismiss: () => unawaited(
                              LuckyApiClient.instance.dismissNewsBanner(
                                bannerItem.id,
                              ),
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _UpdateBanner extends StatelessWidget {
  const _UpdateBanner({
    required this.tag,
    required this.onUpdate,
    required this.onDismiss,
  });

  final String tag;
  final VoidCallback onUpdate;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: cs.primaryContainer.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cs.primary.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          GlyphIcon(AppGlyphs.cloudDownload, color: cs.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Доступно обновление $tag',
                  style: AppTextStyle.subheadline.of(context, emphasized: true),
                ),
                Text(
                  'Нажмите «Обновить» для установки',
                  style: AppTextStyle.caption1.of(context).copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: onUpdate,
            child: const Text('Обновить'),
          ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: 'Скрыть',
            icon: const GlyphIcon(AppGlyphs.close, size: 18),
            onPressed: onDismiss,
          ),
        ],
      ),
    );
  }
}

class _NoTakeoverBanner extends StatelessWidget {
  const _NoTakeoverBanner({
    required this.canEnableSystemProxy,
    required this.onEnableSystemProxy,
  });

  final bool canEnableSystemProxy;
  final VoidCallback onEnableSystemProxy;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cs.errorContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cs.error.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          GlyphIcon(AppGlyphs.warning, color: cs.error),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'VPN запущен, но трафик не перехватывается',
                  style: AppTextStyle.subheadline.of(context, emphasized: true),
                ),
                const SizedBox(height: 2),
                Text(
                  'Включите системный прокси или TUN, чтобы сайты открывались через VPN.',
                  style: AppTextStyle.caption1.of(context).copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (canEnableSystemProxy) ...[
            const SizedBox(width: 10),
            FilledButton(
              onPressed: onEnableSystemProxy,
              child: const Text('Включить'),
            ),
          ],
        ],
      ),
    );
  }
}

class _OnboardingCard extends StatelessWidget {
  const _OnboardingCard({
    required this.onTelegramLogin,
    required this.onEmailLogin,
    required this.onManualAdd,
  });

  final VoidCallback onTelegramLogin;
  final VoidCallback onEmailLogin;
  final VoidCallback onManualAdd;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: cs.primary.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Image.asset(
                  'assets/images/icon.png',
                  width: 52,
                  height: 52,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Добро пожаловать в Lucky Internet',
                      style: AppTextStyle.headline.of(
                        context,
                        emphasized: true,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Войдите — подписка подтянется сама, а новичкам доступен бесплатный триал.',
                      style: AppTextStyle.footnote.of(context).copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          FilledButton(
            onPressed: onTelegramLogin,
            child: const Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                GlyphIcon(AppGlyphs.send, size: 18),
                SizedBox(width: 8),
                Text('Войти через Telegram'),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: onEmailLogin,
                  child: const Text('По почте'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  onPressed: onManualAdd,
                  child: const Text('Добавить ссылку'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SubscriptionStatusCard extends StatelessWidget {
  const _SubscriptionStatusCard({
    required this.snapshot,
    required this.subscriptionInfo,
    required this.isVpnRunning,
    required this.onOpenAccount,
    required this.onRenew,
    required this.onTopup,
    required this.onSupport,
  });

  final LuckyAccountSnapshot snapshot;
  final SubscriptionInfo? subscriptionInfo;
  final bool isVpnRunning;
  final VoidCallback onOpenAccount;
  final VoidCallback onRenew;
  final VoidCallback onTopup;
  final VoidCallback onSupport;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final sub = snapshot.primarySubscription;
    final user = snapshot.user!;
    final statusLower = (sub?.status ?? '').toLowerCase();
    final isExpired =
        sub == null ||
        statusLower == 'expired' ||
        statusLower == 'disabled' ||
        (sub.daysLeft != null && sub.daysLeft! <= 0);
    final isExpiringSoon =
        !isExpired &&
        sub != null &&
        sub.daysLeft != null &&
        sub.daysLeft! <= 3;

    final title = sub != null ? sub.title : 'Нет активной подписки';
    final sublineParts = <String>[];
    if (user.balance != null && user.balance!.isNotEmpty) {
      sublineParts.add('Баланс: ${_formatCompactBalance(user.balance!)}');
    }
    final expiryText = formatLuckyExpiryShort(
      sub?.expiresAt,
      unixSeconds: subscriptionInfo?.expire,
    );
    if (expiryText != null && !isExpired) {
      sublineParts.add(expiryText);
    } else if (sub == null && snapshot.trial.available) {
      sublineParts.add('Доступен бесплатный триал');
    }

    final trafficStats = LuckyTrafficStats.resolve(
      subscription: sub,
      subscriptionInfo: subscriptionInfo,
    );
    final isAlert = isExpired || isExpiringSoon;
    final hasAutorenew =
        sub != null && (sub.autorenewEnabled || sub.hasExternalActiveRenewal);
    final density = DashboardDensityScope.of(context);
    final cardRadius = dashboardCardRadius(density);
    final surfaceCard = DashboardColors.of(context).card;
    final greenFg = luckySemanticGreen(context);
    final accentColor = isAlert
        ? cs.error
        : hasAutorenew
        ? greenFg
        : cs.primary;
    final pillLabel = isExpired
        ? 'Истекла'
        : isExpiringSoon
        ? 'Истекает'
        : hasAutorenew
        ? 'Автопродление'
        : 'Активна';
    final pillBg = isAlert
        ? cs.error.withValues(alpha: 0.14)
        : hasAutorenew
        ? greenFg.withValues(alpha: 0.13)
        : cs.onSurface.withValues(alpha: 0.07);
    final pillFg = isAlert
        ? cs.error
        : hasAutorenew
        ? greenFg
        : cs.onSurfaceVariant;
    final actionLabel = sub == null ? 'Купить' : 'Продлить';

    return InkWell(
      borderRadius: BorderRadius.circular(cardRadius),
      onTap: onOpenAccount,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isAlert
              ? Color.alphaBlend(
                  cs.error.withValues(alpha: 0.07),
                  surfaceCard,
                )
              : surfaceCard,
          borderRadius: BorderRadius.circular(cardRadius),
          border: Border.all(
            color: isAlert
                ? cs.error.withValues(alpha: 0.45)
                : cs.outlineVariant.withValues(alpha: 0.30),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: accentColor.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Center(
                    child: GlyphIcon(
                      isAlert ? AppGlyphs.warning : AppGlyphs.bolt,
                      color: accentColor,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyle.subheadline.of(
                                context,
                                emphasized: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: pillBg,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              pillLabel,
                              style: AppTextStyle.caption2
                                  .of(context, emphasized: true)
                                  .copyWith(color: pillFg),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        sublineParts.isNotEmpty
                            ? sublineParts.join(' · ')
                            : user.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.footnote.of(context).copyWith(
                          color: isAlert ? cs.error : cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                GlyphIcon(
                  AppGlyphs.chevronForward,
                  size: 18,
                  color: cs.onSurfaceVariant,
                ),
              ],
            ),
            if (trafficStats != null) ...[
              const SizedBox(height: 12),
              LuckyTrafficBar(stats: trafficStats),
            ],
            if (sub != null &&
                (sub.daysLeft != null ||
                    isExpired ||
                    sub.devicesUsed != null ||
                    sub.devicesLimit != null)) ...[
              const SizedBox(height: 10),
              LuckyMiniMetersRow(
                daysLeft: sub.daysLeft,
                isExpired: isExpired,
                devicesUsed: sub.devicesUsed,
                devicesLimit: sub.devicesLimit,
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: isAlert
                      ? FilledButton(
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          onPressed: onRenew,
                          child: Text(
                            actionLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        )
                      : OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          onPressed: onRenew,
                          child: Text(
                            actionLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    onPressed: onTopup,
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        GlyphIcon(AppGlyphs.add, size: 16),
                        SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            'Баланс',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: ValueListenableBuilder<int>(
                    valueListenable:
                        LuckyApiClient.instance.supportUnreadNotifier,
                    builder: (context, unread, _) {
                      return OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        onPressed: onSupport,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const GlyphIcon(AppGlyphs.support, size: 16),
                            const SizedBox(width: 4),
                            const Flexible(
                              child: Text(
                                'Помощь',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (unread > 0) ...[
                              const SizedBox(width: 4),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF18B86A),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  '$unread',
                                  style: AppTextStyle.caption2
                                      .of(context, emphasized: true)
                                      .copyWith(color: const Color(0xFF04140C)),
                                ),
                              ),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
  static String _formatCompactBalance(String raw) {
    final trimmed = raw.trim();
    final match = RegExp(r'^(-?\d+)(?:[.,](\d{1,2}))?(.*)$').firstMatch(trimmed);
    if (match == null) return trimmed;
    final whole = match.group(1)!;
    final frac = match.group(2);
    final tail = match.group(3) ?? '';
    final neg = whole.startsWith('-');
    final digits = neg ? whole.substring(1) : whole;
    final buf = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) {
        buf.write('\u00A0');
      }
      buf.write(digits[i]);
    }
    final hasFrac = frac != null && frac != '00' && frac != '0';
    return '${neg ? '-' : ''}$buf${hasFrac ? '.$frac' : ''}$tail';
  }
}

class _DeviceLimitBanner extends StatelessWidget {
  const _DeviceLimitBanner({
    required this.isLoggedIn,
    required this.onResolve,
  });

  final bool isLoggedIn;
  final VoidCallback onResolve;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final amber = luckySemanticAmber(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: amber.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: amber.withValues(alpha: 0.45),
        ),
      ),
      child: Row(
        children: [
          GlyphIcon(AppGlyphs.warning, color: amber),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Достигнут лимит устройств',
                  style: AppTextStyle.subheadline.of(context, emphasized: true),
                ),
                const SizedBox(height: 2),
                Text(
                  isLoggedIn
                      ? 'Удалите старое устройство или докупите слот — это работает без VPN'
                      : 'Войдите в кабинет и удалите старое устройство — вход работает без VPN',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.caption1.of(context).copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          FilledButton(
            onPressed: onResolve,
            child: Text(isLoggedIn ? 'Заменить' : 'Войти'),
          ),
        ],
      ),
    );
  }
}

class _AppBonusBanner extends StatelessWidget {
  const _AppBonusBanner({
    required this.bonus,
    required this.connectedSeconds,
    required this.unlocked,
    required this.progress,
    required this.isVpnRunning,
    required this.busy,
    required this.onClaim,
  });

  final LuckyAppBonus bonus;
  final int connectedSeconds;
  final bool unlocked;
  final double progress;
  final bool isVpnRunning;
  final bool busy;
  final VoidCallback onClaim;

  String _formatMins(int totalMinutes) {
    if (totalMinutes >= 60) {
      final h = totalMinutes ~/ 60;
      final m = totalMinutes % 60;
      return m == 0 ? '$h ч' : '$h ч $m мин';
    }
    return '$totalMinutes мин';
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final currentMins = (connectedSeconds ~/ 60)
        .clamp(
          0,
          bonus.minConnectedMinutes > 0 ? bonus.minConnectedMinutes : 999999,
        )
        .toInt();
    final leftMins = bonus.requiredSeconds > connectedSeconds
        ? ((bonus.requiredSeconds - connectedSeconds) / 60).ceil()
        : 0;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: unlocked
            ? cs.primaryContainer.withValues(alpha: 0.35)
            : cs.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: unlocked
              ? cs.primary.withValues(alpha: 0.55)
              : cs.outlineVariant.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              GlyphIcon(
                AppGlyphs.sparkle,
                color: unlocked ? cs.primary : cs.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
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
                          : (isVpnRunning
                              ? 'Идёт подсчёт с VPN · осталось ~$leftMins мин'
                              : 'Включите VPN в приложении, чтобы открыть подарок'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.caption1.of(context).copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              if (unlocked)
                FilledButton(
                  onPressed: busy ? null : onClaim,
                  child: Text(busy ? '…' : 'Забрать'),
                )
              else
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '${_formatMins(currentMins)} / ${_formatMins(bonus.minConnectedMinutes)}',
                    style: AppTextStyle.caption1
                        .of(context, emphasized: true)
                        .copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
            ],
          ),
          if (!unlocked && bonus.minConnectedMinutes > 0) ...[
            const SizedBox(height: 10),
            LuckyGradientBar(
              value: progress,
              colors: const [Color(0xFF18B86A), Color(0xFF22D3EE)],
              height: 6,
            ),
          ],
        ],
      ),
    );
  }
}

class _PinnedContestBanner extends StatelessWidget {
  const _PinnedContestBanner({
    required this.item,
    required this.onOpen,
    required this.onDismiss,
  });

  final LuckyNewsItem item;
  final VoidCallback onOpen;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final prefix = item.badge != null ? '${item.badge} · ' : '';
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onOpen,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: cs.primaryContainer.withValues(alpha: 0.28),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: cs.primary.withValues(alpha: 0.45)),
        ),
        child: Row(
          children: [
            GlyphIcon(AppGlyphs.sparkle, color: cs.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$prefix${item.title}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.subheadline.of(
                      context,
                      emphasized: true,
                    ),
                  ),
                  Text(
                    item.body,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.caption1.of(context).copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            TextButton(onPressed: onOpen, child: const Text('Открыть')),
            IconButton(
              tooltip: 'Скрыть',
              icon: const GlyphIcon(AppGlyphs.close, size: 18),
              onPressed: onDismiss,
            ),
          ],
        ),
      ),
    );
  }
}

class _QuickControlsSection extends ConsumerStatefulWidget {
  const _QuickControlsSection();

  @override
  ConsumerState<_QuickControlsSection> createState() =>
      _QuickControlsSectionState();
}

class _QuickControlsSectionState extends ConsumerState<_QuickControlsSection> {
  bool _pickingBest = false;

  static bool _isCandidateNode(Proxy proxy, Set<String> groupNames) {
    final name = proxy.name.trim();
    if (name.isEmpty) return false;
    final upper = name.toUpperCase();
    if (upper == 'DIRECT' ||
        upper == 'REJECT' ||
        upper == 'PASS' ||
        upper == 'COMPATIBLE') {
      return false;
    }
    if (groupNames.contains(name)) return false;
    final lower = name.toLowerCase();
    if (lower.contains('🇷🇺') ||
        lower.contains('автовыбор') ||
        lower.contains('fastest') ||
        lower.contains('first available') ||
        lower.contains('продлен') ||
        lower.startsWith('test')) {
      return false;
    }
    return true;
  }

  Future<void> _pickBestServer(Group mainGroup, Set<String> groupNames) async {
    if (_pickingBest) return;
    final candidates = [
      for (final p in mainGroup.all)
        if (_isCandidateNode(p, groupNames)) p,
    ];
    if (candidates.isEmpty) return;

    setState(() => _pickingBest = true);
    try {
      final testUrl = mainGroup.testUrl.takeFirstValid([
        ref.read(appSettingProvider).testUrl,
      ]);
      await ref
          .read(proxiesActionProvider.notifier)
          .delayTest(candidates, testUrl);
      if (!mounted) return;
      final delays = ref.read(delayDataSourceProvider)[testUrl] ?? const {};
      Proxy? best;
      int? bestDelay;
      for (final candidate in candidates) {
        final d = delays[candidate.name];
        if (d != null && d > 0 && (bestDelay == null || d < bestDelay)) {
          best = candidate;
          bestDelay = d;
        }
      }
      if (best != null && bestDelay != null) {
        ref
            .read(proxiesActionProvider.notifier)
            .changeProxyDebounce(mainGroup.name, best.name);
        context.showNotifier(
          'Лучший сервер: ${best.name} ($bestDelay мс)',
          level: MessageLevel.success,
        );
      } else {
        context.showNotifier(
          'Не удалось замерить пинг серверов — проверьте интернет',
          level: MessageLevel.warning,
        );
      }
    } finally {
      if (mounted) setState(() => _pickingBest = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final visibleGroups = ref.watch(currentGroupsStateProvider).value;
    final allGroups = ref.watch(groupsProvider);
    final groupNames = {for (final g in allGroups) g.name};

    Group? adGroup;
    Group? mainGroup;
    for (final g in visibleGroups) {
      if (g.type != GroupType.Selector) continue;
      final lower = g.name.toLowerCase();
      if (adGroup == null &&
          (lower.contains('реклам') || lower.contains('adblock'))) {
        final names = {for (final p in g.all) p.name.toUpperCase()};
        if (names.contains('REJECT') && names.contains('DIRECT')) {
          adGroup = g;
          continue;
        }
      }
      mainGroup ??= g;
    }

    final hasBestCandidates =
        mainGroup != null &&
        mainGroup.all.where((p) => _isCandidateNode(p, groupNames)).length >= 2;
    if (adGroup == null && !hasBestCandidates) {
      return const SizedBox.shrink();
    }

    final cs = context.colorScheme;
    const brandGreen = Color(0xFF18B86A);

    Widget? adCard;
    if (adGroup != null) {
      final adGroupName = adGroup.name;
      final picked = ref.watch(selectedProxyNameProvider(adGroupName));
      final current = (picked != null && picked.isNotEmpty)
          ? picked
          : (adGroup.now ?? '');
      final isBlocking = current.toUpperCase() == 'REJECT';

      void toggleAd() {
        final target = isBlocking ? 'DIRECT' : 'REJECT';
        ref
            .read(proxiesActionProvider.notifier)
            .changeProxyDebounce(adGroupName, target);
        context.showNotifier(
          isBlocking
              ? 'Блокировка рекламы выключена'
              : 'Блокировка рекламы включена',
          level: MessageLevel.info,
        );
      }

      adCard = InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: toggleAd,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: isBlocking
                ? brandGreen.withValues(alpha: 0.12)
                : cs.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isBlocking
                  ? brandGreen.withValues(alpha: 0.42)
                  : cs.outlineVariant.withValues(alpha: 0.35),
            ),
          ),
          child: Row(
            children: [
              Text('🚫', style: AppTextStyle.subheadline.of(context)),
              const SizedBox(width: 6),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Реклама',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.footnote.of(
                        context,
                        emphasized: true,
                      ),
                    ),
                    Text(
                      isBlocking ? 'Блокируется' : 'Выкл.',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.caption2.of(context).copyWith(
                        color: isBlocking
                            ? luckySemanticGreen(context)
                            : cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Transform.scale(
                scale: 0.85,
                alignment: Alignment.centerRight,
                child: Switch(value: isBlocking, onChanged: (_) => toggleAd()),
              ),
            ],
          ),
        ),
      );
    }

    Widget? bestCard;
    if (hasBestCandidates) {
      final targetGroup = mainGroup;
      bestCard = InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: _pickingBest
            ? null
            : () => unawaited(_pickBestServer(targetGroup, groupNames)),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: _pickingBest
                  ? cs.primary.withValues(alpha: 0.5)
                  : cs.outlineVariant.withValues(alpha: 0.35),
            ),
          ),
          child: Row(
            children: [
              if (_pickingBest)
                const CommonCircleLoading(size: 18)
              else
                Text('🚀', style: AppTextStyle.subheadline.of(context)),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _pickingBest ? 'Замер пинга…' : 'Лучший сервер',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.footnote.of(
                        context,
                        emphasized: true,
                      ),
                    ),
                    Text(
                      _pickingBest ? 'Ищем быстрый' : 'Автоподбор в 1 тап',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.caption2
                          .of(context)
                          .copyWith(color: cs.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: (adCard != null && bestCard != null)
          ? Row(
              children: [
                Expanded(child: adCard),
                const SizedBox(width: 8),
                Expanded(child: bestCard),
              ],
            )
          : (adCard ?? bestCard!),
    );
  }
}

class _SignInInviteCard extends StatelessWidget {
  const _SignInInviteCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.35)),
        ),
        child: Row(
          children: [
            GlyphIcon(AppGlyphs.account, color: cs.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Войдите в личный кабинет',
                    style: AppTextStyle.subheadline.of(
                      context,
                      emphasized: true,
                    ),
                  ),
                  Text(
                    'Продление в приложении, устройства и 25% за друзей',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.caption1.of(context).copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            GlyphIcon(
              AppGlyphs.chevronForward,
              size: 18,
              color: cs.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

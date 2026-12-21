import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/services/lucky_api.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/views/lucky_account.dart';
import 'package:fl_clash/views/lucky_news.dart';
import 'package:fl_clash/views/lucky_store.dart';
import 'package:fl_clash/views/lucky_support.dart';
import 'package:fl_clash/views/lucky_topup.dart';
import 'package:fl_clash/widgets/lucky_meters.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
                const _QuickAdBlockRow(),
                ValueListenableBuilder<LuckyAppBonus?>(
                  valueListenable: LuckyApiClient.instance.appBonusNotifier,
                  builder: (context, bonus, _) {
                    final sub = snap?.primarySubscription;
                    if (bonus == null || sub == null) {
                      return const SizedBox.shrink();
                    }
                    return Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: _AppBonusBanner(
                        bonus: bonus,
                        busy: _claimingBonus,
                        onClaim: () => unawaited(_claimAppBonus(sub)),
                      ),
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
      sublineParts.add('Баланс: ${user.balance}');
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
    final brandGreen = const Color(0xFF18B86A);
    final accentColor = isAlert
        ? cs.error
        : isVpnRunning
        ? brandGreen
        : cs.primary;
    final pillLabel = isExpired
        ? 'Истекла'
        : isExpiringSoon
        ? 'Истекает'
        : isVpnRunning
        ? 'Подключён'
        : 'Активна';
    final pillBg = isAlert
        ? cs.error.withValues(alpha: 0.18)
        : isVpnRunning
        ? brandGreen.withValues(alpha: 0.20)
        : cs.onSurface.withValues(alpha: 0.08);
    final pillFg = isAlert
        ? cs.error
        : isVpnRunning
        ? const Color(0xFF34D399)
        : cs.onSurfaceVariant;
    final actionLabel = sub == null ? 'Купить' : 'Продлить';

    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: onOpenAccount,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 280),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHigh,
          gradient: (!isAlert && isVpnRunning)
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    brandGreen.withValues(alpha: 0.13),
                    cs.surfaceContainerHigh,
                  ],
                  stops: const [0.0, 0.6],
                )
              : null,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isAlert
                ? cs.error.withValues(alpha: 0.55)
                : isVpnRunning
                ? brandGreen.withValues(alpha: 0.45)
                : cs.outlineVariant.withValues(alpha: 0.4),
          ),
          boxShadow: [
            if (isAlert)
              BoxShadow(
                color: cs.error.withValues(alpha: 0.16),
                blurRadius: 18,
                offset: const Offset(0, 6),
              )
            else if (isVpnRunning)
              BoxShadow(
                color: brandGreen.withValues(alpha: 0.18),
                blurRadius: 20,
                offset: const Offset(0, 6),
              ),
          ],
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
}

class _AppBonusBanner extends StatelessWidget {
  const _AppBonusBanner({
    required this.bonus,
    required this.busy,
    required this.onClaim,
  });

  final LuckyAppBonus bonus;
  final bool busy;
  final VoidCallback onClaim;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: cs.primaryContainer.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cs.primary.withValues(alpha: 0.55)),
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
                  bonus.title,
                  style: AppTextStyle.subheadline.of(context, emphasized: true),
                ),
                const SizedBox(height: 2),
                Text(
                  bonus.subtitle,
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
            onPressed: busy ? null : onClaim,
            child: Text(busy ? '…' : 'Забрать'),
          ),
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

class _QuickAdBlockRow extends ConsumerWidget {
  const _QuickAdBlockRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final groups = ref.watch(currentGroupsStateProvider).value;
    Group? adGroup;
    for (final g in groups) {
      if (g.type != GroupType.Selector) continue;
      final lower = g.name.toLowerCase();
      if (lower.contains('реклам') || lower.contains('adblock')) {
        final names = {for (final p in g.all) p.name.toUpperCase()};
        if (names.contains('REJECT') && names.contains('DIRECT')) {
          adGroup = g;
          break;
        }
      }
    }
    if (adGroup == null) return const SizedBox.shrink();

    final groupName = adGroup.name;
    final picked = ref.watch(selectedProxyNameProvider(groupName));
    final current = (picked != null && picked.isNotEmpty)
        ? picked
        : (adGroup.now ?? '');
    final isBlocking = current.toUpperCase() == 'REJECT';
    final cs = context.colorScheme;
    const brandGreen = Color(0xFF18B86A);

    void toggle() {
      final target = isBlocking ? 'DIRECT' : 'REJECT';
      ref
          .read(proxiesActionProvider.notifier)
          .changeProxyDebounce(groupName, target);
      context.showNotifier(
        isBlocking
            ? 'Блокировка рекламы выключена'
            : 'Блокировка рекламы включена',
        level: MessageLevel.info,
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: toggle,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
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
              Text(
                '🚫',
                style: AppTextStyle.headline.of(context),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Блокировка рекламы',
                      style: AppTextStyle.subheadline.of(
                        context,
                        emphasized: true,
                      ),
                    ),
                    Text(
                      isBlocking
                          ? 'Включена · режет баннеры и трекеры'
                          : 'Выключена · нажмите, чтобы включить',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.caption1.of(context).copyWith(
                        color: isBlocking
                            ? const Color(0xFF34D399)
                            : cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Switch(
                value: isBlocking,
                onChanged: (_) => toggle(),
              ),
            ],
          ),
        ),
      ),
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

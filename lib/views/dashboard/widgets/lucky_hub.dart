import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/services/lucky_api.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/views/lucky_account.dart';
import 'package:fl_clash/views/lucky_news.dart';
import 'package:fl_clash/views/lucky_store.dart';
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
                    onOpenAccount: () => unawaited(
                      BaseNavigator.push(context, const LuckyAccountView()),
                    ),
                    onRenew: () => unawaited(_openStore(snap)),
                  )
                else
                  _SignInInviteCard(
                    onTap: () => unawaited(
                      BaseNavigator.push(context, const LuckyAccountView()),
                    ),
                  ),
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
    required this.onOpenAccount,
    required this.onRenew,
  });

  final LuckyAccountSnapshot snapshot;
  final VoidCallback onOpenAccount;
  final VoidCallback onRenew;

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
    final parts = <String>[];
    if (sub != null) {
      if (isExpired) {
        parts.add('Истекла');
      } else if (sub.daysLeft != null) {
        parts.add('Осталось ${sub.daysLeft} дн.');
      } else {
        parts.add('Активна');
      }
    } else if (snapshot.trial.available) {
      parts.add('Доступен бесплатный триал');
    }
    if (user.balance != null && user.balance!.isNotEmpty) {
      parts.add('Баланс: ${user.balance}');
    }

    final accentColor = (isExpired || isExpiringSoon) ? cs.error : cs.primary;
    final actionLabel = sub == null ? 'Купить' : 'Продлить';

    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: onOpenAccount,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: (isExpired || isExpiringSoon)
                ? cs.error.withValues(alpha: 0.55)
                : cs.outlineVariant.withValues(alpha: 0.4),
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: accentColor.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Center(
                child: GlyphIcon(
                  (isExpired || isExpiringSoon)
                      ? AppGlyphs.warning
                      : AppGlyphs.bolt,
                  color: accentColor,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.subheadline.of(
                      context,
                      emphasized: true,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    parts.isNotEmpty ? parts.join(' · ') : user.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.footnote.of(context).copyWith(
                      color: (isExpired || isExpiringSoon)
                          ? cs.error
                          : cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (isExpired || isExpiringSoon)
              FilledButton(onPressed: onRenew, child: Text(actionLabel))
            else
              OutlinedButton(onPressed: onRenew, child: Text(actionLabel)),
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

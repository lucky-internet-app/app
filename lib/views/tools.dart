import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/services/lucky_api.dart';
import 'package:fl_clash/services/lucky_diagnostics.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/views/about.dart';
import 'package:fl_clash/views/access.dart';
import 'package:fl_clash/views/backup_and_restore.dart';
import 'package:fl_clash/views/config/general.dart';
import 'package:fl_clash/views/hotkey.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import 'config/advanced.dart';
import 'config/custom_resources.dart';
import 'developer.dart';
import 'disclaimer.dart';
import 'lucky_account.dart';
import 'lucky_news.dart';
import 'lucky_payments.dart';
import 'lucky_store.dart';
import 'lucky_support.dart';
import 'lucky_topup.dart';
import 'theme.dart';

class ToolsView extends ConsumerStatefulWidget {
  const ToolsView({super.key});

  @override
  ConsumerState<ToolsView> createState() => _ToolViewState();
}

class _ToolViewState extends ConsumerState<ToolsView> {
  Widget _getOtherList({required bool simple}) {
    return generateSection(
      title: context.appLocalizations.other,
      items: [
        const _InfoItem(),
        if (!simple) const _DisclaimerItem(),
      ],
    );
  }

  Widget _getQuickStartupSection() {
    return generateSection(
      title: 'Автозапуск и подключение',
      items: [
        if (system.isDesktop) ...const [
          _QuickAutoLaunchItem(),
          _QuickSilentLaunchItem(),
        ],
        const _QuickAutoRunItem(),
      ],
    );
  }

  Widget _getSettingList({required bool simple}) {
    final appLocalizations = context.appLocalizations;
    return generateSection(
      title: appLocalizations.settings,
      items: [
        const _LocaleItem(),
        const _ThemeItem(),
        const _GeneralItem(),
        if (system.isAndroid && !simple) const _AccessItem(),
        if (!simple) const _AdvancedToolsEntryItem(),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final simple = ref.watch(simpleModeProvider);
    final items = [
      generateSection(
        title: 'Lucky Internet',
        items: const [
          _LuckyAccountItem(),
          _LuckyStoreItem(),
          _LuckyTopupItem(),
          _LuckyPaymentsItem(),
          _LuckyReferralItem(),
          _LuckyNewsItem(),
          _LuckySupportItem(),
          _LuckyDiagnosticsItem(),
        ],
      ),
      _getQuickStartupSection(),
      _getSettingList(simple: simple),
      _getOtherList(simple: simple),
    ];
    return CommonScaffold(
      title: context.appLocalizations.tools,
      body: Builder(
        builder: (context) => ListView.builder(
          key: toolsStoreKey,
          itemCount: items.length,
          itemBuilder: (_, index) => items[index],
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: context.sectionsTopPadding,
            bottom: 20 + context.bottomInset,
          ),
        ),
      ),
    );
  }
}

class _AdvancedToolsEntryItem extends StatelessWidget {
  const _AdvancedToolsEntryItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.wrench),
      title: const Text('Для продвинутых'),
      subtitle: const Text(
        'Логи, DNS, бэкапы, горячие клавиши и расширенный конфиг',
      ),
      widget: const _AdvancedToolsView(),
    );
  }
}

class _AdvancedToolsView extends ConsumerWidget {
  const _AdvancedToolsView();

  Widget _buildNavigationMenuItem(
    BuildContext context,
    NavigationItem navigationItem,
  ) {
    return ListItem.open(
      leading: GlyphIcon(navigationItem.glyph),
      title: Text(navigationItem.label.label),
      widget: navigationItem.builder(context),
      forceFull: navigationItem.modes.contains(NavigationItemMode.moreFull),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final developerMode = ref.watch(
      appSettingProvider.select((state) => state.developerMode),
    );
    final state = ref.watch(moreToolsSelectorStateProvider);
    final controller = ref.watch(
      patchClashConfigProvider.select((s) => s.externalController),
    );
    final sections = <Widget>[
      if (state.navigationItems.isNotEmpty)
        generateSection(
          title: 'Инструменты ядра',
          items: [
            for (final item in state.navigationItems) ...[
              _buildNavigationMenuItem(context, item),
              if (item.label == PageLabel.resources && controller.isNotEmpty)
                const _DashboardItem(),
            ],
          ],
        ),
      generateSection(
        title: 'Расширенные настройки',
        items: [
          const _BackupItem(),
          if (system.isDesktop) const _HotkeyItem(),
          const _AdvancedConfigItem(),
          const _CustomResourcesItem(),
          if (developerMode) const _DeveloperItem(),
        ],
        footer: [
          appLocalizations.advancedConfigDesc,
          appLocalizations.customProfileResourcesDesc,
        ].join('\n'),
      ),
    ];
    return CommonScaffold(
      title: 'Для продвинутых',
      body: ListView.builder(
        itemCount: sections.length,
        itemBuilder: (_, index) => sections[index],
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: context.sectionsTopPadding,
          bottom: 20 + context.bottomInset,
        ),
      ),
    );
  }
}

class _DashboardItem extends ConsumerWidget {
  const _DashboardItem();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (controller, secret) = ref.watch(
      patchClashConfigProvider.select(
        (state) => (state.externalController, state.secret),
      ),
    );
    final url = zashboardUrl(controller, secret: secret);
    return ListItem(
      leading: const GlyphIcon(AppGlyphs.zashboard),
      title: const Text('Zashboard'),
      subtitle: Text(controller),
      trailing: const GlyphIcon(AppGlyphs.link),
      onTap: () => unawaited(launchUrl(Uri.parse(url))),
    );
  }
}

class _LocaleItem extends ConsumerWidget {
  const _LocaleItem();

  String _getLocaleString(BuildContext context, Locale? locale) {
    if (locale == null) return context.appLocalizations.defaultText;
    return locale.label;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locale = ref.watch(
      appSettingProvider.select((state) => state.locale),
    );
    final currentLocale = getLocaleForString(locale);
    // The pick lands once the menu has flown back, when this row may be gone.
    final settings = ref.read(appSettingProvider.notifier);
    return ListItem<Locale?>.options(
      leading: const GlyphIcon(AppGlyphs.language),
      title: Text(context.appLocalizations.language),
      options: [null, ...AppLocalizations.delegate.supportedLocales],
      onChanged: (Locale? locale) {
        settings.update((state) => state.copyWith(locale: locale?.toString()));
      },
      textBuilder: (locale) => _getLocaleString(context, locale),
      value: currentLocale,
    );
  }
}

class _ThemeItem extends StatelessWidget {
  const _ThemeItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.paintbrush),
      title: Text(context.appLocalizations.theme),
      widget: const ThemeView(),
    );
  }
}

class _BackupItem extends StatelessWidget {
  const _BackupItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.cloudSync),
      title: Text(context.appLocalizations.backupAndRestore),
      widget: const BackupAndRestore(),
    );
  }
}

class _HotkeyItem extends StatelessWidget {
  const _HotkeyItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.keyboard),
      title: Text(context.appLocalizations.hotkeyManagement),
      widget: const HotKeyView(),
    );
  }
}

class _AccessItem extends StatelessWidget {
  const _AccessItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.appsList),
      title: Text(context.appLocalizations.accessControl),
      subtitle: const Text('Исключить банки, Госуслуги и MAX из VPN'),
      widget: const AccessView(),
    );
  }
}

class _GeneralItem extends StatelessWidget {
  const _GeneralItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.settings),
      title: Text(context.appLocalizations.general),
      widget: const GeneralView(),
    );
  }
}

class _AdvancedConfigItem extends StatelessWidget {
  const _AdvancedConfigItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.wrench),
      title: Text(context.appLocalizations.advancedConfig),
      widget: const AdvancedConfigView(),
    );
  }
}

class _CustomResourcesItem extends StatelessWidget {
  const _CustomResourcesItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.customize),
      title: Text(context.appLocalizations.customProfileResources),
      widget: const CustomResourcesView(),
    );
  }
}

class _DisclaimerItem extends StatelessWidget {
  const _DisclaimerItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.gavel),
      title: Text(context.appLocalizations.disclaimer),
      widget: const DisclaimerView(),
    );
  }
}

class _InfoItem extends StatelessWidget {
  const _InfoItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.info),
      title: Text(context.appLocalizations.about),
      widget: const AboutView(),
    );
  }
}

class _DeveloperItem extends StatelessWidget {
  const _DeveloperItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.cpu),
      title: Text(context.appLocalizations.developerMode),
      widget: const DeveloperView(),
    );
  }
}

class _LuckyAccountItem extends StatelessWidget {
  const _LuckyAccountItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.account),
      title: const Text('Личный кабинет'),
      subtitle: const Text('Вход, подписки, устройства и рефералка 25%'),
      widget: const LuckyAccountView(),
    );
  }
}

class _LuckyStoreItem extends ConsumerWidget {
  const _LuckyStoreItem();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListItem(
      leading: const GlyphIcon(AppGlyphs.bolt),
      title: const Text('Тарифы и продление'),
      subtitle: const Text('Покупка и продление подписки в приложении'),
      trailing: const GlyphIcon(AppGlyphs.chevronForward),
      onTap: () {
        final snap = LuckyApiClient.instance.snapshotNotifier.value;
        if (snap != null && snap.isLoggedIn) {
          final sub = snap.primarySubscription;
          unawaited(
            BaseNavigator.push(
              context,
              LuckyStoreView(
                subscriptionId: sub != null ? int.tryParse(sub.id) : null,
                currentTitle: sub?.title,
                userEmail: snap.user?.email,
                currentSubscription: sub,
              ),
            ),
          );
        } else {
          unawaited(BaseNavigator.push(context, const LuckyAccountView()));
        }
      },
    );
  }
}

class _LuckyReferralItem extends StatelessWidget {
  const _LuckyReferralItem();

  @override
  Widget build(BuildContext context) {
    final api = LuckyApiClient.instance;
    return ValueListenableBuilder<LuckyAccountSnapshot?>(
      valueListenable: api.snapshotNotifier,
      builder: (context, snap, _) {
        final refInfo = snap?.referral;
        final percent = refInfo?.firstLevelPercent ?? 25;
        final subtitle = refInfo != null
            ? 'Приглашено: ${refInfo.invited} · Заработано: ${refInfo.earned?.format() ?? '0 ₽'}'
            : 'Получайте $percent% с оплат друзей на баланс';
        return ListItem(
          leading: const GlyphIcon(AppGlyphs.sparkle),
          title: Text('Пригласить друга · $percent%'),
          subtitle: Text(subtitle),
          trailing: refInfo != null
              ? IconButton(
                  tooltip: 'Скопировать реферальную ссылку',
                  icon: const GlyphIcon(AppGlyphs.copy),
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(text: refInfo.botLink ?? refInfo.siteLink),
                    );
                    if (context.mounted) {
                      context.showNotifier(
                        'Реферальная ссылка скопирована',
                        level: MessageLevel.success,
                      );
                    }
                  },
                )
              : const GlyphIcon(AppGlyphs.chevronForward),
          onTap: () => unawaited(
            BaseNavigator.push(context, const LuckyAccountView()),
          ),
        );
      },
    );
  }
}

class _LuckyNewsItem extends StatelessWidget {
  const _LuckyNewsItem();

  @override
  Widget build(BuildContext context) {
    final api = LuckyApiClient.instance;
    return ValueListenableBuilder<List<LuckyNewsItem>>(
      valueListenable: api.newsNotifier,
      builder: (context, items, _) {
        return ValueListenableBuilder<Set<String>>(
          valueListenable: api.seenNewsIdsNotifier,
          builder: (context, _, _) {
            final unread = api.unreadNewsCount;
            final subtitle = unread > 0
                ? 'Активные розыгрыши и акции · Новых: $unread'
                : 'Активные розыгрыши, призы и новости';
            return ListItem.open(
              leading: const GlyphIcon(AppGlyphs.sparkle),
              title: const Text('Акции и конкурсы'),
              subtitle: Text(subtitle),
              widget: const LuckyNewsView(),
            );
          },
        );
      },
    );
  }
}

class _LuckyTopupItem extends StatelessWidget {
  const _LuckyTopupItem();

  @override
  Widget build(BuildContext context) {
    final api = LuckyApiClient.instance;
    return ValueListenableBuilder<LuckyAccountSnapshot?>(
      valueListenable: api.snapshotNotifier,
      builder: (context, snap, _) {
        final loggedIn = snap?.isLoggedIn == true;
        final balance = snap?.user?.balance;
        final subtitle = !loggedIn
            ? 'Войдите, чтобы пополнить счёт в приложении'
            : (balance != null && balance.isNotEmpty)
            ? 'Текущий баланс: $balance'
            : 'Пополнение баланса в приложении';
        return ListItem(
          leading: const GlyphIcon(AppGlyphs.add),
          title: const Text('Пополнить баланс'),
          subtitle: Text(subtitle),
          trailing: const GlyphIcon(AppGlyphs.chevronForward),
          onTap: () {
            if (loggedIn) {
              unawaited(
                BaseNavigator.push<bool>(
                  context,
                  LuckyTopupView(userEmail: snap?.user?.email),
                ).then((done) {
                  if (done == true) {
                    unawaited(api.refreshSnapshot());
                  }
                }),
              );
            } else {
              unawaited(
                BaseNavigator.push(context, const LuckyAccountView()),
              );
            }
          },
        );
      },
    );
  }
}

class _LuckySupportItem extends StatelessWidget {
  const _LuckySupportItem();

  @override
  Widget build(BuildContext context) {
    final api = LuckyApiClient.instance;
    return ValueListenableBuilder<LuckyAccountSnapshot?>(
      valueListenable: api.snapshotNotifier,
      builder: (context, snap, _) {
        final loggedIn = snap?.isLoggedIn == true;
        return ValueListenableBuilder<int>(
          valueListenable: api.supportUnreadNotifier,
          builder: (context, unread, _) {
            final subtitle = !loggedIn
                ? 'lucky-internet.com/cabinet/help'
                : unread > 0
                ? 'Новых ответов: $unread · Открыть обращения'
                : 'Мои обращения и чат с поддержкой';
            return ListItem(
              leading: const GlyphIcon(AppGlyphs.support),
              title: const Text('Поддержка и обращения'),
              subtitle: Text(subtitle),
              trailing: GlyphIcon(
                loggedIn ? AppGlyphs.chevronForward : AppGlyphs.openExternal,
              ),
              onTap: () {
                if (loggedIn) {
                  unawaited(
                    BaseNavigator.push(context, const LuckySupportView()),
                  );
                } else {
                  unawaited(
                    launchUrl(
                      Uri.parse(luckyHelpUrl),
                      mode: LaunchMode.externalApplication,
                    ),
                  );
                }
              },
            );
          },
        );
      },
    );
  }
}

class _LuckyDiagnosticsItem extends ConsumerWidget {
  const _LuckyDiagnosticsItem();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListItem(
      leading: const GlyphIcon(AppGlyphs.info),
      title: const Text('Диагностика для поддержки'),
      subtitle: const Text('Создать обращение с данными устройства и сети'),
      trailing: const GlyphIcon(AppGlyphs.chevronForward),
      onTap: () => unawaited(copyDiagnosticsAndOpenSupport(context, ref)),
    );
  }
}

class _LuckyPaymentsItem extends StatelessWidget {
  const _LuckyPaymentsItem();

  @override
  Widget build(BuildContext context) {
    final api = LuckyApiClient.instance;
    return ValueListenableBuilder<LuckyAccountSnapshot?>(
      valueListenable: api.snapshotNotifier,
      builder: (context, snap, _) {
        final loggedIn = snap?.isLoggedIn == true;
        return ListItem(
          leading: const GlyphIcon(AppGlyphs.clock),
          title: const Text('Оплаты и карты'),
          subtitle: Text(
            loggedIn
                ? 'История платежей и привязанные способы оплаты'
                : 'Войдите, чтобы посмотреть историю оплат и карты',
          ),
          trailing: const GlyphIcon(AppGlyphs.chevronForward),
          onTap: () {
            if (loggedIn) {
              unawaited(
                BaseNavigator.push(context, const LuckyPaymentsView()),
              );
            } else {
              unawaited(
                BaseNavigator.push(context, const LuckyAccountView()),
              );
            }
          },
        );
      },
    );
  }
}

class _QuickAutoLaunchItem extends ConsumerWidget {
  const _QuickAutoLaunchItem();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref.watch(
      appSettingProvider.select((state) => state.autoLaunch),
    );
    return ListItem.toggle(
      leading: const GlyphIcon(AppGlyphs.bolt),
      title: const Text('Запускать при старте системы'),
      subtitle: const Text('Автоматически открывать Lucky Internet после входа'),
      value: enabled,
      onChanged: (value) {
        ref
            .read(appSettingProvider.notifier)
            .update((state) => state.copyWith(autoLaunch: value));
      },
    );
  }
}

class _QuickSilentLaunchItem extends ConsumerWidget {
  const _QuickSilentLaunchItem();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref.watch(
      appSettingProvider.select((state) => state.silentLaunch),
    );
    return ListItem.toggle(
      leading: const GlyphIcon(AppGlyphs.eyeOff),
      title: const Text('Запускать свёрнутым в трей'),
      subtitle: const Text('Не показывать окно приложения при автозапуске'),
      value: enabled,
      onChanged: (value) {
        ref
            .read(appSettingProvider.notifier)
            .update((state) => state.copyWith(silentLaunch: value));
      },
    );
  }
}

class _QuickAutoRunItem extends ConsumerWidget {
  const _QuickAutoRunItem();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref.watch(
      appSettingProvider.select((state) => state.autoRun),
    );
    return ListItem.toggle(
      leading: const GlyphIcon(AppGlyphs.vpn),
      title: const Text('Автоподключение VPN'),
      subtitle: const Text('Включать VPN сразу при запуске приложения'),
      value: enabled,
      onChanged: (value) {
        ref
            .read(appSettingProvider.notifier)
            .update((state) => state.copyWith(autoRun: value));
      },
    );
  }
}

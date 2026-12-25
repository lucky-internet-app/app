import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/window.dart';
import 'package:fl_clash/bootstrap.dart';
import 'package:fl_clash/common/system_dns.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/manager/hotkey_manager.dart';
import 'package:fl_clash/manager/manager.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/plugins/app.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/services/lucky_api.dart';
import 'package:fl_clash/services/lucky_selections.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'pages/pages.dart';

Widget buildManagerStack({
  required bool isDesktop,
  required Future<void> Function(List<ConnectivityResult> results)
  onConnectivityChanged,
  Stream<ProcessSignal>? terminateSignals,
  required Widget child,
}) {
  final platformApp = isDesktop
      ? WindowHeaderContainer(child: child)
      : VpnManager(child: child);
  final state = AppStateManager(
    child: CoreManager(
      child: ConnectivityManager(
        onConnectivityChanged: onConnectivityChanged,
        child: platformApp,
      ),
    ),
  );
  final platformState = isDesktop
      ? WindowManager(
          terminateSignals: terminateSignals,
          child: TrayManager(
            child: HotKeyManager(child: ProxyManager(child: state)),
          ),
        )
      : AndroidManager(child: TileManager(child: state));
  return AppEnvManager(
    child: LocaleManager(
      child: StatusManager(child: ThemeManager(child: platformState)),
    ),
  );
}

class Application extends ConsumerStatefulWidget {
  const Application({super.key});

  @override
  ConsumerState<Application> createState() => ApplicationState();
}

class ApplicationState extends ConsumerState<Application> {
  Timer? _autoUpdateProfilesTaskTimer;
  Timer? _connectedUsageTimer;
  int _lastObservedTrafficBytes = -1;
  int _trafficIdleGraceTicks = 0;
  bool _preHasVpn = false;
  // Windows can only watch SIGINT and SIGHUP.
  final _terminateSignals = system.isDesktop && !system.isWindows
      ? ProcessSignal.sigterm.watch()
      : null;

  @override
  void initState() {
    super.initState();
    SystemNavigator.setFrameworkHandlesBack(true);
    WidgetsBinding.instance.addPostFrameCallback((timeStamp) async {
      if (globalState.navigatorKey.currentContext != null) {
        await bootstrap.attach();
      } else {
        exit(0);
      }
      unawaited(_ensureLuckyDefaults());
      _scheduleStartupProfileUpdate();
      _autoUpdateProfilesTask();
      _startConnectedUsageTracker();
      _initLink();
      if (!safeModeBuild) {
        unawaited(app?.initShortcuts());
      }
    });
  }

  void _initLink() {
    linkManager.initAppLinksListen((url) async {
      unawaited(window?.show());
      final profile = await ref
          .read(profilesActionProvider.notifier)
          .addProfileFromLink(url);
      if (profile != null) {
        dialogs.showNotifier(
          currentAppLocalizations.profileAddedTip(profile.realLabel),
        );
      }
    });
  }

  Future<void> _ensureLuckyDefaults() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (system.isDesktop) {
        const desktopKey = 'lucky_desktop_defaults_v1';
        if (prefs.getBool(desktopKey) != true) {
          await prefs.setBool(desktopKey, true);
          if (!mounted) return;
          final sysProxy = ref.read(networkSettingProvider).systemProxy;
          final tunEnable = ref.read(patchClashConfigProvider).tun.enable;
          if (!sysProxy && !tunEnable && ref.read(systemProxyAllowedProvider)) {
            ref
                .read(networkSettingProvider.notifier)
                .update((state) => state.copyWith(systemProxy: true));
          }
        }
      }
      const delayKey = 'lucky_delay_defaults_v2';
      if (prefs.getBool(delayKey) != true) {
        await prefs.setBool(delayKey, true);
        if (!mounted) return;
        var changed = false;
        if (!ref.read(patchClashConfigProvider).unifiedDelay) {
          ref
              .read(patchClashConfigProvider.notifier)
              .update((state) => state.copyWith(unifiedDelay: true));
          changed = true;
        }
        final currentUrl = ref.read(appSettingProvider).testUrl.trim();
        if (currentUrl.isEmpty ||
            currentUrl == 'http://cp.cloudflare.com/generate_204') {
          ref
              .read(appSettingProvider.notifier)
              .update((state) => state.copyWith(testUrl: defaultTestUrl));
          changed = true;
        }
        if (changed) {
          ref
              .read(setupActionProvider.notifier)
              .applyProfileDebounce(silence: true, force: true);
        }
      }
      if (system.isAndroid) {
        const androidBypassKey = 'lucky_android_ru_bypass_v1';
        if (prefs.getBool(androidBypassKey) != true) {
          final currentAccess = ref.read(vpnSettingProvider).accessControlProps;
          if (!currentAccess.enable) {
            final packages = await ref
                .read(systemActionProvider.notifier)
                .getPackages();
            if (!mounted) return;
            if (packages.isNotEmpty) {
              final ruPackages = [
                for (final item in packages)
                  if (isRussianPackage(item.packageName)) item.packageName,
              ]..sort();
              ref.read(vpnSettingProvider.notifier).update(
                    (state) => state.copyWith(
                      accessControlProps: state.accessControlProps.copyWith(
                        enable: true,
                        mode: AccessControlMode.rejectSelected,
                        rejectList:
                            {
                              ...state.accessControlProps.rejectList,
                              ...ruPackages,
                            }.toList()..sort(),
                      ),
                    ),
                  );
              await prefs.setBool(androidBypassKey, true);
            }
          } else {
            await prefs.setBool(androidBypassKey, true);
          }
        }
      }
      await _restoreLuckyProxySelections();
    } catch (_) {}
  }

  Future<void> _restoreLuckyProxySelections() async {
    if (!mounted) return;
    final profiles = ref.read(profilesProvider);
    final currentId = ref.read(currentProfileIdProvider);
    var currentRestored = false;
    for (final profile in profiles) {
      final saved = await LuckySelections.loadFor(profile);
      if (!mounted) return;
      if (profile.selectedMap.isNotEmpty) {
        unawaited(LuckySelections.save(profile, profile.selectedMap));
      }
      if (saved.isEmpty) continue;
      final merged = <String, String>{...saved, ...profile.selectedMap};
      if (merged.length > profile.selectedMap.length) {
        ref
            .read(profilesProvider.notifier)
            .updateProfile(
              profile.id,
              (p) => p.copyWith(selectedMap: {...saved, ...p.selectedMap}),
            );
        if (profile.id == currentId) {
          currentRestored = true;
        }
      }
    }
    if (currentRestored && mounted) {
      unawaited(
        ref.read(proxiesActionProvider.notifier).resendPicksSince(const {}),
      );
    }
  }

  void _startConnectedUsageTracker() {
    _connectedUsageTimer?.cancel();
    _connectedUsageTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) {
        if (!mounted) return;
        if (!ref.read(isStartProvider)) {
          _lastObservedTrafficBytes = -1;
          _trafficIdleGraceTicks = 0;
          return;
        }
        final profile = ref.read(currentProfileProvider);
        if (profile == null) return;
        if (ref.read(profilesActionProvider.notifier).isTempTelegramProfile(profile)) {
          return;
        }
        if (!isLuckyManagedProfileUrl(profile.url)) return;
        if (profile.headers.deviceLimitReached) return;

        final traffic = ref.read(totalTrafficProvider);
        final totalBytes = traffic.up.toInt() + traffic.down.toInt();
        var active = false;
        if (_lastObservedTrafficBytes < 0 || totalBytes < _lastObservedTrafficBytes) {
          _lastObservedTrafficBytes = totalBytes;
          if (totalBytes >= 512) {
            active = true;
            _trafficIdleGraceTicks = 1;
          }
        } else if (totalBytes - _lastObservedTrafficBytes >= 512) {
          _lastObservedTrafficBytes = totalBytes;
          active = true;
          _trafficIdleGraceTicks = 1;
        } else if (_trafficIdleGraceTicks > 0) {
          _trafficIdleGraceTicks--;
          active = true;
        }
        if (active) {
          unawaited(LuckyApiClient.instance.recordConnectedTick(30));
        }
      },
    );
  }

  void _scheduleStartupProfileUpdate() {
    Timer(const Duration(seconds: 6), () async {
      if (!mounted) return;
      try {
        await ref.read(profilesActionProvider.notifier).autoUpdateProfiles();
      } catch (_) {}
    });
  }

  void _autoUpdateProfilesTask() {
    _autoUpdateProfilesTaskTimer = Timer(const Duration(minutes: 20), () async {
      try {
        await ref.read(profilesActionProvider.notifier).autoUpdateProfiles();
        await ref.read(resourcesActionProvider.notifier).autoUpdate();
      } catch (error) {
        commonPrint.log(
          'auto update pass failed: $error',
          logLevel: LogLevel.error,
        );
      }
      if (!mounted) {
        return;
      }
      _autoUpdateProfilesTask();
    });
  }

  Future<void> _handleConnectivityChanged(
    List<ConnectivityResult> results,
  ) async {
    commonPrint.log('connectivityChanged ${results.toString()}');
    unawaited(systemDnsCoordinator?.resync() ?? Future.value());
    unawaited(ref.read(systemActionProvider.notifier).updateLocalIp());
    final hasVpn = results.contains(ConnectivityResult.vpn);
    if (_preHasVpn == hasVpn) {
      ref.read(routeTrackerProvider.notifier).bumpHostEpoch();
      // Android's NetworkObserver tells the Core about a new network itself.
      if (system.isDesktop) {
        debouncer.call(
          FunctionTag.clearDnsCache,
          ref.read(coreActionProvider.notifier).clearDnsCacheOnNetworkChange,
          duration: const Duration(milliseconds: 200),
        );
      }
    }
    _preHasVpn = hasVpn;
  }

  @override
  Widget build(context) {
    return Consumer(
      builder: (_, ref, child) {
        final locale = ref.watch(
          appSettingProvider.select((state) => state.locale),
        );
        final themeProps = ref.watch(themeSettingProvider);
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          navigatorKey: globalState.navigatorKey,
          onNavigationNotification: (_) => true,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            AppUiLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          builder: (context, child) {
            return ThemeCrossFade(
              child: buildManagerStack(
                isDesktop: system.isDesktop,
                onConnectivityChanged: _handleConnectivityChanged,
                terminateSignals: _terminateSignals,
                child: RemoteFocusAdapter(
                  enabled: system.isTV,
                  floatingKeyboard: app?.floatingKeyboard,
                  child: child!,
                ),
              ),
            );
          },
          scrollBehavior: const BaseScrollBehavior(),
          title: appName,
          locale: getLocaleForString(locale),
          supportedLocales: AppLocalizations.delegate.supportedLocales,
          themeMode: themeProps.themeMode,
          theme: watchAppTheme(ref, Brightness.light),
          darkTheme: watchAppTheme(ref, Brightness.dark),
          themeAnimationStyle: AnimationStyle.noAnimation,
          home: KeyboardInsetHold(child: child!),
        );
      },
      child: const HomePage(),
    );
  }

  @override
  void dispose() {
    linkManager.destroy();
    _autoUpdateProfilesTaskTimer?.cancel();
    _connectedUsageTimer?.cancel();
    super.dispose();
  }
}

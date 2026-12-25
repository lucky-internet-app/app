import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/service_probe.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/service_status.dart';
import 'package:fl_clash/services/lucky_api.dart';
import 'package:fl_clash/services/lucky_privacy.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/views/lucky_support.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

String buildLuckyDiagnostics(WidgetRef ref) {
  final version = globalState.packageInfo.displayVersion;
  final os = '${Platform.operatingSystem} (${Platform.operatingSystemVersion})';
  final running = ref.read(isStartProvider);
  final coreStatus = ref.read(coreStatusProvider);
  final clash = ref.read(patchClashConfigProvider);
  final network = ref.read(networkSettingProvider);
  final profile = ref.read(currentProfileProvider);
  final snap = LuckyApiClient.instance.snapshotNotifier.value;
  final serviceState = ref.read(serviceStatusProvider);
  final targets = ref.read(enabledServiceTargetsProvider).take(4);

  final serviceParts = <String>[];
  for (final target in targets) {
    final entry = serviceState.entryOf(target);
    final status = entry.value?.status;
    if (status == null) continue;
    final label = switch (status) {
      ServiceProbeStatus.available => 'ок',
      ServiceProbeStatus.blocked => 'блок',
      ServiceProbeStatus.restricted ||
      ServiceProbeStatus.disallowedIsp ||
      ServiceProbeStatus.unsupportedRegion ||
      ServiceProbeStatus.originalsOnly ||
      ServiceProbeStatus.comingSoon => 'ограничен',
      ServiceProbeStatus.timeout => 'таймаут',
      ServiceProbeStatus.unavailable || ServiceProbeStatus.failed => 'недоступен',
    };
    serviceParts.add('${target.label}=$label');
  }

  final safeLabel = profile != null
      ? LuckyPrivacy.instance.sanitizeProfileLabel(profile.realLabel)
      : null;

  final lines = <String>[
    '=== Lucky Internet Диагностика ===',
    'Версия: $version${coreVersionDefine.isNotEmpty ? ' · Ядро: $coreVersionDefine' : ''}',
    'ОС: $os',
    'Подключение: ${running ? "включено" : "выключено"} · Ядро: ${coreStatus.name} · Режим: ${clash.mode.name}',
    if (system.isDesktop)
      'Перехват: TUN=${clash.tun.enable ? "вкл" : "выкл"}, Сист.прокси=${network.systemProxy ? "вкл" : "выкл"}',
    if (profile != null) ...[
      'Профиль: $safeLabel (${profile.type.name})',
      if (profile.selectedMap.isNotEmpty)
        'Выбор: ${profile.selectedMap.entries.take(3).map((e) => "${e.key}→${e.value}").join(", ")}',
    ] else
      'Профиль: не добавлен',
    if (serviceParts.isNotEmpty) 'Сервисы: ${serviceParts.join(", ")}',
    if (snap?.user != null)
      'Аккаунт: ${snap!.user!.displayName} (ID ${snap.user!.id})'
    else
      'Аккаунт: не выполнен вход',
  ];
  return lines.join('\n');
}

Future<void> copyDiagnosticsAndOpenSupport(
  BuildContext context,
  WidgetRef ref,
) async {
  final report = buildLuckyDiagnostics(ref);
  await Clipboard.setData(ClipboardData(text: report));
  final loggedIn = LuckyApiClient.instance.snapshotNotifier.value?.isLoggedIn ==
      true;
  if (loggedIn && context.mounted) {
    context.showNotifier(
      'Диагностика скопирована и будет прикреплена к обращению',
      level: MessageLevel.success,
    );
    await BaseNavigator.push<void>(
      context,
      const LuckySupportView(
        initialCompose: true,
        attachDiagnosticsByDefault: true,
      ),
    );
    return;
  }
  if (context.mounted) {
    context.showNotifier(
      'Диагностика скопирована — вставьте в обращение на сайте',
      level: MessageLevel.success,
    );
  }
  await launchUrl(
    Uri.parse(luckyHelpUrl),
    mode: LaunchMode.externalApplication,
  );
}

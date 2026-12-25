import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/services/lucky_api.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/views/lucky_store.dart';
import 'package:fl_clash/widgets/lucky_meters.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Full-screen view to resolve a reached HWID device limit (e.g. 2/2) by
/// removing an old device and immediately re-syncing the subscription onto
/// the current device, or buying an extra device slot.
class LuckyDeviceLimitView extends ConsumerStatefulWidget {
  const LuckyDeviceLimitView({
    super.key,
    required this.subscription,
    this.userEmail,
  });

  final LuckySubscription subscription;
  final String? userEmail;

  @override
  ConsumerState<LuckyDeviceLimitView> createState() =>
      _LuckyDeviceLimitViewState();
}

class _LuckyDeviceLimitViewState extends ConsumerState<LuckyDeviceLimitView> {
  final _api = LuckyApiClient.instance;

  bool _loading = true;
  bool _busy = false;
  String? _removingHwid;
  String? _error;
  List<LuckyDevice> _devices = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_loadDevices());
  }

  Future<void> _loadDevices() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await _api.getDevices(widget.subscription.id);
      if (!mounted) return;
      setState(() {
        _devices = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _removeAndReconnect(LuckyDevice device) async {
    final confirmed = await dialogs.showMessage(
      title: 'Освободить слот устройства?',
      message: TextSpan(
        text:
            'Устройство «${device.label}» будет отвязано, а текущее устройство сразу подключится к подписке.',
      ),
      confirmText: 'Удалить и подключить',
      destructive: true,
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _busy = true;
      _removingHwid = device.hwid;
      _error = null;
    });
    try {
      await _api.removeDevice(widget.subscription.id, device.hwid);
      if (!mounted) return;

      final url = widget.subscription.subscriptionUrl?.trim();
      final profilesAction = ref.read(profilesActionProvider.notifier);
      if (url != null && url.isNotEmpty) {
        Profile? existing;
        for (final p in ref.read(profilesProvider)) {
          if (p.url.trim() == url) {
            existing = p;
            break;
          }
        }
        if (existing != null) {
          await profilesAction.updateProfile(existing, showLoading: true);
          if (mounted && ref.read(currentProfileIdProvider) != existing.id) {
            ref.read(currentProfileIdProvider.notifier).value = existing.id;
            await ref
                .read(setupActionProvider.notifier)
                .applyProfile(force: true);
          }
        } else {
          final added = await profilesAction.addProfileFromLink(
            url,
            label: widget.subscription.title,
            showProfiles: false,
          );
          if (mounted && added != null) {
            if (ref.read(currentProfileIdProvider) != added.id) {
              ref.read(currentProfileIdProvider.notifier).value = added.id;
              await ref
                  .read(setupActionProvider.notifier)
                  .applyProfile(force: true);
            }
          }
        }
      }

      unawaited(_api.refreshSnapshot());
      if (!mounted) return;
      context.showNotifier(
        'Старое устройство удалено — подписка подключена на этом устройстве!',
        level: MessageLevel.success,
      );
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _removingHwid = null;
        _error = e.toString();
      });
    }
  }

  Future<void> _openBuyDevices() async {
    final subId = int.tryParse(widget.subscription.id);
    final purchased = await BaseNavigator.push<bool>(
      context,
      LuckyStoreView(
        subscriptionId: subId,
        currentTitle: widget.subscription.title,
        userEmail: widget.userEmail,
        currentSubscription: widget.subscription,
        initialAddonsMode: true,
      ),
    );
    if (purchased == true && mounted) {
      final url = widget.subscription.subscriptionUrl?.trim();
      if (url != null && url.isNotEmpty) {
        final profilesAction = ref.read(profilesActionProvider.notifier);
        Profile? existing;
        for (final p in ref.read(profilesProvider)) {
          if (p.url.trim() == url) {
            existing = p;
            break;
          }
        }
        if (existing != null) {
          await profilesAction.updateProfile(existing, showLoading: true);
        } else {
          await profilesAction.addProfileFromLink(
            url,
            label: widget.subscription.title,
            showProfiles: false,
          );
        }
      }
      unawaited(_api.refreshSnapshot());
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final amber = luckySemanticAmber(context);
    final sub = widget.subscription;
    final limitText = sub.devicesLimit != null
        ? '${_devices.isNotEmpty ? _devices.length : (sub.devicesUsed ?? sub.devicesLimit)}/${sub.devicesLimit}'
        : null;

    return CommonScaffold(
      title: 'Лимит устройств',
      actions: [
        IconButton(
          tooltip: 'Обновить',
          icon: const GlyphIcon(AppGlyphs.refresh),
          onPressed: _loading || _busy ? null : () => unawaited(_loadDevices()),
        ),
      ],
      body: _loading
          ? const Center(child: CommonCircleLoading())
          : ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                context.contentTopPadding + 8,
                16,
                32 + context.bottomInset,
              ),
              children: [
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: amber.withValues(alpha: 0.13),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: amber.withValues(alpha: 0.42),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      GlyphIcon(
                        AppGlyphs.warning,
                        color: amber,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              limitText != null
                                  ? 'Заняты все слоты устройств ($limitText)'
                                  : 'Достигнут лимит устройств',
                              style: AppTextStyle.subheadline.of(
                                context,
                                emphasized: true,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Выберите старое устройство ниже — мы отвяжем его и сразу подключим текущее устройство. Либо докупите дополнительный слот.',
                              style: AppTextStyle.footnote
                                  .of(context)
                                  .copyWith(color: cs.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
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
                ],
                const SizedBox(height: 16),
                generateSection(
                  title: 'Привязанные устройства (${_devices.length})',
                  items: [
                    if (_devices.isEmpty)
                      const ListItem(
                        leading: GlyphIcon(AppGlyphs.devices),
                        title: Text('Список устройств пуст'),
                        subtitle: Text(
                          'Попробуйте обновить профиль подписки в личном кабинете',
                        ),
                      )
                    else
                      for (final dev in _devices)
                        ListItem(
                          leading: const GlyphIcon(AppGlyphs.devices),
                          title: Text(dev.label),
                          subtitle: Text(
                            _formatDeviceMeta(dev),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: FilledButton(
                            onPressed: _busy
                                ? null
                                : () => unawaited(_removeAndReconnect(dev)),
                            child: Text(
                              _removingHwid == dev.hwid ? '…' : 'Заменить',
                            ),
                          ),
                        ),
                  ],
                ),
                if (int.tryParse(sub.id) != null) ...[
                  const SizedBox(height: 16),
                  OutlinedButton(
                    onPressed: _busy ? null : () => unawaited(_openBuyDevices()),
                    child: const Text('Докупить дополнительное устройство'),
                  ),
                ],
              ],
            ),
    );
  }

  String _formatDeviceMeta(LuckyDevice dev) {
    if (dev.lastSeen != null && dev.lastSeen!.isNotEmpty) {
      final dt = DateTime.tryParse(dev.lastSeen!);
      if (dt != null) {
        final local = dt.toLocal();
        final dd = local.day.toString().padLeft(2, '0');
        final mm = local.month.toString().padLeft(2, '0');
        return 'Добавлено $dd.$mm.${local.year}';
      }
    }
    return dev.hwid;
  }
}

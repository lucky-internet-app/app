import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/service_probe.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/features.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/ip_quality.dart';
import 'package:fl_clash/providers/outbound_ip.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/routed_probe.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/dashboard/layout.dart';
import 'package:fl_clash/views/dashboard/probe_start_hold.dart';
import 'package:fl_clash/views/dashboard/style.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_new_shapes/material_new_shapes.dart';
import 'package:material_ui/material_ui.dart';

import 'card.dart';
import 'proxy_groups.dart';

/// The country of the first flag emoji on [name], the pick of [group]: in the
/// name itself, the panel's description of it, or the node it resolves to.
String? serverFlagCode(Group group, String name, SelectedProxyState? leaf) =>
    name.flagCountryCode ??
    group.all
        .firstWhereOrNull((proxy) => proxy.name == name)
        ?.serverDescription
        ?.flagCountryCode ??
    leaf?.proxyName.flagCountryCode;

/// The country of the exit address [info] names, for the flag beside it.
String? exitCountryCode(IpInfo? info) {
  final code = info?.countryCode.trim().toUpperCase();
  return code == null || code.isEmpty ? null : code;
}

/// Looks the exit address up while the user shows it; with the address hidden
/// no checker is asked at all.
mixin ExitIpLookup<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  late final OutboundIpProbe _exitProbe;
  var _following = false;

  @override
  void initState() {
    super.initState();
    _exitProbe = ref.read(outboundIpProbeProvider.notifier);
    ref.listenManual(
      appSettingProvider.select((state) => state.hideIp),
      (_, hideIp) => _follow(!hideIp),
      fireImmediately: true,
    );
  }

  @override
  void dispose() {
    _follow(false);
    super.dispose();
  }

  void _follow(bool wanted) {
    if (wanted == _following) {
      return;
    }
    _following = wanted;
    if (wanted) {
      _exitProbe.watch(routedOutbound);
    } else {
      _exitProbe.unwatch(routedOutbound);
    }
  }

  void refreshExitIp() {
    if (_following) {
      _exitProbe.refresh(const [routedOutbound]);
    }
  }
}

const _decorationGrowth = 0.12;

const _decorationTurn = 2 * math.pi / 12;

/// The address the proxied traffic leaves by, next to the start button.
class CurrentOutboundCard extends ConsumerStatefulWidget {
  const CurrentOutboundCard({super.key});

  @override
  ConsumerState<CurrentOutboundCard> createState() =>
      _CurrentOutboundCardState();
}

class _CurrentOutboundCardState extends ConsumerState<CurrentOutboundCard>
    with
        ProbeStartHold<CurrentOutboundCard>,
        ExitIpLookup<CurrentOutboundCard> {
  void _refresh(String? ip) {
    refreshExitIp();
    if (ip != null && ref.read(ipQualityProvider(ip)).hasError) {
      ref.invalidate(ipQualityProvider(ip));
    }
  }

  @override
  Widget build(BuildContext context) {
    final density = DashboardDensityScope.of(context);
    final hasProfile = ref.watch(
      profilesProvider.select((state) => state.isNotEmpty),
    );
    final hasGroups = ref.watch(
      visibleGroupsStateProvider.select((state) => state.value.isNotEmpty),
    );
    final isStart = ref.watch(isStartProvider);
    final suspended = isStart && ref.watch(suspendProvider);
    final hideIp = ref.watch(
      appSettingProvider.select((state) => state.hideIp),
    );
    final entry = ref.watch(
      outboundIpProbeProvider.select((state) => state.entryOf(routedOutbound)),
    );
    final ipInfo = hideIp ? null : entry.value;
    final phase = hideIp ? ProbePhase.empty : shownPhase(entry);
    final failed = phase == ProbePhase.failed && ipInfo == null;
    final qualityState = ipInfo == null
        ? null
        : ref.watch(ipQualityProvider(ipInfo.ip));
    final quality = qualityState?.value;
    final qualityLoading =
        qualityState != null && quality == null && qualityState.isLoading;
    final visibleGroups = ref.watch(currentGroupsStateProvider).value;
    final serverGroup = visibleGroups.panelServerGroup(
      ref.watch(
        currentProfileProvider.select(
          (state) => state?.headers.serverGroup,
        ),
      ),
    );
    final activeGroup =
        serverGroup ??
        visibleGroups.firstWhereOrNull((g) => g.type == GroupType.Selector);
    final picked = activeGroup == null
        ? null
        : ref.watch(selectedProxyNameProvider(activeGroup.name));
    final activeDelay = activeGroup == null
        ? null
        : ref.watch(
            delayProvider(
              proxyName: activeGroup.name,
              testUrl: activeGroup.testUrl,
            ),
          );
    final server = activeGroup == null || picked == null || picked.isEmpty
        ? null
        : (
            group: activeGroup.name,
            name: picked,
            flag: serverFlagCode(
              activeGroup,
              picked,
              ref.watch(realSelectedProxyStateProvider(picked)),
            ),
          );
    final flag = exitCountryCode(ipInfo) ?? server?.flag;
    final metrics = _OutboundMetrics.of(density);
    final appLocalizations = context.appLocalizations;
    final colorScheme = context.colorScheme;
    final colors = DashboardColors.of(context);
    return DashboardCard(
      padding: EdgeInsets.zero,
      semanticLabel: appLocalizations.status,
      child: Stack(
        children: [
          Positioned.fill(
            child: ClipPath(
              clipper: ShapeBorderClipper(
                shape: AppShape.all(dashboardCardRadius(density)),
                textDirection: Directionality.of(context),
              ),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  PositionedDirectional(
                    end: metrics.decorationEnd,
                    top: metrics.decorationTop,
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(end: isStart ? 1 : 0),
                      duration: context.motionDuration(_morphDuration),
                      curve: Curves.easeOutBack,
                      builder: (_, progress, _) => Transform.rotate(
                        angle: _decorationTurn * progress,
                        child: Transform.scale(
                          scale: 1 + _decorationGrowth * progress,
                          child: ShapeBadge(
                            shape: MaterialShapes.cookie12Sided,
                            color: Color.lerp(
                              colors.tone,
                              Color.alphaBlend(
                                colorScheme.primary.withValues(alpha: 0.1),
                                colors.card,
                              ),
                              progress.clamp(0, 1),
                            )!,
                            size: metrics.decorationSize,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: metrics.padding,
            child: Row(
              spacing: metrics.gap,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      DashboardCardHeader(
                        glyph: AppGlyphs.status,
                        title: appLocalizations.status,
                        leading: [if (isStart) const _RunTimeChip()],
                        trailing: [
                          Transform.translate(
                            offset: const Offset(8, 0),
                            child: DashboardIconButton(
                              glyph: AppGlyphs.swap,
                              tooltip: appLocalizations.changeServer,
                              onPressed: hasGroups
                                  ? () => showProxiesSheet(context)
                                  : null,
                            ),
                          ),
                        ],
                      ),
                      SizedBox(height: metrics.ipTop),
                      if (density.isDesktop)
                        Expanded(
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: _ExitRow(
                              info: ipInfo,
                              server: server,
                              delayMs: activeDelay,
                              failed: failed,
                              checking:
                                  phase == ProbePhase.probing || qualityLoading,
                              onRefresh: hideIp
                                  ? null
                                  : () => _refresh(ipInfo?.ip),
                              active: isStart,
                              hideIp: hideIp,
                              flag: flag,
                              metrics: metrics,
                            ),
                          ),
                        )
                      else
                        _ExitRow(
                          info: ipInfo,
                          server: server,
                          delayMs: activeDelay,
                          failed: failed,
                          checking:
                              phase == ProbePhase.probing || qualityLoading,
                          onRefresh: hideIp ? null : () => _refresh(ipInfo?.ip),
                          active: isStart,
                          hideIp: hideIp,
                          flag: flag,
                          metrics: metrics,
                        ),
                    ],
                  ),
                ),
                SizedBox(
                  width: metrics.buttonSlot,
                  child: Center(
                    child: _StartToggle(
                      size: metrics.buttonSize,
                      enabled: hasProfile,
                      running: isStart,
                      suspended: suspended,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _OutboundMetrics {
  const _OutboundMetrics({
    required this.padding,
    required this.gap,
    required this.ipTop,
    required this.badgeSize,
    required this.ip,
    required this.buttonSize,
    required this.buttonSlot,
    required this.decorationSize,
    required this.decorationEnd,
    required this.decorationTop,
  });

  factory _OutboundMetrics.of(DashboardDensity density) => switch (density) {
    DashboardDensity.standard => _OutboundMetrics(
      padding: dashboardCardPadding(density),
      gap: 16,
      ipTop: 10,
      badgeSize: 48,
      ip: AppTextStyle.title1,
      buttonSize: 104,
      buttonSlot: 120,
      decorationSize: 290,
      decorationEnd: -64,
      decorationTop: -87,
    ),
    DashboardDensity.compact => _OutboundMetrics(
      padding: dashboardCardPadding(density),
      gap: 16,
      ipTop: 8,
      badgeSize: 40,
      ip: AppTextStyle.title2,
      buttonSize: 84,
      buttonSlot: 100,
      decorationSize: 250,
      decorationEnd: -64,
      decorationTop: -75,
    ),
    DashboardDensity.mobile => const _OutboundMetrics(
      padding: EdgeInsetsDirectional.fromSTEB(20, 18, 16, 18),
      gap: 10,
      ipTop: 12,
      badgeSize: 48,
      ip: AppTextStyle.title2,
      buttonSize: 88,
      buttonSlot: 88,
      decorationSize: 240,
      decorationEnd: -60,
      decorationTop: -66,
    ),
  };

  final EdgeInsetsGeometry padding;
  final double gap;
  final double ipTop;
  final double badgeSize;
  final AppTextStyle ip;
  final double buttonSize;
  final double buttonSlot;
  final double decorationSize;
  final double decorationEnd;
  final double decorationTop;
}

class _ExitRow extends StatelessWidget {
  const _ExitRow({
    required this.info,
    required this.server,
    required this.delayMs,
    required this.failed,
    required this.checking,
    required this.onRefresh,
    required this.active,
    required this.hideIp,
    required this.flag,
    required this.metrics,
  });

  final IpInfo? info;
  final _PanelServer? server;
  final int? delayMs;
  final bool failed;
  final bool checking;
  final VoidCallback? onRefresh;
  final bool active;
  final bool hideIp;
  final String? flag;
  final _OutboundMetrics metrics;

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final appLocalizations = context.appLocalizations;
    final style = DashboardText.figure(
      context,
      metrics.ip,
      color: active ? colorScheme.onSurface : colorScheme.onSurfaceVariant,
    ).copyWith(letterSpacing: 0);
    final info = this.info;
    final server = this.server;
    final Widget address = hideIp
        ? server == null
              ? const SizedBox.shrink()
              : _ServerName(server: server, style: style)
        : info != null
        ? _IpAddress(ip: info.ip, style: style)
        : failed
        ? Text(
            appLocalizations.serviceFailed,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style.copyWith(color: colorScheme.error),
          )
        : SkeletonText(width: 140, style: style);
    return Row(
      spacing: 12,
      children: [
        CountryBadge(
          countryCode: flag,
          size: metrics.badgeSize,
          active: active,
          checking: checking,
          onRefresh: onRefresh,
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              address,
              if (failed)
                Text(
                  appLocalizations.tapIconToRetry,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DashboardText.label(context),
                )
              else if (server != null || (delayMs != null && delayMs! > 0))
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!hideIp && server != null)
                        Flexible(
                          child: InkWell(
                            borderRadius: BorderRadius.circular(6),
                            onTap: () => showProxiesSheet(
                              context,
                              groupName: server.group,
                            ),
                            child: EmojiText(
                              server.name.withoutLeadingFlag,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: DashboardText.label(context),
                            ),
                          ),
                        ),
                      if (delayMs != null && delayMs! > 0) ...[
                        if (!hideIp && server != null) const SizedBox(width: 6),
                        _PingPill(delayMs: delayMs!),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

typedef _PanelServer = ({String group, String name, String? flag});

/// The hero page's server, standing in for an address the user hid.
class _ServerName extends StatelessWidget {
  const _ServerName({required this.server, required this.style});

  final _PanelServer server;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: context.appLocalizations.changeServer,
      child: FocusRing(
        shape: AppShape.xs,
        standsOff: true,
        child: InkWell(
          mouseCursor: clickableCursor,
          onTap: () => showProxiesSheet(context, groupName: server.group),
          customBorder: AppShape.xs,
          hoverColor: Colors.transparent,
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          child: EmojiText(
            server.name.withoutLeadingFlag,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          ),
        ),
      ),
    );
  }
}

class _IpAddress extends StatelessWidget {
  const _IpAddress({required this.ip, required this.style});

  final String ip;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    return Tooltip(
      message: appLocalizations.details(appLocalizations.outboundIp),
      child: FocusRing(
        shape: AppShape.xs,
        standsOff: true,
        child: InkWell(
          mouseCursor: clickableCursor,
          onTap: () => showIpQualitySheet(context, ip: ip),
          customBorder: AppShape.xs,
          hoverColor: Colors.transparent,
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          child: DashboardFitText(ip, style: style),
        ),
      ),
    );
  }
}

const _spinPeriod = Duration(milliseconds: 1500);

const _badgeMorphDuration = Duration(milliseconds: 350);

final _badgeMorph = Morph(MaterialShapes.circle, MaterialShapes.clover4Leaf);

Path _badgePath(double progress) => _badgeMorph.toPath(
  progress: progress,
  rotationPivotX: 0.5,
  rotationPivotY: 0.5,
);

/// The exit's country on a circle that checks the exit again when tapped and
/// grows into a turning clover while it is being checked: a turning circle
/// would show nothing. Without [onRefresh] it is a plain flag.
class CountryBadge extends StatefulWidget {
  const CountryBadge({
    super.key,
    required this.countryCode,
    required this.size,
    required this.active,
    required this.checking,
    required this.onRefresh,
  });

  final String? countryCode;
  final double size;
  final bool active;
  final bool checking;
  final VoidCallback? onRefresh;

  @override
  State<CountryBadge> createState() => _CountryBadgeState();
}

class _CountryBadgeState extends State<CountryBadge>
    with TickerProviderStateMixin {
  late final AnimationController _turns = AnimationController(
    vsync: this,
    duration: _spinPeriod,
  );
  late final AnimationController _morph = AnimationController(
    vsync: this,
    duration: _badgeMorphDuration,
  );
  late final Animation<double> _shape = CurvedAnimation(
    parent: _morph,
    curve: Curves.easeInOutCubic,
  );
  var _hovered = false;
  var _focused = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _spin();
  }

  @override
  void didUpdateWidget(CountryBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.checking != widget.checking) {
      _spin();
    }
  }

  @override
  void dispose() {
    _turns.dispose();
    _morph.dispose();
    super.dispose();
  }

  void _spin() {
    if (context.disableAnimations) {
      _turns.value = 0;
      _morph.value = widget.checking ? 1 : 0;
    } else if (widget.checking) {
      _morph.forward();
      _turns.repeat();
    } else {
      // A clover looks the same every quarter turn, so it stops on the next
      // and only then rounds off again.
      final rest = (_turns.value * 4).ceil() / 4;
      _turns
          .animateTo(rest, duration: _spinPeriod * (rest - _turns.value))
          .whenComplete(() {
            if (mounted && !widget.checking) {
              _morph.reverse();
            }
          });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final foreground = widget.active
        ? colorScheme.onSurface
        : colorScheme.onSurfaceVariant;
    final onRefresh = widget.onRefresh;
    final enabled = onRefresh != null && !widget.checking;
    final size = widget.size;
    final code = widget.countryCode;
    final tooltip = context.appLocalizations.retry;
    final color = Color.alphaBlend(
      foreground.withValues(alpha: enabled && _hovered ? 0.08 : 0),
      DashboardColors.of(context).tone2,
    );
    final Widget? flag = CountryFlag.has(code)
        ? CountryFlag(countryCode: code!)
        : null;
    final codeStyle = AppTextStyle.footnote
        .of(context, emphasized: true)
        .copyWith(
          color: foreground,
          letterSpacing: 0.04 * AppTextStyle.footnote.size,
        );
    final badge = AnimatedBuilder(
      animation: Listenable.merge([_turns, _shape]),
      builder: (_, child) => ShapeBadge.path(
        path: _badgePath(_shape.value),
        color: color,
        size: size,
        rotation: _turns.value * 2 * math.pi,
        ring: _focused ? focusRingSide(colorScheme) : null,
        background: flag,
        child: child,
      ),
      child: flag != null
          ? null
          : code == null || code.isEmpty
          ? GlyphIcon(AppGlyphs.proxies, size: size * 0.42, color: foreground)
          : Text(code.toUpperCase(), maxLines: 1, style: codeStyle),
    );
    if (onRefresh == null) {
      return badge;
    }
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        enabled: enabled,
        label: tooltip,
        child: InkResponse(
          mouseCursor: clickableCursor,
          onTap: enabled ? onRefresh : null,
          onHover: (value) => setState(() => _hovered = value),
          onFocusChange: (value) => setState(() => _focused = value),
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          splashFactory: NoSplash.splashFactory,
          child: ElasticPress(enabled: enabled, child: badge),
        ),
      ),
    );
  }
}

class _RunTimeChip extends ConsumerWidget {
  const _RunTimeChip();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return DashboardChip(label: getTimeText(ref.watch(runTimeProvider)));
  }
}

const _morphDuration = Duration(milliseconds: 450);
const _stateDuration = Duration(milliseconds: 150);

final _startMorph = Morph(MaterialShapes.circle, MaterialShapes.cookie9Sided);

Path _morphPath(double progress) => _startMorph.toPath(
  progress: progress,
  rotationPivotX: 0.5,
  rotationPivotY: 0.5,
);

double _morphTurn(double progress) => progress * 2 * math.pi / 9;

/// A circle with a play glyph while stopped that grows the cookie-9 of a
/// running tunnel, the way the M3 Expressive loader morphs between shapes.
class _StartToggle extends ConsumerStatefulWidget {
  const _StartToggle({
    required this.size,
    required this.enabled,
    required this.running,
    required this.suspended,
  });

  final double size;
  final bool enabled;
  final bool running;
  final bool suspended;

  @override
  ConsumerState<_StartToggle> createState() => _StartToggleState();
}

class _PingPill extends StatelessWidget {
  const _PingPill({required this.delayMs});

  final int delayMs;

  @override
  Widget build(BuildContext context) {
    final isDark = context.colorScheme.brightness == Brightness.dark;
    final Color color = delayMs < 120
        ? (isDark ? const Color(0xFF34D399) : const Color(0xFF047857))
        : delayMs < 250
        ? (isDark ? const Color(0xFFFBBF24) : const Color(0xFFB45309))
        : (isDark ? const Color(0xFFF87171) : const Color(0xFFDC2626));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.16 : 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        '$delayMs мс',
        maxLines: 1,
        style: AppTextStyle.caption2
            .of(context, emphasized: true)
            .copyWith(color: color),
      ),
    );
  }
}

class _StartToggleState extends ConsumerState<_StartToggle>
    with TickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _morphDuration,
    value: widget.running ? 1 : 0,
  );
  late final CurvedAnimation _progress = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutBack,
    reverseCurve: Curves.easeInCubic,
  );
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  );
  var _hovered = false;
  var _focused = false;

  @override
  void initState() {
    super.initState();
    if (widget.running && !widget.suspended) {
      _pulse.repeat();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncPulse();
  }

  void _syncPulse() {
    final active =
        widget.running && !widget.suspended && !context.disableAnimations;
    if (active) {
      if (!_pulse.isAnimating) _pulse.repeat();
    } else {
      _pulse.stop();
      _pulse.value = 0;
    }
  }

  @override
  void didUpdateWidget(_StartToggle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.running != widget.running) {
      widget.running ? _controller.forward() : _controller.reverse();
    }
    if (oldWidget.running != widget.running ||
        oldWidget.suspended != widget.suspended) {
      _syncPulse();
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    _progress.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _toggle() {
    ref.read(commonActionProvider.notifier).toggleRunning();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final appLocalizations = context.appLocalizations;
    final size = widget.size;
    final enabled = widget.enabled;
    final running = widget.running && !widget.suspended;
    final tooltip = widget.suspended
        ? appLocalizations.suspended
        : widget.running
        ? appLocalizations.stop
        : appLocalizations.start;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final offBg = isDark
        ? const Color(0xFF1C242C)
        : colorScheme.surfaceContainerHighest;
    final offBorder = isDark
        ? Colors.white.withValues(alpha: _hovered ? 0.24 : 0.14)
        : colorScheme.outlineVariant;

    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        enabled: enabled,
        label: tooltip,
        child: RisingHold(
          enabled: enabled && system.isAndroid,
          onHeld: _toggle,
          child: InkResponse(
            mouseCursor: clickableCursor,
            onTap: enabled ? _toggle : null,
            onHover: (value) => setState(() => _hovered = value),
            onFocusChange: (value) => setState(() => _focused = value),
            overlayColor: const WidgetStatePropertyAll(Colors.transparent),
            splashFactory: NoSplash.splashFactory,
            child: ElasticPress(
              enabled: enabled,
              child: SizedBox.square(
                dimension: size,
                child: AnimatedBuilder(
                  animation: Listenable.merge([_progress, _pulse]),
                  builder: (_, _) {
                    final awake = widget.suspended
                        ? 0.0
                        : _progress.value.clamp(0.0, 1.0);
                    final pulseVal = _pulse.value;
                    final ringScale = 0.96 + pulseVal * 0.26;
                    final ringOpacity = running
                        ? (1.0 - pulseVal).clamp(0.0, 1.0) * 0.55
                        : 0.0;
                    return Stack(
                      alignment: Alignment.center,
                      clipBehavior: Clip.none,
                      children: [
                        if (ringOpacity > 0.01)
                          Transform.scale(
                            scale: ringScale,
                            child: Container(
                              width: size,
                              height: size,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: const Color(
                                    0xFF22D3EE,
                                  ).withValues(alpha: ringOpacity),
                                  width: 2,
                                ),
                              ),
                            ),
                          ),
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 280),
                          width: size,
                          height: size,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: running ? null : offBg,
                            gradient: running
                                ? const RadialGradient(
                                    center: Alignment(-0.35, -0.45),
                                    radius: 1.05,
                                    colors: [
                                      Color(0xFF1A4346),
                                      Color(0xFF143528),
                                      Color(0xFF11201B),
                                    ],
                                  )
                                : null,
                            border: Border.all(
                              color: _focused
                                  ? colorScheme.primary
                                  : running
                                  ? const Color(0xFF22D3EE)
                                  : offBorder,
                              width: running || _focused ? 2.2 : 1.5,
                            ),
                            boxShadow: [
                              if (running)
                                BoxShadow(
                                  color: const Color(
                                    0xFF18B86A,
                                  ).withValues(alpha: 0.42),
                                  blurRadius: 22,
                                  spreadRadius: 1,
                                  offset: const Offset(0, 5),
                                ),
                            ],
                          ),
                          child: Center(
                            child: widget.suspended
                                ? GlyphIcon(
                                    AppGlyphs.wifiOff,
                                    size: size * 0.34,
                                    color: colorScheme.onSurfaceVariant,
                                    fill: 1,
                                  )
                                : CustomPaint(
                                    size: Size.square(size * 0.64),
                                    painter: _LuckyRobotPainter(
                                      awake: awake,
                                      enabled: enabled,
                                    ),
                                  ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LuckyRobotPainter extends CustomPainter {
  const _LuckyRobotPainter({required this.awake, required this.enabled});

  final double awake;
  final bool enabled;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 64.0;
    canvas.save();
    canvas.scale(s, s);

    final muted = enabled ? const Color(0xFF64748B) : const Color(0xFF475569);
    final cloverColor = Color.lerp(muted, const Color(0xFF65D91E), awake)!;
    final antTipColor = Color.lerp(muted, const Color(0xFF22D3EE), awake)!;
    final shellColor = Color.lerp(
      const Color(0xFFCBD5E1),
      const Color(0xFFF1F5F9),
      awake,
    )!;
    final earColor = Color.lerp(
      const Color(0xFF64748B),
      const Color(0xFF38BDF8),
      awake,
    )!;

    // 4-leaf clover on top of head
    final cloverPaint = Paint()..color = cloverColor;
    canvas.drawCircle(const Offset(28, 10.5), 4.6, cloverPaint);
    canvas.drawCircle(const Offset(36, 10.5), 4.6, cloverPaint);
    canvas.drawCircle(const Offset(28, 17), 4.1, cloverPaint);
    canvas.drawCircle(const Offset(36, 17), 4.1, cloverPaint);

    // Side antenna
    final antLine = Paint()
      ..color = const Color(0xFFCBD5E1)
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(const Offset(47.5, 21), const Offset(52.5, 11.5), antLine);
    canvas.drawCircle(
      const Offset(53.2, 10.5),
      3.0,
      Paint()..color = antTipColor,
    );

    // Side ears
    final earPaint = Paint()..color = earColor;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(5.5, 29, 5.5, 13),
        const Radius.circular(2.7),
      ),
      earPaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(53, 29, 5.5, 13),
        const Radius.circular(2.7),
      ),
      earPaint,
    );

    // Robot head shell
    final headRect = RRect.fromRectAndRadius(
      const Rect.fromLTWH(10.5, 19, 43, 33.5),
      const Radius.circular(15.5),
    );
    canvas.drawRRect(headRect, Paint()..color = shellColor);
    canvas.drawRRect(
      headRect,
      Paint()
        ..color = const Color(0xFF94A3B8).withValues(alpha: 0.6)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );

    // Dark face visor
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(15.5, 24, 33, 23.5),
        const Radius.circular(10.5),
      ),
      Paint()..color = const Color(0xFF0A1015),
    );

    // Eyes + smile (morphs smoothly from sleeping lines to happy lime arcs)
    final eyeColor = Color.lerp(muted, const Color(0xFFA3E635), awake)!;
    final eyePaint = Paint()
      ..color = eyeColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.9
      ..strokeCap = StrokeCap.round;

    final archLift = 5.4 * awake;
    final leftEye = Path()
      ..moveTo(20.5, 35.5)
      ..quadraticBezierTo(24.8, 35.5 - archLift, 29.0, 35.5);
    final rightEye = Path()
      ..moveTo(35.0, 35.5)
      ..quadraticBezierTo(39.2, 35.5 - archLift, 43.5, 35.5);

    if (awake > 0.2) {
      final glowPaint = Paint()
        ..color = const Color(0xFFA3E635).withValues(alpha: 0.35 * awake)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5.5
        ..strokeCap = StrokeCap.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5);
      canvas.drawPath(leftEye, glowPaint);
      canvas.drawPath(rightEye, glowPaint);
    }

    canvas.drawPath(leftEye, eyePaint);
    canvas.drawPath(rightEye, eyePaint);

    // Smile
    final smileDip = 3.6 * awake;
    final smile = Path()
      ..moveTo(27.5, 40.5)
      ..quadraticBezierTo(32.0, 40.5 + smileDip, 36.5, 40.5);
    canvas.drawPath(
      smile,
      Paint()
        ..color = eyeColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.3
        ..strokeCap = StrokeCap.round,
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(_LuckyRobotPainter oldDelegate) =>
      oldDelegate.awake != awake || oldDelegate.enabled != enabled;
}

/// Fills the morph, or with no [color] leaves its inside to glass and casts
/// [shadow] only outside it, as one under glass would show through.
class _MorphPainter extends CustomPainter {
  const _MorphPainter({
    required this.progress,
    required this.color,
    required this.shadow,
    required this.ring,
  });

  static const _shadowOffset = Offset(0, 6);
  static const _shadowBlur = 14.0;

  final double progress;
  final Color? color;
  final Color shadow;
  final BorderSide? ring;

  @override
  void paint(Canvas canvas, Size size) {
    final path = _morphPath(progress);
    final color = this.color;
    canvas
      ..save()
      ..translate(size.width / 2, size.height / 2)
      ..rotate(_morphTurn(progress))
      ..scale(size.width, size.height)
      ..translate(-0.5, -0.5);
    if (shadow.a > 0) {
      canvas.save();
      if (color == null) {
        canvas.clipPath(
          Path()
            ..fillType = PathFillType.evenOdd
            ..addRect(const Rect.fromLTRB(-1, -1, 2, 2))
            ..addPath(path, Offset.zero),
        );
      }
      canvas
        ..translate(
          _shadowOffset.dx / size.width,
          _shadowOffset.dy / size.height,
        )
        ..drawPath(
          path,
          Paint()
            ..color = shadow
            ..maskFilter = MaskFilter.blur(
              BlurStyle.normal,
              _shadowBlur / 2 / size.width,
            ),
        )
        ..restore();
    }
    if (color != null) {
      canvas.drawPath(path, Paint()..color = color);
    }
    if (ring case final ring?) {
      strokeUnitShape(canvas, path, size.width, ring);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MorphPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.color != color ||
      oldDelegate.shadow != shadow ||
      oldDelegate.ring != ring;
}

class _MorphClipper extends CustomClipper<Path> {
  const _MorphClipper(this.progress);

  final double progress;

  @override
  Path getClip(Size size) {
    final transform =
        Matrix4.translationValues(size.width / 2, size.height / 2, 0)
          ..rotateZ(_morphTurn(progress))
          ..scaleByDouble(size.width, size.height, 1, 1)
          ..translateByDouble(-0.5, -0.5, 0, 1);
    return _morphPath(progress).transform(transform.storage);
  }

  @override
  bool shouldReclip(_MorphClipper oldClipper) =>
      oldClipper.progress != progress;
}

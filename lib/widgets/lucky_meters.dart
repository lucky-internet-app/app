import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/services/lucky_api.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

class LuckyTrafficStats {
  const LuckyTrafficStats({
    required this.usedBytes,
    required this.limitBytes,
  });

  final int usedBytes;
  final int? limitBytes;

  bool get isUnlimited => limitBytes == null || limitBytes! <= 0;

  double get ratio {
    if (isUnlimited) return 1.0;
    return (usedBytes / limitBytes!).clamp(0.0, 1.0).toDouble();
  }

  int get percent => (ratio * 100).round().clamp(0, 100).toInt();

  static LuckyTrafficStats? resolve({
    LuckySubscription? subscription,
    SubscriptionInfo? subscriptionInfo,
  }) {
    int? used;
    int? limit;

    if (subscriptionInfo != null) {
      final infoUsed = subscriptionInfo.upload + subscriptionInfo.download;
      if (infoUsed > 0 || subscriptionInfo.total > 0) {
        used = infoUsed < 0 ? 0 : infoUsed;
        limit = subscriptionInfo.total > 0 ? subscriptionInfo.total : null;
      }
    }

    if (used == null && subscription != null) {
      final apiUsed = _parseBytes(subscription.trafficUsed);
      final apiLimit = _parseBytes(subscription.trafficLimit);
      if (apiUsed != null || apiLimit != null) {
        used = apiUsed ?? 0;
        limit = (apiLimit != null && apiLimit > 0) ? apiLimit : null;
      }
    }

    if (used == null && limit == null) {
      return null;
    }
    return LuckyTrafficStats(usedBytes: used ?? 0, limitBytes: limit);
  }

  static int? _parseBytes(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    return int.tryParse(trimmed);
  }
}

String formatLuckyBytes(int bytes) {
  if (bytes <= 0) return '0 ГБ';
  const kb = 1024.0;
  const mb = kb * 1024.0;
  const gb = mb * 1024.0;
  const tb = gb * 1024.0;
  if (bytes >= tb) {
    return '${(bytes / tb).toStringAsFixed(2)} ТБ';
  }
  if (bytes >= gb) {
    final v = bytes / gb;
    return '${v >= 100 ? v.toStringAsFixed(0) : v.toStringAsFixed(1)} ГБ';
  }
  if (bytes >= mb) {
    return '${(bytes / mb).toStringAsFixed(0)} МБ';
  }
  if (bytes >= kb) {
    return '${(bytes / kb).toStringAsFixed(0)} КБ';
  }
  return '$bytes Б';
}

String? formatLuckyExpiryShort(String? iso, {int? unixSeconds}) {
  DateTime? dt;
  if (iso != null && iso.trim().isNotEmpty) {
    dt = DateTime.tryParse(iso.trim())?.toLocal();
  }
  if (dt == null && unixSeconds != null && unixSeconds > 0) {
    dt = DateTime.fromMillisecondsSinceEpoch(unixSeconds * 1000).toLocal();
  }
  if (dt == null) return null;
  const months = [
    'янв',
    'фев',
    'мар',
    'апр',
    'мая',
    'июн',
    'июл',
    'авг',
    'сен',
    'окт',
    'ноя',
    'дек',
  ];
  return 'до ${dt.day} ${months[dt.month - 1]}';
}

List<Color> luckyUsageGradientColors(double ratio, {bool unlimited = false}) {
  if (unlimited) {
    return const [Color(0xFF18B86A), Color(0xFF22D3EE)];
  }
  if (ratio >= 0.90) {
    return const [Color(0xFFF97316), Color(0xFFEF4444)];
  }
  if (ratio >= 0.75) {
    return const [Color(0xFFEAB308), Color(0xFFF97316)];
  }
  return const [Color(0xFF18B86A), Color(0xFF22D3EE)];
}

Color luckySemanticGreen(BuildContext context) {
  final isDark = context.colorScheme.brightness == Brightness.dark;
  return isDark ? const Color(0xFF34D399) : const Color(0xFF047857);
}

Color luckySemanticAmber(BuildContext context) {
  final isDark = context.colorScheme.brightness == Brightness.dark;
  return isDark ? const Color(0xFFFBBF24) : const Color(0xFFB45309);
}

Color luckySemanticRed(BuildContext context) {
  final isDark = context.colorScheme.brightness == Brightness.dark;
  return isDark ? const Color(0xFFF87171) : const Color(0xFFDC2626);
}

Color luckyUsageAccentColor(
  double ratio, {
  bool unlimited = false,
  Brightness brightness = Brightness.dark,
}) {
  final isDark = brightness == Brightness.dark;
  if (unlimited) {
    return isDark ? const Color(0xFF34D399) : const Color(0xFF047857);
  }
  if (ratio >= 0.90) {
    return isDark ? const Color(0xFFF87171) : const Color(0xFFDC2626);
  }
  if (ratio >= 0.75) {
    return isDark ? const Color(0xFFFBBF24) : const Color(0xFFB45309);
  }
  return isDark ? const Color(0xFF34D399) : const Color(0xFF047857);
}

class LuckyGradientBar extends StatelessWidget {
  const LuckyGradientBar({
    super.key,
    required this.value,
    required this.colors,
    this.height = 8,
  });

  final double value;
  final List<Color> colors;
  final double height;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final clamped = value.clamp(0.0, 1.0).toDouble();
    final visualWidth = clamped > 0 && clamped < 0.03 ? 0.03 : clamped;
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: Container(
        height: height,
        width: double.infinity,
        color: cs.onSurface.withValues(alpha: 0.10),
        alignment: AlignmentDirectional.centerStart,
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(end: visualWidth),
          duration: const Duration(milliseconds: 350),
          curve: Curves.easeOutCubic,
          builder: (context, animated, _) {
            if (animated <= 0) return const SizedBox.shrink();
            return FractionallySizedBox(
              widthFactor: animated,
              heightFactor: 1,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  gradient: LinearGradient(colors: colors),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class LuckyTrafficBar extends StatelessWidget {
  const LuckyTrafficBar({
    super.key,
    required this.stats,
  });

  final LuckyTrafficStats stats;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final colors = luckyUsageGradientColors(
      stats.ratio,
      unlimited: stats.isUnlimited,
    );
    final accent = luckyUsageAccentColor(
      stats.ratio,
      unlimited: stats.isUnlimited,
      brightness: cs.brightness,
    );
    final rightLabel = stats.isUnlimited
        ? (stats.usedBytes > 0
              ? 'Безлимит · ${formatLuckyBytes(stats.usedBytes)}'
              : 'Безлимит')
        : '${formatLuckyBytes(stats.usedBytes)} / ${formatLuckyBytes(stats.limitBytes!)}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              'Трафик',
              style: AppTextStyle.caption1
                  .of(context)
                  .copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(width: 6),
            Text(
              stats.isUnlimited ? '∞' : '${stats.percent}%',
              style: AppTextStyle.caption1
                  .of(context, emphasized: true)
                  .copyWith(color: accent),
            ),
            const Spacer(),
            Text(
              rightLabel,
              style: AppTextStyle.caption1.of(context, emphasized: true),
            ),
          ],
        ),
        const SizedBox(height: 6),
        LuckyGradientBar(
          value: stats.isUnlimited ? 1.0 : stats.ratio,
          colors: colors,
          height: 8,
        ),
      ],
    );
  }
}

class LuckyMiniMetersRow extends StatelessWidget {
  const LuckyMiniMetersRow({
    super.key,
    this.daysLeft,
    this.isExpired = false,
    this.devicesUsed,
    this.devicesLimit,
  });

  final int? daysLeft;
  final bool isExpired;
  final int? devicesUsed;
  final int? devicesLimit;

  double _daysRatio(int days) {
    if (days <= 0) return 0;
    final base = days > 200
        ? 365.0
        : days > 100
        ? 180.0
        : days > 35
        ? 90.0
        : 30.0;
    return (days / base).clamp(0.0, 1.0).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final hasDays = daysLeft != null || isExpired;
    final hasDevices = devicesUsed != null || devicesLimit != null;
    if (!hasDays && !hasDevices) return const SizedBox.shrink();

    final cs = context.colorScheme;
    final d = daysLeft ?? 0;
    final lowDays = isExpired || d <= 3;

    final daysWidget = hasDays
        ? _MiniMeterTile(
            label: 'Срок',
            value: isExpired ? 'Истекла' : '$d дн.',
            valueColor: lowDays ? cs.error : cs.onSurface,
            ratio: isExpired ? 0.0 : _daysRatio(d),
            colors: lowDays
                ? const [Color(0xFFF97316), Color(0xFFEF4444)]
                : const [Color(0xFF18B86A), Color(0xFF34D399)],
          )
        : null;

    final used = devicesUsed ?? 0;
    final limit = devicesLimit;
    final devFull = limit != null && limit > 0 && used >= limit;
    final devRatio = (limit != null && limit > 0)
        ? (used / limit).clamp(0.0, 1.0).toDouble()
        : (used > 0 ? 1.0 : 0.0);
    final devValue = (limit != null && limit > 0) ? '$used / $limit' : '$used';

    final devicesWidget = hasDevices
        ? _MiniMeterTile(
            label: 'Устройства',
            value: devValue,
            valueColor: devFull ? luckySemanticAmber(context) : cs.onSurface,
            ratio: devRatio,
            colors: devFull
                ? const [Color(0xFFEAB308), Color(0xFFF97316)]
                : const [Color(0xFF38BDF8), Color(0xFF22D3EE)],
          )
        : null;

    if (daysWidget != null && devicesWidget != null) {
      return Row(
        children: [
          Expanded(child: daysWidget),
          const SizedBox(width: 8),
          Expanded(child: devicesWidget),
        ],
      );
    }
    return daysWidget ?? devicesWidget!;
  }
}

class _MiniMeterTile extends StatelessWidget {
  const _MiniMeterTile({
    required this.label,
    required this.value,
    required this.valueColor,
    required this.ratio,
    required this.colors,
  });

  final String label;
  final String value;
  final Color valueColor;
  final double ratio;
  final List<Color> colors;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: cs.onSurface.withValues(alpha: 0.045),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                label,
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(color: cs.onSurfaceVariant),
              ),
              const Spacer(),
              Text(
                value,
                style: AppTextStyle.caption1
                    .of(context, emphasized: true)
                    .copyWith(color: valueColor),
              ),
            ],
          ),
          const SizedBox(height: 6),
          LuckyGradientBar(value: ratio, colors: colors, height: 5),
        ],
      ),
    );
  }
}

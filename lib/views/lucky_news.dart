import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/services/lucky_api.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

class LuckyNewsView extends StatefulWidget {
  const LuckyNewsView({super.key});

  @override
  State<LuckyNewsView> createState() => _LuckyNewsViewState();
}

class _LuckyNewsViewState extends State<LuckyNewsView> {
  final _api = LuckyApiClient.instance;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    if (mounted) setState(() => _loading = true);
    await _api.refreshNews();
    await _api.markAllNewsSeen();
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _openUrl(String url) async {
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

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    return CommonScaffold(
      title: 'Акции и конкурсы',
      isLoading: _loading,
      iconActions: [
        IconButtonData(
          glyph: AppGlyphs.refresh,
          tooltip: 'Обновить',
          onPressed: _loading ? null : () => unawaited(_refresh()),
        ),
      ],
      body: ValueListenableBuilder<List<LuckyNewsItem>>(
        valueListenable: _api.newsNotifier,
        builder: (context, items, _) {
          if (_loading && items.isEmpty) {
            return const Center(child: CircularProgressIndicator());
          }
          if (items.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    GlyphIcon(
                      AppGlyphs.sparkle,
                      size: 40,
                      color: cs.onSurfaceVariant,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Активных конкурсов и акций пока нет',
                      textAlign: TextAlign.center,
                      style: AppTextStyle.headline.of(context),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Загляните позже или следите за новостями в @luckyinternetbot.',
                      textAlign: TextAlign.center,
                      style: AppTextStyle.footnote.of(context).copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 16),
                    OutlinedButton(
                      onPressed: () => unawaited(_openUrl(luckyBotUrl)),
                      child: const Text('Открыть @luckyinternetbot'),
                    ),
                  ],
                ),
              ),
            );
          }

          return ListView.separated(
            padding: EdgeInsets.fromLTRB(
              16,
              context.contentTopPadding + 8,
              16,
              32 + context.bottomInset,
            ),
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(height: 12),
            itemBuilder: (context, index) {
              final item = items[index];
              return _NewsCard(
                item: item,
                onAction: item.actionUrl != null
                    ? () => unawaited(_openUrl(item.actionUrl!))
                    : null,
              );
            },
          );
        },
      ),
    );
  }
}

class _NewsCard extends StatelessWidget {
  const _NewsCard({required this.item, this.onAction});

  final LuckyNewsItem item;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: item.pinned
              ? cs.primary.withValues(alpha: 0.5)
              : cs.outlineVariant.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (item.imageUrl != null && item.imageUrl!.isNotEmpty)
            AspectRatio(
              aspectRatio: 16 / 8,
              child: Image.network(
                item.imageUrl!,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (item.badge != null || item.date != null) ...[
                  Row(
                    children: [
                      if (item.badge != null)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: cs.primary.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            item.badge!,
                            style: AppTextStyle.caption1
                                .of(context, emphasized: true)
                                .copyWith(color: cs.primary),
                          ),
                        ),
                      const Spacer(),
                      if (item.date != null)
                        Text(
                          item.date!,
                          style: AppTextStyle.caption1.of(context).copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                ],
                Text(
                  item.title,
                  style: AppTextStyle.headline.of(context, emphasized: true),
                ),
                const SizedBox(height: 6),
                Text(
                  item.body,
                  style: AppTextStyle.subheadline.of(context).copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
                if (onAction != null) ...[
                  const SizedBox(height: 14),
                  if (item.pinned)
                    FilledButton(
                      onPressed: onAction,
                      child: Text(item.actionLabel ?? 'Подробнее'),
                    )
                  else
                    OutlinedButton(
                      onPressed: onAction,
                      child: Text(item.actionLabel ?? 'Подробнее'),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

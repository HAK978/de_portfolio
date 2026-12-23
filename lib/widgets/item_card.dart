import 'package:flutter/material.dart';

import '../models/cs2_item.dart';
import '../services/case_pool.dart';
import '../theme/app_theme.dart';
import 'price_change_badge.dart';

/// A card displaying an inventory item in a list.
///
/// Shows the item image, name, quantity (if > 1), price, and the change over
/// [period].
/// The left border is colored by the item's rarity.
///
/// Performance notes:
/// - Uses Image.network instead of CachedNetworkImage (much lighter widget)
/// - Clip.hardEdge instead of antiAlias (cheaper GPU operation)
/// - RepaintBoundary isolates each card's paint layer
/// - Fixed-size SizedBox for image prevents layout shifts
class ItemCard extends StatelessWidget {
  final CS2Item item;
  final PricePeriod period;
  final VoidCallback? onTap;

  const ItemCard({
    super.key,
    required this.item,
    this.period = PricePeriod.day,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final rarityColor = CS2Colors.fromRarity(item.rarity);

    return RepaintBoundary(
      child: Card(
        clipBehavior: Clip.hardEdge,
        child: InkWell(
          onTap: onTap,
          child: Container(
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: rarityColor, width: 3)),
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  // Item image with drop-pool corner dot for containers
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      SizedBox(
                        width: 64,
                        height: 48,
                        child: Image.network(
                          item.imageUrl,
                          fit: BoxFit.contain,
                          // Decode at ~4x display size for crisp images on
                          // hi-DPI screens (S24 Ultra is ~3.5x DPR).
                          cacheWidth: 256,
                          cacheHeight: 192,
                          errorBuilder: (_, _, _) => const Icon(
                            Icons.broken_image,
                            color: Colors.white24,
                            size: 20,
                          ),
                          // Show nothing while loading — avoids placeholder rebuilds
                          loadingBuilder: (context, child, loadingProgress) {
                            if (loadingProgress == null) return child;
                            return const SizedBox.shrink();
                          },
                        ),
                      ),
                      // Drop-pool dot for cases — green = active drop,
                      // gray = discontinued. Hidden for non-case items
                      // (skins, capsules, packages, agents, etc).
                      Builder(builder: (ctx) {
                        final status = classifyContainer(
                          marketHashName: item.marketHashName,
                          weaponType: item.weaponType,
                        );
                        if (status == CaseDropStatus.notApplicable) {
                          return const SizedBox.shrink();
                        }
                        final dotColor = status == CaseDropStatus.activeDrop
                            ? Colors.greenAccent
                            : Colors.grey;
                        return Positioned(
                          top: -2,
                          right: -2,
                          child: Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                              color: dotColor,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: Theme.of(ctx).colorScheme.surface,
                                width: 2,
                              ),
                            ),
                          ),
                        );
                      }),
                    ],
                  ),
                  const SizedBox(width: 12),

                  // Name + quantity
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.name,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 14,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          [
                            if (item.isStatTrak) 'StatTrak\u2122',
                            if (item.floatValue != null)
                              item.floatValue!.toStringAsFixed(5)
                            else if (item.wear != null)
                              item.wear!,
                            if (item.quantity > 1) '\u00d7${item.quantity}',
                          ].join(' \u2022 '),
                          style: TextStyle(
                            color: Colors.grey[400],
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Price + change
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        item.currentPrice > 0
                            ? '\$${item.currentPrice.toStringAsFixed(2)}'
                            : '—',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                          color: item.currentPrice > 0 ? null : Colors.grey[600],
                        ),
                      ),
                      if (item.csfloatPrice != null) ...[
                        const SizedBox(height: 2),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '\$${item.csfloatPrice!.toStringAsFixed(2)}',
                              style: TextStyle(
                                color: Colors.blueAccent[100],
                                fontSize: 11,
                              ),
                            ),
                            if (item.currentPrice > 0) ...[
                              const SizedBox(width: 4),
                              Text(
                                item.csfloatPrice! < item.currentPrice
                                    ? '-${((1 - item.csfloatPrice! / item.currentPrice) * 100).toStringAsFixed(0)}%'
                                    : '+${((item.csfloatPrice! / item.currentPrice - 1) * 100).toStringAsFixed(0)}%',
                                style: TextStyle(
                                  color: item.csfloatPrice! < item.currentPrice
                                      ? Colors.greenAccent
                                      : Colors.redAccent,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                      if (item.currentPrice > 0) ...[
                        const SizedBox(height: 4),
                        PriceChangeBadge(percentage: item.changeOver(period)),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

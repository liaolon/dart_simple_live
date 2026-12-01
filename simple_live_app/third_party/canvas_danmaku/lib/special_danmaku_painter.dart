import 'dart:math';

import 'package:flutter/material.dart';

import 'models/danmaku_content_item.dart';
import 'models/danmaku_item.dart';

/// 高级弹幕绘制器（性能改造版）。
///
/// 与上游 0.2.7 的差异：去掉 PictureRecorder 批量路径，
/// 时间从共享 Stopwatch 读取（build 不会刷新 tick），
/// 由 repaint Listenable 驱动重绘。
class SpecialDanmakuPainter extends CustomPainter {
  final List<DanmakuItem> specialDanmakuItems;
  final double fontSize;
  final int fontWeight;
  final bool running;
  final Stopwatch stopwatch;

  SpecialDanmakuPainter({
    required Listenable repaint,
    required this.specialDanmakuItems,
    required this.fontSize,
    required this.fontWeight,
    required this.running,
    required this.stopwatch,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    if (specialDanmakuItems.isEmpty) return;
    final tick = stopwatch.elapsedMilliseconds;
    for (final item in specialDanmakuItems) {
      final elapsed = tick - item.creationTime;
      final content = item.content as SpecialDanmakuContentItem;
      if (elapsed >= 0 && elapsed < content.duration) {
        _paintSpecialDanmaku(canvas, content, size, elapsed);
      }
    }
  }

  void _paintSpecialDanmaku(
      Canvas canvas, SpecialDanmakuContentItem item, Size size, int elapsed) {
    final alpha = item.alphaTween?.transform(elapsed / item.duration) ??
        item.color.opacity;
    final color =
        item.alphaTween == null ? item.color : item.color.withOpacity(alpha);

    if (color != item.painterCache?.text?.style?.color) {
      item.painterCache!.text = TextSpan(
        text: item.text,
        style: TextStyle(
          color: color,
          fontSize: item.fontSize,
          fontWeight: FontWeight.values[fontWeight],
          shadows: item.hasStroke
              ? [Shadow(color: Colors.black.withOpacity(alpha), blurRadius: 2)]
              : null,
        ),
      );
      item.painterCache!.layout();
    }

    late double dx, dy;
    if (elapsed > item.translationStartDelay) {
      final translateProgress = item.easingType.transform(min(1.0,
          (elapsed - item.translationStartDelay) / item.translationDuration));

      double getOffset(Tween<double> tween) => tween is ConstantTween
          ? tween.begin!
          : tween.transform(translateProgress);

      dx = getOffset(item.translateXTween) * size.width;
      dy = getOffset(item.translateYTween) * size.height;
    } else {
      dx = item.translateXTween.begin! * size.width;
      dy = item.translateYTween.begin! * size.height;
    }

    if (item.matrix != null) {
      canvas.save();
      canvas.translate(dx, dy);
      canvas.transform(item.matrix!.storage);
      item.painterCache!.paint(canvas, Offset.zero);
      canvas.restore();
    } else {
      item.painterCache!.paint(canvas, Offset(dx, dy));
    }
  }

  @override
  bool shouldRepaint(covariant SpecialDanmakuPainter oldDelegate) {
    return oldDelegate.fontSize != fontSize ||
        oldDelegate.fontWeight != fontWeight;
  }
}

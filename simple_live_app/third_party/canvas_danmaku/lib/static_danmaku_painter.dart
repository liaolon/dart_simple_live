import 'package:flutter/material.dart';

import 'models/danmaku_item.dart';
import 'utils/utils.dart';

/// 顶部/底部静态弹幕绘制器（性能改造版）。
///
/// 与上游 0.2.7 的差异：改为 repaint Listenable 驱动，
/// 且 shouldRepaint 只在必要参数变化时返回 true，避免每帧重绘。
class StaticDanmakuPainter extends CustomPainter {
  final List<DanmakuItem> topDanmakuItems;
  final List<DanmakuItem> buttomDanmakuItems;
  final double fontSize;
  final int fontWeight;
  final bool showStroke;
  final double danmakuHeight;

  final Paint selfSendPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.5
    ..color = Colors.green;

  StaticDanmakuPainter({
    required Listenable repaint,
    required this.topDanmakuItems,
    required this.buttomDanmakuItems,
    required this.fontSize,
    required this.fontWeight,
    required this.showStroke,
    required this.danmakuHeight,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    for (final item in topDanmakuItems) {
      item.xPosition = (size.width - item.width) / 2;
      item.paragraph ??= Utils.generateParagraph(
          item.content, size.width, fontSize, fontWeight);

      if (showStroke) {
        item.strokeParagraph ??= Utils.generateStrokeParagraph(
            item.content, size.width, fontSize, fontWeight);
        canvas.drawParagraph(
            item.strokeParagraph!, Offset(item.xPosition, item.yPosition));
      }

      if (item.content.selfSend) {
        canvas.drawRect(
            Offset(item.xPosition, item.yPosition).translate(-2, 2) &
                (Size(item.width, item.height) + const Offset(4, 0)),
            selfSendPaint);
      }

      canvas.drawParagraph(
          item.paragraph!, Offset(item.xPosition, item.yPosition));
    }

    for (final item in buttomDanmakuItems) {
      item.xPosition = (size.width - item.width) / 2;
      final y = size.height - item.yPosition - danmakuHeight;
      item.paragraph ??= Utils.generateParagraph(
          item.content, size.width, fontSize, fontWeight);

      if (showStroke) {
        item.strokeParagraph ??= Utils.generateStrokeParagraph(
            item.content, size.width, fontSize, fontWeight);
        canvas.drawParagraph(item.strokeParagraph!, Offset(item.xPosition, y));
      }

      if (item.content.selfSend) {
        canvas.drawRect(
            Offset(item.xPosition, y).translate(-2, 2) &
                (Size(item.width, item.height) + const Offset(4, 0)),
            selfSendPaint);
      }

      canvas.drawParagraph(item.paragraph!, Offset(item.xPosition, y));
    }
  }

  @override
  bool shouldRepaint(covariant StaticDanmakuPainter oldDelegate) {
    return oldDelegate.showStroke != showStroke ||
        oldDelegate.fontSize != fontSize ||
        oldDelegate.fontWeight != fontWeight;
  }
}

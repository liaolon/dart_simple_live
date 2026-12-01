import 'package:flutter/material.dart';

import 'models/danmaku_item.dart';
import 'utils/utils.dart';

/// 滚动弹幕绘制器（性能改造版）。
///
/// 与上游 0.2.7 的差异：
/// 1. 位置按「创建时刻 + 绝对时间」计算，不再逐帧累加位移。
///    上游的累加写法在掉帧时会丢位移、恢复时又靠时间差补回来，
///    视觉上就是「卡一下再猛跳」，绝对定位天然没有这个问题。
/// 2. 去掉上游在弹幕数 > 10 时启用 PictureRecorder 的「批量绘制」路径：
///    每帧录制一个 Picture 再 drawPicture 只会多一层开销，并不更快。
/// 3. 由 repaint Listenable 驱动重绘，不再每帧重建 widget。
class ScrollDanmakuPainter extends CustomPainter {
  final List<DanmakuItem> scrollDanmakuItems;
  final int danmakuDurationInSeconds;
  final double fontSize;
  final int fontWeight;
  final bool showStroke;
  final double danmakuHeight;
  final bool running;
  final Stopwatch stopwatch;

  final double totalDuration;

  final Paint selfSendPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.5
    ..color = Colors.green;

  ScrollDanmakuPainter({
    required Listenable repaint,
    required this.scrollDanmakuItems,
    required this.danmakuDurationInSeconds,
    required this.fontSize,
    required this.fontWeight,
    required this.showStroke,
    required this.danmakuHeight,
    required this.running,
    required this.stopwatch,
  })  : totalDuration = danmakuDurationInSeconds * 1000.0,
        super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    if (scrollDanmakuItems.isEmpty) return;

    final tick = stopwatch.elapsedMilliseconds;
    final width = size.width;
    if (totalDuration <= 0) return;

    for (final item in scrollDanmakuItems) {
      final elapsed = tick - item.creationTime;
      final progress = elapsed <= 0 ? 0.0 : elapsed / totalDuration;
      final travel = width + item.width;
      final x = width - progress * travel;
      item.xPosition = x;

      if (x <= -item.width || x >= width) {
        continue;
      }

      item.paragraph ??=
          Utils.generateParagraph(item.content, width, fontSize, fontWeight);

      if (showStroke) {
        item.strokeParagraph ??= Utils.generateStrokeParagraph(
            item.content, width, fontSize, fontWeight);
        canvas.drawParagraph(item.strokeParagraph!, Offset(x, item.yPosition));
      }

      if (item.content.selfSend) {
        canvas.drawRect(
            Offset(x, item.yPosition).translate(-2, 2) &
                (Size(item.width, item.height) + const Offset(4, 0)),
            selfSendPaint);
      }

      canvas.drawParagraph(item.paragraph!, Offset(x, item.yPosition));
    }
  }

  @override
  bool shouldRepaint(covariant ScrollDanmakuPainter oldDelegate) {
    return oldDelegate.showStroke != showStroke ||
        oldDelegate.fontSize != fontSize ||
        oldDelegate.fontWeight != fontWeight ||
        oldDelegate.danmakuDurationInSeconds != danmakuDurationInSeconds;
  }
}

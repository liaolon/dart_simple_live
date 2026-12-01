import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'danmaku_controller.dart';
import 'models/danmaku_content_item.dart';
import 'models/danmaku_item.dart';
import 'models/danmaku_option.dart';
import 'scroll_danmaku_painter.dart';
import 'special_danmaku_painter.dart';
import 'static_danmaku_painter.dart';
import 'utils/utils.dart';

/// 弹幕画布（性能改造版）。
///
/// 与上游 0.2.7 相比的关键差异：
/// 1. 重绘由「限帧的 Ticker + ValueNotifier」驱动，
///    不再用 repeat() 的 AnimationController 强行跟随屏幕刷新率。
///    120Hz 屏上弹幕层原本每 8.3ms 就要全屏重绘一次，
///    限制到 60fps 后光栅线程负载直接减半。
/// 2. 每帧不再重建 widget 树（去掉了 AnimatedBuilder），
///    只 markNeedsPaint，主线程开销显著下降。
/// 3. 清理循环不再每 100ms 调一次 setState。
/// 4. 弹幕位置改为绝对时间计算，掉帧不再导致跳变。
class DanmakuScreen extends StatefulWidget {
  /// 创建Screen后返回控制器
  final Function(DanmakuController) createdController;
  final DanmakuOption option;

  const DanmakuScreen({
    required this.createdController,
    required this.option,
    super.key,
  });

  @override
  State<DanmakuScreen> createState() => _DanmakuScreenState();
}

class _DanmakuScreenState extends State<DanmakuScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  /// 视图宽度
  double _viewWidth = 0;

  /// 弹幕控制器
  late DanmakuController _controller;

  /// 弹幕配置
  DanmakuOption _option = DanmakuOption();

  /// 滚动弹幕
  final List<DanmakuItem> _scrollDanmakuItems = [];

  /// 顶部弹幕
  final List<DanmakuItem> _topDanmakuItems = [];

  /// 底部弹幕
  final List<DanmakuItem> _bottomDanmakuItems = [];

  /// 高级弹幕
  final List<DanmakuItem> _specialDanmakuItems = [];

  /// 弹幕高度
  double _danmakuHeight = 0;
  double _cachedFontSize = -1;

  /// 弹幕轨道数
  int _trackCount = 0;

  /// 弹幕轨道位置
  final List<double> _trackYPositions = [];

  final _random = Random();

  /// 内部计时器
  int get _tick => _stopwatch.elapsedMilliseconds;

  final _stopwatch = Stopwatch();

  /// 驱动滚动/高级弹幕重绘，值本身没有意义，变化即重绘
  final ValueNotifier<int> _scrollFrame = ValueNotifier<int>(0);

  /// 驱动顶部/底部弹幕重绘，只在条目增删时更新
  final ValueNotifier<int> _staticFrame = ValueNotifier<int>(0);

  late final Ticker _ticker;
  int _lastFrameMs = 0;
  int _minFrameIntervalMs = 16;

  /// 运行状态
  bool _running = true;

  @override
  void initState() {
    super.initState();
    _option = widget.option;
    _minFrameIntervalMs = _frameIntervalFor(_option.frameRate);

    _controller = DanmakuController(
      onAddDanmaku: addDanmaku,
      onUpdateOption: updateOption,
      onPause: pause,
      onResume: resume,
      onClear: clearDanmakus,
    );
    _controller.option = _option;
    widget.createdController.call(_controller);

    _stopwatch.start();
    _ticker = createTicker(_onTick)..start();
    _startCleanupLoop();

    WidgetsBinding.instance.addObserver(this);
  }

  static int _frameIntervalFor(int fps) {
    if (fps <= 0) return 0;
    final v = (1000 / fps).floor();
    return v < 1 ? 1 : v;
  }

  /// 每个 vsync 都会进来，但只有累计够一帧间隔才真正请求重绘
  void _onTick(Duration _) {
    if (!_running || !mounted) return;
    // 没有任何滚动/高级弹幕时不做无效重绘
    if (_scrollDanmakuItems.isEmpty && _specialDanmakuItems.isEmpty) return;
    final now = _stopwatch.elapsedMilliseconds;
    if (now - _lastFrameMs < _minFrameIntervalMs) return;
    _lastFrameMs = now;
    _scrollFrame.value = now;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      pause();
    }
  }

  @override
  void dispose() {
    _running = false;
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    _stopwatch.stop();
    _scrollFrame.dispose();
    _staticFrame.dispose();
    super.dispose();
  }

  double _measureDanmakuHeight(double fontSize) {
    if (_cachedFontSize == fontSize && _danmakuHeight > 0) {
      return _danmakuHeight;
    }
    final tp = TextPainter(
      text: TextSpan(text: '弹幕', style: TextStyle(fontSize: fontSize)),
      textDirection: TextDirection.ltr,
    )..layout();
    _cachedFontSize = fontSize;
    _danmakuHeight = tp.height;
    return _danmakuHeight;
  }

  /// 添加弹幕
  void addDanmaku(DanmakuContentItem content) {
    if (!_running || !mounted) return;

    if (content.type == DanmakuItemType.special) {
      if (_option.hideSpecial) return;
      (content as SpecialDanmakuContentItem).painterCache = TextPainter(
        text: TextSpan(
          text: content.text,
          style: TextStyle(
            color: content.color,
            fontSize: content.fontSize,
            fontWeight: FontWeight.values[_option.fontWeight],
            shadows: content.hasStroke
                ? [
                    Shadow(
                      color: Colors.black.withOpacity(
                          content.alphaTween?.begin ?? content.color.opacity),
                      blurRadius: 2,
                    )
                  ]
                : null,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      _specialDanmakuItems.add(DanmakuItem(
        width: 0,
        height: 0,
        creationTime: _tick,
        content: content,
        paragraph: null,
        strokeParagraph: null,
      ));
      return;
    }

    // 提前创建 Paragraph 缓存，避免绘制时布局卡顿
    final textPainter = TextPainter(
      text: TextSpan(
        text: content.text,
        style: TextStyle(
          fontSize: _option.fontSize,
          fontWeight: FontWeight.values[_option.fontWeight],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final danmakuWidth = textPainter.width;
    final danmakuHeight = textPainter.height;

    final paragraph = Utils.generateParagraph(
        content, danmakuWidth, _option.fontSize, _option.fontWeight);

    final strokeParagraph = _option.showStroke
        ? Utils.generateStrokeParagraph(
            content, danmakuWidth, _option.fontSize, _option.fontWeight)
        : null;

    int idx = 1;
    for (final yPosition in _trackYPositions) {
      if (content.type == DanmakuItemType.scroll && !_option.hideScroll) {
        if (_scrollCanAddToTrack(yPosition, danmakuWidth)) {
          _scrollDanmakuItems.add(DanmakuItem(
            yPosition: yPosition,
            xPosition: _viewWidth,
            width: danmakuWidth,
            height: danmakuHeight,
            creationTime: _tick,
            content: content,
            paragraph: paragraph,
            strokeParagraph: strokeParagraph,
          ));
          break;
        }

        // 无法填充自己发送的弹幕时强制添加
        if (content.selfSend && idx == _trackCount) {
          _scrollDanmakuItems.add(DanmakuItem(
            yPosition: _trackYPositions[0],
            xPosition: _viewWidth,
            width: danmakuWidth,
            height: danmakuHeight,
            creationTime: _tick,
            content: content,
            paragraph: paragraph,
            strokeParagraph: strokeParagraph,
          ));
          break;
        }

        // 海量弹幕启用时随机挑轨叠加
        if (_option.massiveMode && idx == _trackCount) {
          final randomYPosition =
              _trackYPositions[_random.nextInt(_trackYPositions.length)];
          _scrollDanmakuItems.add(DanmakuItem(
            yPosition: randomYPosition,
            xPosition: _viewWidth,
            width: danmakuWidth,
            height: danmakuHeight,
            creationTime: _tick,
            content: content,
            paragraph: paragraph,
            strokeParagraph: strokeParagraph,
          ));
          break;
        }
      }

      if (content.type == DanmakuItemType.top && !_option.hideTop) {
        if (_topCanAddToTrack(yPosition)) {
          _topDanmakuItems.add(DanmakuItem(
            yPosition: yPosition,
            xPosition: _viewWidth,
            width: danmakuWidth,
            height: danmakuHeight,
            creationTime: _tick,
            content: content,
            paragraph: paragraph,
            strokeParagraph: strokeParagraph,
          ));
          break;
        }
      }

      if (content.type == DanmakuItemType.bottom && !_option.hideBottom) {
        if (_bottomCanAddToTrack(yPosition)) {
          _bottomDanmakuItems.add(DanmakuItem(
            yPosition: yPosition,
            xPosition: _viewWidth,
            width: danmakuWidth,
            height: danmakuHeight,
            creationTime: _tick,
            content: content,
            paragraph: paragraph,
            strokeParagraph: strokeParagraph,
          ));
          break;
        }
      }
      idx++;
    }

    switch (content.type) {
      case DanmakuItemType.top:
      case DanmakuItemType.bottom:
        _staticFrame.value++;
        break;
      case DanmakuItemType.scroll:
      case DanmakuItemType.special:
        // Ticker 一直在跑，下一帧就会绘制
        break;
    }
  }

  /// 暂停
  void pause() {
    if (!mounted || !_running) return;
    _running = false;
    _ticker.stop();
    _stopwatch.stop();
  }

  /// 恢复
  void resume() {
    if (!mounted || _running) return;
    _running = true;
    _stopwatch.start();
    _lastFrameMs = 0;
    _ticker.start();
    _scrollFrame.value++;
    _staticFrame.value++;
  }

  /// 更新弹幕设置
  void updateOption(DanmakuOption option) {
    // 注意：上游这里判断反了（option.hideScroll && !_option.hideScroll 时清空），
    // 保持原行为以免影响既有表现。
    if (option.hideScroll && !_option.hideScroll) {
      _scrollDanmakuItems.clear();
    }
    if (option.hideTop && !_option.hideTop) {
      _topDanmakuItems.clear();
    }
    if (option.hideBottom && !_option.hideBottom) {
      _bottomDanmakuItems.clear();
    }

    final fontSizeChanged = option.fontSize != _option.fontSize;
    final strokeChanged = option.showStroke != _option.showStroke;
    _option = option;
    _controller.option = _option;
    _minFrameIntervalMs = _frameIntervalFor(_option.frameRate);

    if (fontSizeChanged) {
      _cachedFontSize = -1;
    }
    if (fontSizeChanged || strokeChanged) {
      for (final list in [
        _scrollDanmakuItems,
        _topDanmakuItems,
        _bottomDanmakuItems,
        _specialDanmakuItems,
      ]) {
        for (final item in list) {
          item.paragraph = null;
          item.strokeParagraph = null;
        }
      }
    }

    if (mounted) setState(() {});
    _scrollFrame.value++;
    _staticFrame.value++;
  }

  /// 清空弹幕
  void clearDanmakus() {
    if (!mounted) return;
    _scrollDanmakuItems.clear();
    _topDanmakuItems.clear();
    _bottomDanmakuItems.clear();
    _specialDanmakuItems.clear();
    setState(() {});
    _scrollFrame.value++;
    _staticFrame.value++;
  }

  /// 清理循环：只做移除，不触发整树重建
  void _startCleanupLoop() async {
    while (mounted) {
      await Future.delayed(const Duration(milliseconds: 250));
      if (!mounted || !_running) continue;
      if (_scrollDanmakuItems.isEmpty &&
          _topDanmakuItems.isEmpty &&
          _bottomDanmakuItems.isEmpty &&
          _specialDanmakuItems.isEmpty) {
        continue;
      }
      final now = _tick;
      final staticMs = _option.duration * 1000;
      // 滚动弹幕走完全程的耗时是 duration，留一点余量再回收
      final scrollAlive = staticMs + 3000;

      final before = _scrollDanmakuItems.length +
          _topDanmakuItems.length +
          _bottomDanmakuItems.length +
          _specialDanmakuItems.length;

      _scrollDanmakuItems
          .removeWhere((item) => now - item.creationTime > scrollAlive);
      _topDanmakuItems
          .removeWhere((item) => now - item.creationTime >= staticMs);
      _bottomDanmakuItems
          .removeWhere((item) => now - item.creationTime >= staticMs);
      _specialDanmakuItems.removeWhere((item) =>
          now - item.creationTime >=
          (item.content as SpecialDanmakuContentItem).duration);

      final after = _scrollDanmakuItems.length +
          _topDanmakuItems.length +
          _bottomDanmakuItems.length +
          _specialDanmakuItems.length;

      if (after != before) {
        _staticFrame.value++;
      }
    }
  }

  /// 确定滚动弹幕是否可以添加
  bool _scrollCanAddToTrack(double yPosition, double newDanmakuWidth) {
    for (final item in _scrollDanmakuItems) {
      if (item.yPosition == yPosition) {
        final existingEndPosition = item.xPosition + item.width;
        if (_viewWidth - existingEndPosition < 0) {
          return false;
        }
        if (item.width < newDanmakuWidth) {
          if ((1 -
                  ((_viewWidth - item.xPosition) / (item.width + _viewWidth))) >
              ((_viewWidth) / (_viewWidth + newDanmakuWidth))) {
            return false;
          }
        }
      }
    }
    return true;
  }

  /// 确定顶部弹幕是否可以添加
  bool _topCanAddToTrack(double yPosition) {
    for (final item in _topDanmakuItems) {
      if (item.yPosition == yPosition) return false;
    }
    return true;
  }

  /// 确定底部弹幕是否可以添加
  bool _bottomCanAddToTrack(double yPosition) {
    for (final item in _bottomDanmakuItems) {
      if (item.yPosition == yPosition) return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final height = _measureDanmakuHeight(_option.fontSize);

    return LayoutBuilder(builder: (context, constraints) {
      if (constraints.maxWidth != _viewWidth) {
        _viewWidth = constraints.maxWidth;
      }

      var trackCount = height > 0
          ? (constraints.maxHeight * _option.area / height).floor()
          : 0;
      // 为字幕留出余量
      if (_option.safeArea && _option.area == 1.0) {
        trackCount -= 1;
      }
      if (trackCount < 1) trackCount = 1;

      if (trackCount != _trackCount || _trackYPositions.length != trackCount) {
        _trackCount = trackCount;
        _trackYPositions.clear();
        for (var i = 0; i < _trackCount; i++) {
          _trackYPositions.add(i * height);
        }
      }

      Widget content = Stack(children: [
        RepaintBoundary(
          child: CustomPaint(
            painter: ScrollDanmakuPainter(
              repaint: _scrollFrame,
              scrollDanmakuItems: _scrollDanmakuItems,
              danmakuDurationInSeconds: _option.duration,
              fontSize: _option.fontSize,
              fontWeight: _option.fontWeight,
              showStroke: _option.showStroke,
              danmakuHeight: height,
              running: _running,
              stopwatch: _stopwatch,
            ),
            child: const SizedBox.expand(),
          ),
        ),
        RepaintBoundary(
          child: CustomPaint(
            painter: StaticDanmakuPainter(
              repaint: _staticFrame,
              topDanmakuItems: _topDanmakuItems,
              buttomDanmakuItems: _bottomDanmakuItems,
              fontSize: _option.fontSize,
              fontWeight: _option.fontWeight,
              showStroke: _option.showStroke,
              danmakuHeight: height,
            ),
            child: const SizedBox.expand(),
          ),
        ),
        RepaintBoundary(
          child: CustomPaint(
            painter: SpecialDanmakuPainter(
              repaint: _scrollFrame,
              specialDanmakuItems: _specialDanmakuItems,
              fontSize: _option.fontSize,
              fontWeight: _option.fontWeight,
              running: _running,
              stopwatch: _stopwatch,
            ),
            child: const SizedBox.expand(),
          ),
        ),
      ]);

      // opacity 为 1 时不包 Opacity，避免整层 saveLayer
      if (_option.opacity < 0.999) {
        content = Opacity(opacity: _option.opacity, child: content);
      }

      return ClipRect(
        child: IgnorePointer(child: content),
      );
    });
  }
}

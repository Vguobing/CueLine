import 'dart:math' as math;

import 'package:material_ui/material_ui.dart' hide TextAlign;

import '../app/theme.dart';
import 'line_breaker.dart';
import 'prompter_view_model.dart';

/// 提词画布（Flutter 版，对应 iOS `PrompterCanvasView`）：
/// - 原生跟手拖动 + 惯性 + 回弹（`ListView` + `BouncingScrollPhysics`）
/// - 自绘文字（`CustomPainter`，只画当前状态需要的行；米金锚点条 / 已读灰 / 未读白 / 阅读行黑）
/// - 上下双向渐隐（顶部 7.5%，底部 20%，挂在视口上不随滚动漂移）
/// - 物理位移（跟读弹簧 / 吸附）由 VM 的 Ticker 逐帧推给本组件（`attachCanvas` 注入 scrollTo）
class PrompterCanvas extends StatefulWidget {
  const PrompterCanvas({super.key, required this.vm});

  final PrompterViewModel vm;

  @override
  State<PrompterCanvas> createState() => _PrompterCanvasState();
}

class _PrompterCanvasState extends State<PrompterCanvas> {
  final ScrollController _controller = ScrollController();
  late final void Function(double) _scrollToHook = _scrollTo;
  final _CanvasTextCache _cache = _CanvasTextCache();
  double? _pendingOffset;
  bool _userScrolling = false;
  bool _applyScheduled = false;

  @override
  void initState() {
    super.initState();
    widget.vm.renderState.addListener(_onRenderState);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.vm.attachCanvas(scrollTo: _scrollToHook);
      if (_pendingOffset != null) _applyPending();
    });
  }

  @override
  void dispose() {
    widget.vm.renderState.removeListener(_onRenderState);
    widget.vm.detachCanvas(_scrollToHook);
    _controller.dispose();
    super.dispose();
  }

  void _onRenderState() {
    // 内容 / 布局变了：重建后把当前物理偏移重新落到滚动视图（防止越界 / 丢位）
    _scheduleApply();
  }

  void _scrollTo(double offset) {
    _pendingOffset = offset;
    _applyPending();
  }

  void _scheduleApply() {
    if (_applyScheduled) return;
    _applyScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _applyScheduled = false;
      if (!mounted) return;
      _applyPending();
    });
  }

  void _applyPending() {
    final target = _pendingOffset;
    if (target == null) return;
    if (!_controller.hasClients) {
      _scheduleApply();
      return;
    }
    final pos = _controller.position;
    final lo = pos.minScrollExtent;
    final hi = pos.maxScrollExtent;
    final clamped = target.isNaN ? lo : target.clamp(lo, hi).toDouble();
    if ((pos.pixels - clamped).abs() > 0.01) {
      _controller.jumpTo(clamped);
    }
  }

  bool _onScrollNotification(ScrollNotification n) {
    if (n is ScrollStartNotification) {
      if (n.dragDetails != null && !_userScrolling) {
        _userScrolling = true;
        widget.vm.userScrollBegan();
      }
    } else if (n is ScrollUpdateNotification) {
      widget.vm.canvasOffsetChanged(n.metrics.pixels);
    } else if (n is ScrollEndNotification) {
      if (_userScrolling) {
        _userScrolling = false;
        widget.vm.userScrollSettled(n.metrics.pixels);
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<PrompterRenderState?>(
      valueListenable: widget.vm.renderState,
      builder: (context, state, _) {
        if (state == null || state.lineTexts.isEmpty) {
          return const SizedBox.expand();
        }
        final contentHeight = math.max(state.contentHeight, 1.0);
        return ClipRect(
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (rect) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color(0x00000000),
                Color(0xFF000000),
                Color(0xFF000000),
                Color(0x00000000),
              ],
              stops: [0.0, 0.075, 0.80, 1.0],
            ).createShader(rect),
            child: NotificationListener<ScrollNotification>(
              onNotification: _onScrollNotification,
              child: ListView(
                controller: _controller,
                physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                padding: EdgeInsets.zero,
                children: [
                  SizedBox(
                    height: contentHeight,
                    width: double.infinity,
                    child: CustomPaint(
                      painter: _PrompterPainter(state: state, cache: _cache),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 每行文字的 TextPainter 缓存（行号 → 颜色变体 0白 / 1灰 / 2黑）；布局变化时整体清空
class _CanvasTextCache {
  final Map<String, TextPainter> _painters = {};
  int? layoutKey;

  void ensureLayout(PrompterRenderState state) {
    final key = Object.hash(
      identityHashCode(state.lineTexts),
      state.fontSize,
      state.lineHeight,
      state.textInsetX,
      state.textAlign,
      state.contentTopPad,
      state.contentBottomPad,
    );
    if (layoutKey != key) {
      layoutKey = key;
      for (final tp in _painters.values) {
        tp.dispose();
      }
      _painters.clear();
    }
  }

  TextPainter line(PrompterRenderState state, int index, int variant) {
    final key = '$index|$variant';
    final hit = _painters[key];
    if (hit != null) return hit;
    final Color color;
    switch (variant) {
      case 2:
        color = CueLineColors.cursorText;
      case 1:
        color = CueLineColors.readText;
      default:
        color = CueLineColors.unreadText;
    }
    final tp = TextPainter(
      text: TextSpan(
        text: state.lineTexts[index],
        style: TextStyle(
          fontSize: state.fontSize,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
      textDirection: TextDirection.ltr,
    );
    tp.layout();
    _painters[key] = tp;
    return tp;
  }
}

class _PrompterPainter extends CustomPainter {
  _PrompterPainter({required this.state, required this.cache});

  final PrompterRenderState state;
  final _CanvasTextCache cache;

  @override
  void paint(Canvas canvas, Size size) {
    final lines = state.lineTexts;
    final lh = state.lineHeight;
    if (lines.isEmpty || lh <= 0) return;
    cache.ensureLayout(state);

    final width = size.width;
    final topPad = state.contentTopPad;
    final inset = math.max(2.0, state.textInsetX);
    final textArea = math.max(1.0, width - inset * 2);
    // 与 LineBreaker 的 4pt 安全边距同口径：折行已排在 textArea−4 内
    final available = math.max(1.0, textArea - 4);

    // ① 米金锚点条（等待/未跟读时压在当前行；宽度贴合该行文字，随对齐方式移动）
    if (state.showBar && state.cursorLine >= 0 && state.cursorLine < lines.length) {
      final textWidth = math.min(available, cache.line(state, state.cursorLine, 2).width);
      final barWidth = math.min(width - 4, math.max(24.0, textWidth + 16));
      final double rawBarX;
      switch (state.textAlign) {
        case PrompterTextAlign.left:
          rawBarX = inset - 8;
        case PrompterTextAlign.center:
          rawBarX = (width - barWidth) / 2;
        case PrompterTextAlign.right:
          rawBarX = width - inset + 8 - barWidth;
      }
      final barX = math.max(2.0, math.min(width - 2 - barWidth, rawBarX));
      final barRect = Rect.fromLTWH(
        barX,
        topPad + state.cursorLine * lh + lh * 0.14,
        barWidth,
        lh * 0.72,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(barRect, const Radius.circular(8)),
        Paint()..color = CueLineColors.anchorBar,
      );
    }

    // ② 文字行（未读白 / 已读灰 / 阅读行黑）
    for (var i = 0; i < lines.length; i++) {
      final int variant;
      if (state.showBar && i == state.cursorLine) {
        variant = 2;
      } else if (i < state.readBoundary) {
        variant = 1;
      } else {
        variant = 0;
      }
      final tp = cache.line(state, i, variant);
      final ascent = tp.computeDistanceToActualBaseline(TextBaseline.alphabetic);
      final descent = tp.height - ascent;
      final lineTop = topPad + i * lh;
      final topY = lineTop + (lh - (ascent + descent)) / 2;

      final lineWidth = tp.width;
      // 超宽行轻微缩字兜底（对齐旧 SwiftUI minimumScaleFactor 0.85）
      final scale = lineWidth > available ? math.max(0.85, available / lineWidth) : 1.0;
      final drawWidth = lineWidth * scale;
      // 对齐：左 / 中 / 右（都限制在 inset...width - inset 的文本区内）
      final double x;
      switch (state.textAlign) {
        case PrompterTextAlign.left:
          x = inset;
        case PrompterTextAlign.center:
          x = inset + (textArea - drawWidth) / 2;
        case PrompterTextAlign.right:
          x = inset + textArea - drawWidth;
      }
      if (scale != 1.0) {
        canvas.save();
        canvas.translate(x, topY);
        canvas.scale(scale, scale);
        tp.paint(canvas, Offset.zero);
        canvas.restore();
      } else {
        tp.paint(canvas, Offset(x, topY));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _PrompterPainter oldDelegate) =>
      oldDelegate.state != state || oldDelegate.cache.layoutKey != cache.layoutKey;
}

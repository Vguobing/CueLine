import 'dart:ui' show ImageFilter;

import 'package:cueline_native/cueline_native.dart';
import 'package:material_ui/material_ui.dart';

import '../app/theme.dart';
import 'native_bridge.dart';
import 'prompter_canvas.dart';
import 'prompter_view_model.dart';
import 'prompter_widgets.dart';

/// 全屏提词台（对应 iOS `StageModeView`，按钮文案「全屏」）：黑底、超大字号显示当前稿，
/// 复用同一套滚动引擎（跟读 / 自动滚动继续生效）。
/// 顶部：中间橙点、右上角收起圆钮；底部：亮度滑杆 + 小工具条（开头/结尾/播放）+ 红色语音跟踪圆钮。
/// 进入时通过 ChromeState 通知根容器隐藏底部固定栏。
class StageModePage extends StatefulWidget {
  const StageModePage({super.key, required this.vm, required this.onExit});

  final PrompterViewModel vm;
  final VoidCallback onExit;

  @override
  State<StageModePage> createState() => _StageModePageState();
}

class _StageModePageState extends State<StageModePage> {
  double _brightness = 0.5;
  // 全屏提词台临时调屏幕亮度（与参照版 StageModeView 一致）：进入时记住原亮度并设到当前值，退出恢复
  double? _savedBrightness;
  bool _nativeBrightness = false;
  bool _layoutScheduled = false;
  Size? _lastSize;
  double? _lastSafeTop;

  @override
  void initState() {
    super.initState();
    if (NativeBridge.available) {
      _nativeBrightness = true;
      CueLineNative.instance.getBrightness().then((v) {
        if (!mounted) return;
        if (v == null) {
          _nativeBrightness = false;
          return;
        }
        _savedBrightness = v;
        final target = v < 0.05 ? 0.05 : v;
        setState(() => _brightness = target);
        CueLineNative.instance.setBrightness(target);
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncLayout();
      widget.vm.startTicking();
    });
  }

  @override
  void dispose() {
    if (_nativeBrightness) {
      final saved = _savedBrightness;
      if (saved != null) CueLineNative.instance.setBrightness(saved);
    }
    super.dispose();
  }

  void _onBrightnessChanged(double v) {
    setState(() => _brightness = v);
    if (_nativeBrightness) CueLineNative.instance.setBrightness(v);
  }

  void _syncLayout() {
    final size = MediaQuery.sizeOf(context);
    final safeTop = ScreenInsets.top(context);
    if (size != _lastSize || safeTop != _lastSafeTop) {
      _lastSize = size;
      _lastSafeTop = safeTop;
      widget.vm.updateLayout(size, safeTop);
    }
  }

  void _scheduleLayoutSync() {
    if (_layoutScheduled) return;
    _layoutScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _layoutScheduled = false;
      if (!mounted) return;
      _syncLayout();
    });
  }

  @override
  Widget build(BuildContext context) {
    _scheduleLayoutSync();
    final vm = widget.vm;
    final safeTop = ScreenInsets.top(context);
    final safeBottom = ScreenInsets.bottom(context);
    final width = MediaQuery.sizeOf(context).width;
    return ColoredBox(
      color: Colors.black,
      child: ListenableBuilder(
        listenable: vm,
        builder: (context, _) {
          return Stack(
            children: [
              // 画布：上下留白（上避开橙点/收起键，下避开亮度滑杆/工具条），与 VM.canvasHeight 同一口径
              Positioned(
                top: vm.stageTopInset,
                left: 0,
                right: 0,
                height: vm.canvasHeight,
                child: PrompterCanvas(vm: vm),
              ),
              // 顶部中间橙点（全屏提词提示）
              Positioned(
                top: safeTop + 8 - 3.5,
                left: width / 2 - 3.5,
                child: Container(
                  width: 7,
                  height: 7,
                  decoration: const BoxDecoration(color: Colors.orange, shape: BoxShape.circle),
                ),
              ),
              // 右上角：收起圆钮（深色玻璃）
              Positioned(
                top: safeTop + 4,
                right: 16,
                width: 42,
                height: 42,
                child: PressableButton(
                  key: const Key('stageClose'),
                  semanticLabel: '退出全屏',
                  onTap: widget.onExit,
                  child: ClipOval(
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                      child: Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.black.withValues(alpha: 0.45),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.12), width: 1),
                        ),
                        alignment: Alignment.center,
                        child: Icon(Icons.close_fullscreen, size: 17, color: Colors.white.withValues(alpha: 0.95)),
                      ),
                    ),
                  ),
                ),
              ),
              // 底部：亮度滑杆 + 小工具条 + 语音跟踪圆钮
              Positioned(
                left: 20,
                right: 20,
                bottom: (safeBottom > 16 ? safeBottom : 16) + 8,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _brightnessBar(),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        _stageToolbar(),
                        const Spacer(),
                        VoiceToggleButton(vm: vm),
                      ],
                    ),
                  ],
                ),
              ),
              if (vm.toast.isNotEmpty)
                Positioned(
                  top: safeTop + 14,
                  left: 0,
                  right: 0,
                  child: Center(child: PrompterToastView(text: vm.toast)),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _stageToolbar() {
    final vm = widget.vm;
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: Colors.white.withValues(alpha: 0.12), width: 1),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ControlKey(
                key: const Key('jumpUp'),
                icon: Icons.vertical_align_top,
                label: '跳到开头',
                onTap: vm.jumpToTop,
              ),
              const SizedBox(width: 2),
              _ControlKey(
                key: const Key('jumpDown'),
                icon: Icons.vertical_align_bottom,
                label: '跳到结尾',
                onTap: vm.jumpToEnd,
              ),
              const SizedBox(width: 2),
              _stagePlayButton(),
            ],
          ),
        ),
      ),
    );
  }

  /// 小工具条播放键（匀速自动滚动；与主界面「更多 → 匀速」同款逻辑）
  Widget _stagePlayButton() {
    final vm = widget.vm;
    final playing = vm.isAutoScrolling;
    final dimmed = !playing && !vm.canScroll;
    return _ControlKey(
      key: const Key('playToggle'),
      icon: playing ? Icons.pause : Icons.play_arrow,
      label: playing ? '暂停' : '播放',
      dimmed: dimmed,
      highlighted: playing,
      onTap: vm.toggleAutoScroll,
    );
  }

  /// 亮度滑杆（M3 只保留界面与状态；M4 接原生屏幕亮度）
  Widget _brightnessBar() {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 360),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: Colors.white.withValues(alpha: 0.12), width: 1),
            ),
            child: Row(
              children: [
                Icon(Icons.brightness_low, size: 14, color: Colors.white.withValues(alpha: 0.8)),
                Expanded(
                  child: SliderTheme(
                    data: SliderThemeData(
                      trackHeight: 4,
                      activeTrackColor: Colors.white.withValues(alpha: 0.95),
                      inactiveTrackColor: Colors.white.withValues(alpha: 0.25),
                      thumbColor: Colors.white,
                      overlayShape: SliderComponentShape.noOverlay,
                      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 9),
                      trackShape: const RoundedRectSliderTrackShape(),
                    ),
                    child: Slider(
                      key: const Key('brightnessSlider'),
                      value: _brightness.clamp(0.05, 1.0),
                      min: 0.05,
                      max: 1.0,
                      onChanged: _onBrightnessChanged,
                    ),
                  ),
                ),
                Icon(Icons.brightness_high, size: 16, color: Colors.white.withValues(alpha: 0.8)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 提词台小工具条的圆键（48×48 触控区）：白 0.95 图标；dimmed 变暗；highlighted = 白 0.18 圆底
class _ControlKey extends StatelessWidget {
  const _ControlKey({
    super.key,
    required this.icon,
    required this.label,
    this.dimmed = false,
    this.highlighted = false,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool dimmed;
  final bool highlighted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return PressableButton(
      semanticLabel: label,
      onTap: dimmed ? null : onTap,
      child: Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.white.withValues(alpha: highlighted ? 0.18 : 0.001),
        ),
        alignment: Alignment.center,
        child: Icon(icon, size: 21, color: Colors.white.withValues(alpha: dimmed ? 0.28 : 0.95)),
      ),
    );
  }
}

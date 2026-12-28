import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app/theme.dart';
import 'prompter_view_model.dart';
import 'recording_facade.dart';

/// 按压反馈：按下去缩到 94%、略变暗，松手回弹（对应 iOS `PressableControlStyle`）
class PressableButton extends StatefulWidget {
  const PressableButton({
    super.key,
    required this.onTap,
    required this.child,
    this.semanticLabel,
    this.semanticValue,
    this.selected,
  });

  final VoidCallback? onTap;
  final Widget child;
  final String? semanticLabel;
  final String? semanticValue;
  final bool? selected;

  @override
  State<PressableButton> createState() => _PressableButtonState();
}

class _PressableButtonState extends State<PressableButton> {
  bool _pressed = false;

  void _setPressed(bool v) {
    if (_pressed == v) return;
    setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    return Semantics(
      button: true,
      enabled: enabled,
      selected: widget.selected,
      label: widget.semanticLabel,
      value: widget.semanticValue,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onTapDown: enabled ? (_) => _setPressed(true) : null,
        onTapUp: enabled ? (_) => _setPressed(false) : null,
        onTapCancel: enabled ? () => _setPressed(false) : null,
        child: AnimatedScale(
          scale: _pressed ? 0.94 : 1.0,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutBack,
          child: AnimatedOpacity(
            opacity: _pressed ? 0.82 : 1.0,
            duration: const Duration(milliseconds: 90),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// 白色胶囊 Toast（QCam 风格）：点语音跟踪等操作后的短提示
class PrompterToastView extends StatelessWidget {
  const PrompterToastView({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Semantics(
        label: text,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.96),
            borderRadius: BorderRadius.circular(999),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.18),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Text(
            text,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: Color(0xE6000000),
            ),
          ),
        ),
      ),
    );
  }
}

/// 五根声波条：语音跟踪开启时随麦克风音量（0…1）实时起伏，静音时低矮；关闭时是静态小波形
class WaveformIcon extends StatelessWidget {
  const WaveformIcon({super.key, this.level = 0, this.active = false});

  final double level; // 0...1 麦克风音量
  final bool active;

  /// 每根条的高度权重：中间高两边低、略错开（像真实波形）
  static const List<double> _weights = [0.50, 0.82, 1.0, 0.72, 0.55];

  double _barHeight(double w) {
    final l = level.clamp(0.0, 1.0);
    if (active) return 4 + w * (2 + 16 * l); // 静音 5~6pt → 最大声约 22pt
    return 4 + w * 10; // 关闭：静态 9~14pt
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 40,
      height: 40,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          for (final w in _weights) ...[
            AnimatedContainer(
              duration: const Duration(milliseconds: 100),
              curve: Curves.easeOut,
              width: 3,
              height: _barHeight(w),
              decoration: BoxDecoration(
                color: active ? Colors.white : const Color.fromARGB(255, 107, 105, 97),
                borderRadius: BorderRadius.circular(1.5),
              ),
            ),
            if (w != _weights.last) const SizedBox(width: 2.6),
          ],
        ],
      ),
    );
  }
}

/// 红色圆形声波按钮（方框内右下角）：红 = 语音跟踪开；米白/灰 = 关。点按切换并弹白色胶囊 Toast
class VoiceToggleButton extends StatelessWidget {
  const VoiceToggleButton({super.key, required this.vm, this.size = 40});

  final PrompterViewModel vm;
  final double size;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: vm,
      builder: (context, _) {
        final on = vm.isRunning || vm.isVoicePreparing;
        final level = on ? vm.micLevel.clamp(0.0, 1.0).toDouble() : 0.0;
        return PressableButton(
          key: const Key('voiceToggle'),
          semanticLabel: on ? '关闭语音跟踪' : '开启语音跟踪',
          onTap: () {
            if (vm.isRunning || vm.isVoicePreparing) {
              vm.stopVoice();
              vm.showToast('语音跟踪已关闭');
            } else {
              vm.startVoice();
              if (vm.isRunning || vm.isVoicePreparing) {
                vm.showToast(vm.isRunning ? '语音跟踪已开启' : '正在启动语音跟踪…');
              }
            }
          },
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: on ? CueLineColors.accentRed : CueLineColors.voiceOff,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: WaveformIcon(level: level, active: on),
          ),
        );
      },
    );
  }
}

/// 工具栏键（上图标 + 下 2 字标签）：高亮 = 浅白圆角底 + 高亮色图标/文字
class DockKey extends StatelessWidget {
  const DockKey({
    super.key,
    required this.icon,
    required this.title,
    required this.onTap,
    this.width = 56,
    this.highlighted = false,
    this.dimmed = false,
    this.highlightColor = CueLineColors.accentRed,
    this.iconTint,
  });

  final IconData icon;
  final String title;
  final VoidCallback? onTap;
  final double width;
  final bool highlighted;
  final bool dimmed;
  final Color highlightColor;

  /// 图标常驻色（null = 跟随高亮/白色；美颜键常驻暖粉）
  final Color? iconTint;

  Color get _iconColor {
    if (dimmed) return Colors.white.withValues(alpha: 0.28);
    if (highlighted) return highlightColor;
    if (iconTint != null) return iconTint!;
    return Colors.white.withValues(alpha: 0.92);
  }

  Color get _textColor {
    if (dimmed) return Colors.white.withValues(alpha: 0.28);
    if (highlighted) return highlightColor;
    return Colors.white.withValues(alpha: 0.92);
  }

  @override
  Widget build(BuildContext context) {
    return PressableButton(
      semanticLabel: title,
      onTap: dimmed ? null : onTap,
      child: Container(
        width: width,
        height: 54,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: highlighted ? 0.16 : 0.001),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              height: 24,
              child: Icon(icon, size: 19, color: _iconColor),
            ),
            const SizedBox(height: 3),
            Text(
              title,
              maxLines: 1,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.5,
                color: _textColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 录制主键（54pt 白环红芯 + 「录制/停止」小字）：录制中红芯形变为圆角方块、外环变红、轻微呼吸
class RecordButton extends StatefulWidget {
  const RecordButton({
    super.key,
    required this.isRecording,
    required this.isPaused,
    required this.onStart,
    required this.onStop,
  });

  final bool isRecording;
  final bool isPaused;
  final VoidCallback onStart;
  final VoidCallback onStop;

  @override
  State<RecordButton> createState() => _RecordButtonState();
}

class _RecordButtonState extends State<RecordButton> with SingleTickerProviderStateMixin {
  late final AnimationController _breath = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
  );

  @override
  void initState() {
    super.initState();
    _syncBreath();
  }

  @override
  void didUpdateWidget(covariant RecordButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isRecording != widget.isRecording || oldWidget.isPaused != widget.isPaused) {
      _syncBreath();
    }
  }

  void _syncBreath() {
    final shouldBreath = widget.isRecording && !widget.isPaused;
    if (shouldBreath) {
      if (!_breath.isAnimating) _breath.repeat(reverse: true);
    } else {
      _breath.stop();
      _breath.value = 0;
    }
  }

  @override
  void dispose() {
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rec = widget.isRecording;
    final inner = AnimatedContainer(
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOut,
      width: rec ? 22 : 44,
      height: rec ? 22 : 44,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(rec ? 6 : 22),
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color.fromARGB(255, 255, 92, 77), Color.fromARGB(255, 230, 48, 41)],
        ),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.25), blurRadius: 3, offset: const Offset(0, 1)),
        ],
      ),
    );
    return PressableButton(
      key: const Key('recordButton'),
      semanticLabel: rec ? '停止并保存录制' : '开始录制',
      onTap: () {
        if (rec) {
          widget.onStop();
        } else {
          widget.onStart();
        }
      },
      child: SizedBox(
        width: 62,
        height: 70,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 54,
              height: 54,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: rec ? CueLineColors.accentRed.withValues(alpha: 0.85) : Colors.white.withValues(alpha: 0.95),
                  width: 3,
                ),
              ),
              alignment: Alignment.center,
              child: rec && !widget.isPaused
                  ? ScaleTransition(
                      scale: Tween(begin: 0.88, end: 1.0).animate(_breath),
                      child: inner,
                    )
                  : inner,
            ),
            const SizedBox(height: 2),
            Text(
              rec ? '停止' : '录制',
              style: TextStyle(
                fontSize: 10.5,
                height: 1.1,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.5,
                color: rec ? CueLineColors.accentRed : Colors.white.withValues(alpha: 0.92),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 拍摄倒计时浮层（3 → 2 → 1）：屏幕中央大号玻璃圆盘；最后 1 秒红色放大；不拦截点击
class RecordCountdownOverlay extends StatelessWidget {
  const RecordCountdownOverlay({super.key, required this.value});

  final int value;

  bool get _isFinal => value <= 1;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Semantics(
        label: '倒计时 $value 秒',
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedScale(
              scale: _isFinal ? 1.06 : 1.0,
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeOutBack,
              child: Container(
                width: 168,
                height: 168,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.black.withValues(alpha: 0.35),
                  border: Border.all(
                    color: _isFinal ? CueLineColors.accentRed : Colors.white.withValues(alpha: 0.9),
                    width: 4,
                  ),
                ),
                alignment: Alignment.center,
                child: Text(
                  '$value',
                  style: TextStyle(
                    fontSize: 88,
                    fontWeight: FontWeight.w900,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: _isFinal ? CueLineColors.accentRed : Colors.white,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '轻点录制键可取消',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Colors.white.withValues(alpha: 0.88),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 深色玻璃底（M3 用 BackdropFilter 近似 iOS `.ultraThinMaterial`）
class GlassDecoration {
  static BoxDecoration rounded({
    double radius = 26,
    double blackOpacity = 0.30,
    Color borderColor = const Color(0x26FFFFFF),
  }) {
    return BoxDecoration(
      borderRadius: BorderRadius.circular(radius),
      color: Colors.black.withValues(alpha: blackOpacity),
      border: Border.all(color: borderColor, width: 1),
    );
  }
}

/// 录制计时文字（顶部状态行「● 00:00」）：录制中每秒自刷新一次，暂停时显示冻结值，停止归零。
///
/// 真机真 bug 回归（2026-12-28）：`elapsed()` 随时间变化不会发出任何通知，页面只在相机状态
/// 事件（开录/暂停/继续/停止）时重建——平时计时停在开录那一刻的 00:00（模拟器上因语音重连
/// 的 onLevel 高频通知掩盖了它）。所以计时文字自己起 1s 周期定时器（与参照版 iOS 每秒刷新同口径）。
class RecordingClock extends StatefulWidget {
  const RecordingClock({super.key, required this.camera, this.style});

  final RecordingFacade camera;
  final TextStyle? style;

  @override
  State<RecordingClock> createState() => _RecordingClockState();
}

class _RecordingClockState extends State<RecordingClock> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _syncTimer();
  }

  @override
  void didUpdateWidget(covariant RecordingClock oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncTimer();
  }

  /// 计时只在「录制中且未暂停」时走表；暂停/停止/非录制态停掉定时器（不空转耗电）
  void _syncTimer() {
    final running = widget.camera.isRecording && !widget.camera.isPaused;
    if (running) {
      _timer ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }

  String _format() {
    if (!widget.camera.isRecording) return '00:00';
    final sec = widget.camera.elapsed().toInt();
    final mm = (sec ~/ 60).toString().padLeft(2, '0');
    final ss = (sec % 60).toString().padLeft(2, '0');
    return '$mm:$ss';
  }

  @override
  Widget build(BuildContext context) {
    return Text(_format(), style: widget.style);
  }
}

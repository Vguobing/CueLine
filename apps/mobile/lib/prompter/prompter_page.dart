import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:cueline_native/cueline_native.dart';
import 'package:material_ui/material_ui.dart';

import '../app/chrome_state.dart';
import '../app/debug_scenario.dart';
import '../app/settings_store.dart';
import '../app/theme.dart';
import '../data/script_repository.dart';
import '../library/script_editor_page.dart';
import '../models/script_item.dart';
import 'bottom_control_bar.dart';
import 'native_bridge.dart';
import 'native_recording_facade.dart';
import 'prompter_canvas.dart';
import 'prompter_view_model.dart';
import 'prompter_widgets.dart';
import 'recording_facade.dart';
import 'stage_mode_page.dart';

/// 提词播放页（拍摄页，对应 iOS `PrompterView`；M4 接 `cueline_native` 原生相机 / 语音插件：
/// 预览为原生平台视图，无插件时回退黑色占位）。
/// 全屏 + 顶部自绘状态行 + 提词浮窗（左下角绿色写文稿键 + 右下角声波钮）+
/// 底栏上方的五键工具栏（复位 / 美颜 / 录制 / 排版 / 更多）+ 全屏提词台。
class PrompterPage extends StatefulWidget {
  const PrompterPage({
    super.key,
    required this.item,
    required this.settings,
    required this.repo,
    required this.chrome,
    required this.isActive,
  });

  final ScriptItem item;
  final SettingsStore settings;
  final ScriptRepository repo;
  final ChromeState chrome;
  final bool isActive;

  @override
  State<PrompterPage> createState() => _PrompterPageState();
}

class _PrompterPageState extends State<PrompterPage> {
  late final PrompterViewModel _vm;
  late final RecordingFacade _camera;

  Timer? _countdownTimer;
  int? _countdownValue;

  bool _isStageMode = false;
  bool _skipAutoVoiceOnReturn = false;
  bool _resumeVoiceAfterEditor = false;
  String _loadedContent = '';

  bool _layoutScheduled = false;
  Size? _lastSize;
  double? _lastSafeTop;

  double _panelDragDy = 0;

  (bool, int, int, int)? _lastBeauty;

  @override
  void initState() {
    super.initState();
    _camera = NativeBridge.createRecordingFacade();
    widget.settings.addListener(_syncBeauty);
    _syncBeauty();
    _vm = PrompterViewModel(
      script: widget.item,
      settings: widget.settings,
      speechFactory: NativeBridge.speechFactory,
    );
    _loadedContent = widget.item.content;
    if (widget.isActive) {
      // 进入拍摄页：启动帧驱动；有语音插件时自动开启跟读（无插件回退 M3 占位提示）
      _vm.startTicking();
      _activateCamera();
      if (_vm.hasSpeechDriver) _vm.startVoice();
    }
    if (DebugScenario.isOn('stage')) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _enterStage();
      });
    }
  }

  @override
  void didUpdateWidget(covariant PrompterPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isActive != widget.isActive) {
      if (widget.isActive) {
        _handleActivated();
      } else {
        _handleDeactivated();
      }
    }
  }

  void _handleActivated() {
    if (_vm.script.content != _loadedContent) {
      _loadedContent = _vm.script.content;
      _vm.reloadScript();
    }
    _vm.startTicking();
    _activateCamera();
    if (_skipAutoVoiceOnReturn) {
      _skipAutoVoiceOnReturn = false;
    } else if (_vm.hasSpeechDriver) {
      _vm.startVoice();
    }
  }

  void _handleDeactivated() {
    _cancelCountdown();
    _vm.stopTicking();
    _vm.stopVoice();
    _stopCamera();
    widget.chrome.setStageMode(false);
  }

  // MARK: - 相机生命周期（对应参照版 PrompterView 的 stopRunning / resumeIfConfigured 时机）

  void _activateCamera() {
    final c = _camera;
    if (c is NativeRecordingFacade) c.activate();
  }

  void _stopCamera() {
    final c = _camera;
    if (c is NativeRecordingFacade) c.stop();
  }

  void _resumeCamera() {
    final c = _camera;
    if (c is NativeRecordingFacade) c.resume();
  }

  /// 美颜参数同步：面板 / 设置页改了美颜项 → 推给原生滤镜（只在确实变化时发送）
  void _syncBeauty() {
    final c = _camera;
    if (c is! NativeRecordingFacade) return;
    final s = widget.settings;
    final key = (s.beautyEnabled, s.beautySmooth, s.beautyBright, s.beautyClear);
    if (key == _lastBeauty) return;
    _lastBeauty = key;
    c.setBeauty(
      enabled: s.beautyEnabled,
      smooth: s.beautySmooth,
      bright: s.beautyBright,
      clear: s.beautyClear,
    );
  }

  @override
  void dispose() {
    _cancelCountdown();
    _vm.stopTicking();
    _vm.stopVoice();
    _vm.dispose();
    widget.settings.removeListener(_syncBeauty);
    _camera.dispose();
    super.dispose();
  }

  // MARK: - 整屏布局同步（等价 iOS GeometryReader.onAppear / onChange(of: geo.size)）

  void _scheduleLayoutSync() {
    if (_layoutScheduled) return;
    _layoutScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _layoutScheduled = false;
      if (!mounted) return;
      final size = MediaQuery.sizeOf(context);
      final safeTop = ScreenInsets.top(context);
      if (size != _lastSize || safeTop != _lastSafeTop) {
        _lastSize = size;
        _lastSafeTop = safeTop;
        _vm.updateLayout(size, safeTop);
      }
    });
  }

  // MARK: - 全屏提词台 / 编辑页

  void _enterStage() {
    _skipAutoVoiceOnReturn = true;
    _stopCamera(); // 进提词台停相机预览（与参照版一致）
    _vm.setStageMode(true);
    setState(() => _isStageMode = true);
    widget.chrome.setStageMode(true);
  }

  void _exitStage() {
    _vm.setStageMode(false);
    setState(() => _isStageMode = false);
    widget.chrome.setStageMode(false);
    _resumeCamera();
  }

  /// 点方框左下角「写文稿」：先停跟读与帧驱动；编辑页关闭后恢复，稿件有改动则重建索引
  Future<void> _openEditor() async {
    _cancelCountdown();
    _resumeVoiceAfterEditor = _vm.isRunning || _vm.isVoicePreparing;
    _vm.stopVoice();
    _vm.stopTicking();
    _stopCamera();
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => ScriptEditorPage(
          item: widget.item,
          repo: widget.repo,
          isNew: false,
        ),
      ),
    );
    if (!mounted) return;
    if (widget.item.content != _loadedContent) {
      _loadedContent = widget.item.content;
      _vm.reloadScript();
    }
    _vm.startTicking();
    _resumeCamera();
    if (_resumeVoiceAfterEditor) {
      _resumeVoiceAfterEditor = false;
      if (_vm.hasSpeechDriver) _vm.startVoice();
    }
  }

  // MARK: - 拍摄倒计时（默认 3 秒；倒计时中再点录制键 = 取消）

  void _handleRecordTap() {
    if (_countdownValue != null) {
      _cancelCountdown();
      _vm.showToast('已取消倒计时');
      return;
    }
    final seconds = widget.settings.recordCountdown;
    if (seconds <= 0) {
      _startRecordingOrHint();
      return;
    }
    _countdownTimer?.cancel();
    setState(() => _countdownValue = seconds);
    var remaining = seconds;
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || _countdownValue == null) {
        timer.cancel();
        return;
      }
      remaining -= 1;
      if (remaining > 0) {
        setState(() => _countdownValue = remaining);
      } else {
        timer.cancel();
        _countdownTimer = null;
        setState(() => _countdownValue = null);
        _startRecordingOrHint();
      }
    });
  }

  void _startRecordingOrHint() {
    if (_camera.isAvailable) {
      _camera.startRecording();
    } else {
      _vm.showToast('录制将在 M4 接入（相机原生插件）');
    }
  }

  void _cancelCountdown() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    if (_countdownValue != null && mounted) {
      setState(() => _countdownValue = null);
    } else {
      _countdownValue = null;
    }
  }

  String _recordingElapsed() {
    if (!_camera.isRecording) return '00:00';
    final sec = _camera.elapsed().toInt();
    final mm = (sec ~/ 60).toString().padLeft(2, '0');
    final ss = (sec % 60).toString().padLeft(2, '0');
    return '$mm:$ss';
  }

  String? _statusNotice() {
    if (_vm.isVoicePreparing) return '正在准备语音识别…';
    if (_vm.statusMessage.isNotEmpty) return _vm.statusMessage;
    if (_camera.statusText.isNotEmpty) return _camera.statusText;
    return null;
  }

  // MARK: - build

  @override
  Widget build(BuildContext context) {
    _scheduleLayoutSync();
    final vm = _vm;
    return ListenableBuilder(
      listenable: Listenable.merge([vm, widget.settings, _camera]),
      builder: (context, _) {
        if (_isStageMode) {
          return StageModePage(vm: vm, onExit: _exitStage);
        }
        final safeBottom = ScreenInsets.bottom(context);
        return ColoredBox(
          color: Colors.black,
          child: Stack(
            children: [
              Positioned.fill(child: _teleprompterArea(vm)),
              // 顶部：Toast 优先，否则状态消息小胶囊
              Positioned(
                top: vm.statusAreaHeight + 4,
                left: 8,
                right: 8,
                child: Center(child: _toastOrNotice(vm)),
              ),
              if (_countdownValue != null)
                Positioned.fill(
                  child: Center(child: RecordCountdownOverlay(value: _countdownValue!)),
                ),
              // 底栏上方的五键工具栏（底边贴在底部固定栏上方）
              Positioned(
                left: 0,
                right: 0,
                bottom: safeBottom + RootChrome.bottomBarHeight + RootChrome.dockGap,
                child: BottomControlBar(
                  vm: vm,
                  settings: widget.settings,
                  camera: _camera,
                  countdownValue: _countdownValue,
                  onRecordTap: _handleRecordTap,
                  onEnterStage: _enterStage,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _toastOrNotice(PrompterViewModel vm) {
    if (vm.toast.isNotEmpty) {
      return PrompterToastView(text: vm.toast);
    }
    final notice = _statusNotice();
    if (notice == null) return const SizedBox.shrink();
    final warn = notice.contains('失败') || notice.contains('被拒');
    return IgnorePointer(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.62),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          notice,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: warn ? Colors.yellow : Colors.white,
          ),
        ),
      ),
    );
  }

  // MARK: 提词区（全屏坐标：相机占位 + 浮窗 + 顶部状态行）

  Widget _teleprompterArea(PrompterViewModel vm) {
    Widget layer = Stack(
      children: [
        // 相机预览：原生插件可用 → 平台视图（前置镜像在原生显示层完成）；否则黑色占位
        Positioned.fill(
          child: NativeBridge.cameraAvailable
              ? const CueLineCameraPreview()
              : const ColoredBox(color: Colors.black),
        ),
        // 画面压暗 0.22（与参照版 Color.black.opacity(0.22) 一致，提词文字更清晰）
        const Positioned.fill(
          child: IgnorePointer(child: ColoredBox(color: Color.fromRGBO(0, 0, 0, 0.22))),
        ),
        Positioned(
          left: vm.panelLeadingPadding,
          top: vm.panelTopPadding,
          child: _TeleprompterPanel(
            vm: vm,
            onEdit: _openEditor,
            onHandleDragStart: () => _panelDragDy = 0,
            onHandleDragUpdate: (dy) {
              _panelDragDy += dy;
              vm.movePanel(Offset(0, _panelDragDy));
            },
            onHandleDragEnd: vm.endPanelDrag,
          ),
        ),
      ],
    );
    if (vm.mirrorH || vm.mirrorV) {
      layer = Transform.scale(
        scaleX: vm.mirrorH ? -1 : 1,
        scaleY: vm.mirrorV ? -1 : 1,
        child: layer,
      );
    }
    return Stack(
      children: [
        Positioned.fill(child: layer),
        // 顶部状态行：不随镜像翻转
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: _statusRow(vm),
        ),
      ],
    );
  }

  // MARK: 顶部状态行（屏幕最顶一行，与灵动岛同一行；左右两端避开灵动岛）

  Widget _statusRow(PrompterViewModel vm) {
    final rec = _camera.isRecording;
    final level = vm.micLevel.clamp(0.0, 1.0);
    return IgnorePointer(
      child: Container(
        height: vm.statusAreaHeight,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.black.withValues(alpha: 0.55), Colors.black.withValues(alpha: 0.0)],
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Row(
          children: [
            // 左：录制计时（● 00:00；录制时红点红字）
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: rec ? Colors.red : Colors.white.withValues(alpha: 0.6),
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              _recordingElapsed(),
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: rec ? Colors.red : Colors.white.withValues(alpha: 0.9),
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const Spacer(),
            // 右：麦克风图标 + 绿色音量条（带一条小刻度线）
            Transform.scale(
              scale: 1 + level * 0.3,
              child: Icon(
                Icons.mic,
                size: 13,
                color: vm.micLevel > 0.02 ? Colors.green : Colors.white.withValues(alpha: 0.7),
              ),
            ),
            const SizedBox(width: 8),
            _levelBar(level),
          ],
        ),
      ),
    );
  }

  Widget _levelBar(double level) {
    final fill = (64 * level).clamp(2.0, 64.0);
    return SizedBox(
      width: 64,
      height: 5,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.28),
              borderRadius: BorderRadius.circular(999),
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 80),
              width: fill,
              height: 5,
              decoration: BoxDecoration(
                color: Colors.green,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ),
          // QCam 同款小刻度线
          Positioned(
            right: 10 - 0.75,
            top: -2,
            child: Container(
              width: 1.5,
              height: 9,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(1),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// MARK: - 提词浮窗（拖动把手 + 画布 + 写文稿键 + 声波钮）

class _TeleprompterPanel extends StatelessWidget {
  const _TeleprompterPanel({
    required this.vm,
    required this.onEdit,
    required this.onHandleDragStart,
    required this.onHandleDragUpdate,
    required this.onHandleDragEnd,
  });

  final PrompterViewModel vm;
  final VoidCallback onEdit;
  final VoidCallback onHandleDragStart;
  final ValueChanged<double> onHandleDragUpdate;
  final VoidCallback onHandleDragEnd;

  @override
  Widget build(BuildContext context) {
    final width = vm.panelSize.width;
    final height = vm.panelSize.height;
    return SizedBox(
      width: width,
      height: height,
      child: Stack(
        children: [
          // 深色半透明毛玻璃（毛玻璃底 + 黑底按「浓度」设置叠色）
          Positioned.fill(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: vm.panelOpacity),
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.16), width: 1),
                  ),
                ),
              ),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 顶部胶囊把手：整个顶部条都是拖拽热区（往下最多约 180pt，往上到顶不可再上）
              GestureDetector(
                key: const Key('panelHandle'),
                behavior: HitTestBehavior.opaque,
                onVerticalDragStart: (_) => onHandleDragStart(),
                onVerticalDragUpdate: (d) => onHandleDragUpdate(d.delta.dy),
                onVerticalDragEnd: (_) => onHandleDragEnd(),
                onVerticalDragCancel: onHandleDragEnd,
                child: SizedBox(
                  height: 16,
                  child: Center(
                    child: Container(
                      width: 43,
                      height: 5,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(2.5),
                      ),
                    ),
                  ),
                ),
              ),
              // 画布（原生滚动 + 自绘文字 + 双向渐隐）
              SizedBox(
                height: vm.canvasHeight,
                child: ClipRect(child: PrompterCanvas(vm: vm)),
              ),
            ],
          ),
          // 写文稿：方框左下角 40pt 绿色圆底 + 白色铅笔
          Positioned(
            left: 8,
            bottom: 6,
            child: PressableButton(
              key: const Key('editScriptButton'),
              semanticLabel: '写文稿',
              onTap: onEdit,
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color.fromARGB(255, 72, 187, 135), CueLineColors.editGreen],
                  ),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.42), width: 1),
                  boxShadow: [
                    BoxShadow(color: Colors.black.withValues(alpha: 0.35), blurRadius: 5, offset: const Offset(0, 2)),
                  ],
                ),
                alignment: Alignment.center,
                child: const Icon(Icons.edit_square, size: 17, color: Colors.white),
              ),
            ),
          ),
          // 智能跟读钮：方框内右下角 40pt；红=开、米白灰=关
          Positioned(
            right: 8,
            bottom: 6,
            child: VoiceToggleButton(vm: vm),
          ),
        ],
      ),
    );
  }
}

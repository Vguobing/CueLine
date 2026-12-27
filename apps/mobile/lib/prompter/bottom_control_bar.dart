import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../app/debug_scenario.dart';
import '../app/settings_store.dart';
import '../app/theme.dart';
import 'line_breaker.dart';
import 'prompter_view_model.dart';
import 'prompter_widgets.dart';
import 'recording_facade.dart';

/// 底部工具栏当前状态（对应 iOS `BottomMenuKind`）
enum BottomMenuKind {
  closed, // 五键常态：复位 / 美颜 / 录制 / 排版 / 更多
  tools, // 点「更多」后原地横排展开：全屏 / 速度 / 外观 / 匀速 / 结尾 / 收起
  layout, // 排版面板：字号 / 行高 / 边距 / 对齐 / 断行
  beauty, // 美颜面板：美颜开关 / 磨皮 / 美白 / 清晰
  speed, // 速度面板：档位
  appearance, // 外观面板：浓度 / 高度
}

extension BottomMenuKindX on BottomMenuKind {
  bool get isPanelOpen =>
      this == BottomMenuKind.layout ||
      this == BottomMenuKind.beauty ||
      this == BottomMenuKind.speed ||
      this == BottomMenuKind.appearance;

  bool get showsToolsRow =>
      this == BottomMenuKind.tools ||
      this == BottomMenuKind.speed ||
      this == BottomMenuKind.appearance;
}

/// 底部五键工具栏 + 更多横排六格 + 设置面板（对应 iOS `BottomControlBar`）：
/// - 常态五键等宽列：[复位] [美颜] [录制] [排版] [更多]（录制居中）
/// - 录制态三键：[暂停/继续] [停止] [拍照]
/// - 点「更多」→ 同栏原地横排六格：[全屏] [速度] [外观] [匀速] [结尾] [收起]
/// - 主行「排版」「美颜」直达对应面板
class BottomControlBar extends StatefulWidget {
  const BottomControlBar({
    super.key,
    required this.vm,
    required this.settings,
    required this.camera,
    required this.countdownValue,
    required this.onRecordTap,
    required this.onEnterStage,
  });

  final PrompterViewModel vm;
  final SettingsStore settings;
  final RecordingFacade camera;
  final int? countdownValue;
  final VoidCallback onRecordTap;
  final VoidCallback onEnterStage;

  @override
  State<BottomControlBar> createState() => _BottomControlBarState();
}

class _BottomControlBarState extends State<BottomControlBar> {
  BottomMenuKind _menu = BottomMenuKind.closed;
  bool _wasRecording = false;

  @override
  void initState() {
    super.initState();
    _wasRecording = widget.camera.isRecording;
    widget.camera.addListener(_onCameraChanged);
    if (DebugScenario.active) {
      const map = {
        'beauty': BottomMenuKind.beauty,
        'layout': BottomMenuKind.layout,
        'appearance': BottomMenuKind.appearance,
        'speed': BottomMenuKind.speed,
        'tools': BottomMenuKind.tools,
      };
      final m = map[DebugScenario.value];
      if (m != null) {
        _menu = m;
        _syncExpandedReserve();
      }
    }
  }

  @override
  void didUpdateWidget(covariant BottomControlBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.camera != widget.camera) {
      oldWidget.camera.removeListener(_onCameraChanged);
      widget.camera.addListener(_onCameraChanged);
      _wasRecording = widget.camera.isRecording;
    }
    if (oldWidget.countdownValue != widget.countdownValue) {
      if (widget.countdownValue != null && _menu != BottomMenuKind.closed) {
        _setMenu(BottomMenuKind.closed);
      }
    }
  }

  @override
  void dispose() {
    widget.camera.removeListener(_onCameraChanged);
    widget.vm.setExpandedPanelReserve(0);
    super.dispose();
  }

  void _onCameraChanged() {
    if (!mounted) return;
    final rec = widget.camera.isRecording;
    if (rec && !_wasRecording) {
      // 开录即收起菜单，不挡录制造型
      _setMenu(BottomMenuKind.closed);
    }
    _wasRecording = rec;
    setState(() {});
  }

  void _setMenu(BottomMenuKind m) {
    if (!mounted) {
      _menu = m;
      return;
    }
    if (_menu == m) return;
    setState(() => _menu = m);
    _syncExpandedReserve();
  }

  /// 面板展开会多出高度：通知 VM 给底部留空间，避免压到提词浮窗
  void _syncExpandedReserve() {
    switch (_menu) {
      case BottomMenuKind.closed:
      case BottomMenuKind.tools:
        widget.vm.setExpandedPanelReserve(0);
      case BottomMenuKind.layout:
        widget.vm.setExpandedPanelReserve(230); // 5 行
      case BottomMenuKind.beauty:
        widget.vm.setExpandedPanelReserve(188); // 4 行
      case BottomMenuKind.speed:
        widget.vm.setExpandedPanelReserve(60); // 1 行
      case BottomMenuKind.appearance:
        widget.vm.setExpandedPanelReserve(100); // 2 行
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([widget.vm, widget.settings]),
      builder: (context, _) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_menu.isPanelOpen) _panelCard(context),
            if (_menu.isPanelOpen) const SizedBox(height: 8),
            _bar(),
          ],
        );
      },
    );
  }

  // MARK: 工具栏外壳（通透玻璃圆角长条，高 72，左右各留 10）

  Widget _bar() {
    final rec = widget.camera.isRecording;
    final Widget row;
    if (rec) {
      row = _recordingRow();
    } else if (_menu.showsToolsRow) {
      row = _toolsRow();
    } else {
      row = _mainRow();
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: RootChrome.prompterDockSideMargin),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(26),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: Container(
            height: RootChrome.prompterDockHeight,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(26),
              color: Colors.black.withValues(alpha: 0.30),
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.white.withValues(alpha: 0.16), Colors.white.withValues(alpha: 0.02)],
              ),
              border: Border.all(color: Colors.white.withValues(alpha: 0.24)),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: row,
          ),
        ),
      ),
    );
  }

  /// 常态五键（等宽列，统一 2 字）：复位 / 美颜 / 录制（居中）/ 排版 / 更多
  Widget _mainRow() {
    final vm = widget.vm;
    return Row(
      children: [
        Expanded(
          child: DockKey(
            key: const Key('jumpUp'),
            icon: Icons.replay,
            title: '复位',
            onTap: () => vm.jumpToTop(),
          ),
        ),
        Expanded(
          child: DockKey(
            key: const Key('menuBeauty'),
            icon: Icons.auto_awesome,
            title: '美颜',
            highlighted: _menu == BottomMenuKind.beauty,
            highlightColor: CueLineColors.beautyPink,
            iconTint: CueLineColors.beautyPink,
            onTap: () => _togglePanelFromMain(BottomMenuKind.beauty),
          ),
        ),
        Expanded(
          child: Center(
            child: RecordButton(
              isRecording: false,
              isPaused: false,
              onStart: widget.onRecordTap,
              onStop: () {},
            ),
          ),
        ),
        Expanded(
          child: DockKey(
            key: const Key('menuLayout'),
            icon: Icons.format_size,
            title: '排版',
            highlighted: _menu == BottomMenuKind.layout,
            onTap: () => _togglePanelFromMain(BottomMenuKind.layout),
          ),
        ),
        Expanded(
          child: DockKey(
            key: const Key('moreButton'),
            icon: Icons.more_horiz,
            title: '更多',
            highlighted: _menu.showsToolsRow,
            onTap: _toggleMenu,
          ),
        ),
      ],
    );
  }

  /// 录制态三键：暂停/继续 · 停止 · 拍照
  Widget _recordingRow() {
    final cam = widget.camera;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        DockKey(
          key: const Key('recordPause'),
          icon: cam.isPaused ? Icons.play_arrow : Icons.pause,
          title: cam.isPaused ? '继续' : '暂停',
          onTap: cam.togglePause,
        ),
        const SizedBox(width: 14),
        RecordButton(
          isRecording: true,
          isPaused: cam.isPaused,
          onStart: () {},
          onStop: cam.stopRecording,
        ),
        const SizedBox(width: 14),
        DockKey(
          key: const Key('recordPhoto'),
          icon: Icons.camera_alt,
          title: '拍照',
          onTap: cam.capturePhoto,
        ),
      ],
    );
  }

  /// 点「更多」后的横排六格：全屏 / 速度 / 外观 / 匀速 / 结尾 / 收起
  Widget _toolsRow() {
    final vm = widget.vm;
    return Row(
      children: [
        Expanded(
          child: DockKey(
            key: const Key('menuFullscreen'),
            icon: Icons.open_in_full,
            title: '全屏',
            width: 46,
            onTap: () {
              _setMenu(BottomMenuKind.closed);
              widget.onEnterStage();
            },
          ),
        ),
        Expanded(
          child: DockKey(
            key: const Key('menuSpeed'),
            icon: Icons.speed,
            title: '速度',
            width: 46,
            highlighted: _menu == BottomMenuKind.speed,
            onTap: () => _togglePanel(BottomMenuKind.speed),
          ),
        ),
        Expanded(
          child: DockKey(
            key: const Key('menuAppearance'),
            icon: Icons.contrast,
            title: '外观',
            width: 46,
            highlighted: _menu == BottomMenuKind.appearance,
            onTap: () => _togglePanel(BottomMenuKind.appearance),
          ),
        ),
        Expanded(
          child: DockKey(
            key: const Key('menuAutoScroll'),
            icon: vm.isAutoScrolling ? Icons.pause : Icons.play_arrow,
            title: '匀速',
            width: 46,
            highlighted: vm.isAutoScrolling,
            onTap: () {
              _setMenu(BottomMenuKind.closed);
              vm.toggleAutoScroll();
              if (vm.isAutoScrolling) {
                vm.showToast('开始匀速自动滚动');
              } else if (vm.maxOffset() > 0.5) {
                vm.showToast('已停止自动滚动');
              }
            },
          ),
        ),
        Expanded(
          child: DockKey(
            key: const Key('menuJumpEnd'),
            icon: Icons.vertical_align_bottom,
            title: '结尾',
            width: 46,
            onTap: () {
              _setMenu(BottomMenuKind.closed);
              vm.jumpToEnd();
            },
          ),
        ),
        Expanded(
          child: DockKey(
            key: const Key('menuCollapse'),
            icon: Icons.keyboard_arrow_down,
            title: '收起',
            width: 46,
            onTap: () => _setMenu(BottomMenuKind.closed),
          ),
        ),
      ],
    );
  }

  /// 「更多」：五键 ↔ 横排六格（若当前开着 排版/美颜 面板，点更多 = 收起面板、展开六格）
  void _toggleMenu() {
    _setMenu(_menu.showsToolsRow ? BottomMenuKind.closed : BottomMenuKind.tools);
  }

  /// 主行上的 排版 / 美颜：再点同键 = 收起；点另一键 = 直接切换面板
  void _togglePanelFromMain(BottomMenuKind kind) {
    _setMenu(_menu == kind ? BottomMenuKind.closed : kind);
  }

  /// 横排六格里点 速度 / 外观：再点同一项 = 收起面板（留在横排），点另一项 = 直接切换面板
  void _togglePanel(BottomMenuKind kind) {
    _setMenu(_menu == kind ? BottomMenuKind.tools : kind);
  }

  // MARK: 设置面板卡片（工具栏上方升起，无返回行——再点所选键或「收起」收回）

  Widget _panelCard(BuildContext context) {
    final width = (widget.vm.panelSize.width - 56).clamp(300.0, 340.0).toDouble();
    final Widget rows;
    switch (_menu) {
      case BottomMenuKind.layout:
        rows = _layoutRows();
      case BottomMenuKind.beauty:
        rows = _beautyRows();
      case BottomMenuKind.speed:
        rows = _speedRows();
      case BottomMenuKind.appearance:
        rows = _appearanceRows();
      default:
        rows = const SizedBox.shrink();
    }
    return Container(
      width: width,
      margin: const EdgeInsets.symmetric(horizontal: 4),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14), width: 1),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [rows],
      ),
    );
  }

  // MARK: 四组设置行

  Widget _layoutRows() {
    final vm = widget.vm;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _settingRow(
          icon: Icons.format_size,
          title: '字号',
          value: '${vm.fontSize.round()}',
          minusKey: const Key('fontMinus'),
          plusKey: const Key('fontPlus'),
          onMinus: () => vm.setFontSize(vm.fontSize - 1),
          onPlus: () => vm.setFontSize(vm.fontSize + 1),
        ),
        const SizedBox(height: 4),
        _settingRow(
          icon: Icons.format_line_spacing,
          title: '行高',
          value: vm.lineHeightRatio.toStringAsFixed(2),
          minusKey: const Key('lineHeightMinus'),
          plusKey: const Key('lineHeightPlus'),
          onMinus: () => vm.setLineHeightRatio(vm.lineHeightRatio - 0.05),
          onPlus: () => vm.setLineHeightRatio(vm.lineHeightRatio + 0.05),
        ),
        const SizedBox(height: 4),
        _settingRow(
          icon: Icons.swap_horiz,
          title: '边距',
          value: '${(vm.textMargin * 100).round()}%',
          minusKey: const Key('marginMinus'),
          plusKey: const Key('marginPlus'),
          onMinus: () => vm.setTextMargin(vm.textMargin - 0.01),
          onPlus: () => vm.setTextMargin(vm.textMargin + 0.01),
        ),
        const SizedBox(height: 4),
        _alignRow(),
        const SizedBox(height: 4),
        _smartBreakRow(),
      ],
    );
  }

  Widget _beautyRows() {
    final s = widget.settings;
    final enabled = s.beautyEnabled;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _beautyToggleRow(),
        const SizedBox(height: 4),
        _beautySettingRow(
          icon: Icons.auto_fix_high,
          title: '磨皮',
          value: s.beautySmooth,
          valueKey: const Key('beautySmoothValue'),
          minusKey: const Key('beautySmoothMinus'),
          plusKey: const Key('beautySmoothPlus'),
          dimmed: !enabled,
          onMinus: () => s.setBeautySmooth((s.beautySmooth - 5).clamp(0, 100)),
          onPlus: () => s.setBeautySmooth((s.beautySmooth + 5).clamp(0, 100)),
        ),
        const SizedBox(height: 4),
        _beautySettingRow(
          icon: Icons.wb_sunny,
          title: '美白',
          value: s.beautyBright,
          valueKey: const Key('beautyBrightValue'),
          minusKey: const Key('beautyBrightMinus'),
          plusKey: const Key('beautyBrightPlus'),
          dimmed: !enabled,
          onMinus: () => s.setBeautyBright((s.beautyBright - 5).clamp(0, 100)),
          onPlus: () => s.setBeautyBright((s.beautyBright + 5).clamp(0, 100)),
        ),
        const SizedBox(height: 4),
        _beautySettingRow(
          icon: Icons.photo_filter,
          title: '清晰',
          value: s.beautyClear,
          valueKey: const Key('beautyClearValue'),
          minusKey: const Key('beautyClearMinus'),
          plusKey: const Key('beautyClearPlus'),
          dimmed: !enabled,
          onMinus: () => s.setBeautyClear((s.beautyClear - 5).clamp(0, 100)),
          onPlus: () => s.setBeautyClear((s.beautyClear + 5).clamp(0, 100)),
        ),
      ],
    );
  }

  Widget _appearanceRows() {
    final vm = widget.vm;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _settingRow(
          icon: Icons.contrast,
          title: '浓度',
          value: '${(vm.panelOpacity * 100).round()}%',
          minusKey: const Key('opacityMinus'),
          plusKey: const Key('opacityPlus'),
          onMinus: () => vm.setPanelOpacity(vm.panelOpacity - 0.05),
          onPlus: () => vm.setPanelOpacity(vm.panelOpacity + 0.05),
        ),
        const SizedBox(height: 4),
        _settingRow(
          icon: Icons.unfold_more,
          title: '高度',
          value: _panelHeightTitle(vm.panelHeightLevel),
          minusKey: const Key('panelHeightMinus'),
          plusKey: const Key('panelHeightPlus'),
          minusDisabled: vm.panelHeightLevel <= 0,
          plusDisabled: vm.panelHeightLevel >= 2,
          onMinus: () => vm.setPanelHeightLevel(vm.panelHeightLevel - 1),
          onPlus: () => vm.setPanelHeightLevel(vm.panelHeightLevel + 1),
        ),
      ],
    );
  }

  Widget _speedRows() {
    final vm = widget.vm;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _settingRow(
          icon: Icons.schedule,
          title: '档位',
          value: '${vm.speedLevel}',
          minusKey: const Key('speedMinus'),
          plusKey: const Key('speedPlus'),
          minusDisabled: vm.speedLevel <= 1,
          plusDisabled: vm.speedLevel >= 30,
          onMinus: () => vm.adjustSpeedLevel(-1),
          onPlus: () => vm.adjustSpeedLevel(1),
        ),
      ],
    );
  }

  String _panelHeightTitle(int level) {
    switch (level) {
      case 0:
        return '小';
      case 1:
        return '中';
      default:
        return '大';
    }
  }

  /// 断行开关行（按标点气口换行；只影响显示排版，不改稿件）
  Widget _smartBreakRow() {
    final vm = widget.vm;
    final on = vm.autoLineBreak;
    return SizedBox(
      height: 38,
      child: Row(
        children: [
          Icon(Icons.subdirectory_arrow_left, size: 12, color: Colors.white.withValues(alpha: 0.7)),
          const SizedBox(width: 8),
          Text('断行', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.9))),
          const Spacer(),
          PressableButton(
            key: const Key('smartBreakToggle'),
            semanticLabel: '断行',
            semanticValue: on ? '开' : '关',
            onTap: () => vm.setAutoLineBreak(!vm.autoLineBreak),
            child: Padding(
              padding: const EdgeInsets.only(left: 8, top: 7, bottom: 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 16,
                    child: Text(
                      on ? '开' : '关',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Colors.white.withValues(alpha: 0.9),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  _toggleSwitch(on: on, color: CueLineColors.accentRed),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 美颜总开关行（默认开；关 = 不再处理，下方三行变暗不可调，保留数值）：暖粉胶囊
  Widget _beautyToggleRow() {
    final on = widget.settings.beautyEnabled;
    return SizedBox(
      height: 38,
      child: Row(
        children: [
          SizedBox(
            width: 18,
            child: Icon(Icons.auto_awesome, size: 12, color: CueLineColors.beautyPink.withValues(alpha: 0.9)),
          ),
          const SizedBox(width: 8),
          Text('美颜', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.9))),
          const Spacer(),
          PressableButton(
            key: const Key('beautyToggle'),
            semanticLabel: '美颜',
            semanticValue: on ? '开' : '关',
            onTap: () => widget.settings.setBeautyEnabled(!widget.settings.beautyEnabled),
            child: Padding(
              padding: const EdgeInsets.only(left: 8, top: 7, bottom: 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 16,
                    child: Text(
                      on ? '开' : '关',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Colors.white.withValues(alpha: 0.9),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  _toggleSwitch(on: on, color: CueLineColors.beautyPink),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _toggleSwitch({required bool on, required Color color}) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      width: 40,
      height: 24,
      padding: const EdgeInsets.symmetric(horizontal: 3),
      alignment: on ? Alignment.centerRight : Alignment.centerLeft,
      decoration: BoxDecoration(
        color: on ? color : Colors.white.withValues(alpha: 0.22),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Container(
        width: 18,
        height: 18,
        decoration: BoxDecoration(
          color: Colors.white,
          shape: BoxShape.circle,
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.2), blurRadius: 1, offset: const Offset(0, 1))],
        ),
      ),
    );
  }

  /// 美颜三项行（磨皮 / 美白 / 清晰）：步进 5、范围 0…100；总开关关掉时整行变暗不可调
  Widget _beautySettingRow({
    required IconData icon,
    required String title,
    required int value,
    required Key valueKey,
    required Key minusKey,
    required Key plusKey,
    required bool dimmed,
    required VoidCallback onMinus,
    required VoidCallback onPlus,
  }) {
    return _settingRow(
      icon: icon,
      title: title,
      value: '$value',
      valueKey: valueKey,
      minusKey: minusKey,
      plusKey: plusKey,
      minusDisabled: value <= 0,
      plusDisabled: value >= 100,
      dimmed: dimmed,
      onMinus: onMinus,
      onPlus: onPlus,
    );
  }

  /// 一行设置：图标 + 名称 + Spacer +（− 数值 ＋）
  Widget _settingRow({
    required IconData icon,
    required String title,
    required String value,
    required Key minusKey,
    required Key plusKey,
    Key? valueKey,
    bool minusDisabled = false,
    bool plusDisabled = false,
    bool dimmed = false,
    required VoidCallback onMinus,
    required VoidCallback onPlus,
  }) {
    return SizedBox(
      height: 38,
      child: Row(
        children: [
          SizedBox(
            width: 18,
            child: Icon(icon, size: 12, color: Colors.white.withValues(alpha: dimmed ? 0.35 : 0.7)),
          ),
          const SizedBox(width: 8),
          Text(
            title,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: Colors.white.withValues(alpha: dimmed ? 0.4 : 0.9),
            ),
          ),
          const Spacer(),
          _stepButton(minusKey, Icons.remove, '$title减小', dimmed || minusDisabled, onMinus),
          SizedBox(
            width: 48,
            child: Text(
              value,
              key: valueKey,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: Colors.white.withValues(alpha: dimmed ? 0.4 : 0.95),
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          _stepButton(plusKey, Icons.add, '$title增大', dimmed || plusDisabled, onPlus),
        ],
      ),
    );
  }

  Widget _stepButton(Key key, IconData icon, String label, bool disabled, VoidCallback onTap) {
    return PressableButton(
      key: key,
      semanticLabel: label,
      onTap: disabled ? null : onTap,
      child: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.14),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white.withValues(alpha: 0.08), width: 1),
        ),
        alignment: Alignment.center,
        child: Icon(icon, size: 16, color: Colors.white.withValues(alpha: disabled ? 0.28 : 0.92)),
      ),
    );
  }

  /// 对齐方式：左 / 中 / 右（选中 = 红底白图标）
  Widget _alignRow() {
        return SizedBox(
      height: 38,
      child: Row(
        children: [
          SizedBox(
            width: 18,
            child: Icon(Icons.format_align_left, size: 12, color: Colors.white.withValues(alpha: 0.7)),
          ),
          const SizedBox(width: 8),
          Text('对齐', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.9))),
          const Spacer(),
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _alignButton(const Key('alignLeft'), PrompterTextAlign.left, Icons.format_align_left, '左对齐'),
                const SizedBox(width: 2),
                _alignButton(const Key('alignCenter'), PrompterTextAlign.center, Icons.format_align_center, '居中对齐'),
                const SizedBox(width: 2),
                _alignButton(const Key('alignRight'), PrompterTextAlign.right, Icons.format_align_right, '右对齐'),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _alignButton(Key key, PrompterTextAlign align, IconData icon, String label) {
    final selected = widget.vm.textAlign == align;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.vm.setTextAlign(align),
        child: Container(
          width: 34,
          height: 30,
          decoration: BoxDecoration(
            color: selected ? CueLineColors.accentRed : Colors.transparent,
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: Icon(icon, size: 15, color: selected ? Colors.white : Colors.white.withValues(alpha: 0.65)),
        ),
      ),
    );
  }
}

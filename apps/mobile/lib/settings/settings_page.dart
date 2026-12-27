import 'package:material_ui/material_ui.dart';

import '../app/settings_store.dart';
import '../app/theme.dart';
import '../data/update_log.dart';

/// 设置页（对应 iOS `SettingsView`）：显示排版、固定速度、镜像、录制倒计时、版本与更新。
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.settings});

  final SettingsStore settings;

  /// 当前版本号（与 iOS MARKETING_VERSION 同步）
  static const String appVersion = '0.0.049';

  @override
  Widget build(BuildContext context) {
    final bottomInset = ScreenInsets.bottom(context);
    return Material(
      color: Colors.black,
      child: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: settings,
          builder: (context, _) {
            return ListView(
              padding: EdgeInsets.only(bottom: RootChrome.bottomBarHeight + bottomInset + 24),
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(20, 6, 20, 4),
                  child: Text(
                    '设置',
                    style: TextStyle(fontSize: 34, fontWeight: FontWeight.w800, color: Colors.white),
                  ),
                ),
                _section('显示与排版', [
                  _SliderRow(
                    label: '字号',
                    value: settings.fontSize.clamp(18.0, 44.0),
                    min: 18,
                    max: 44,
                    divisions: 26,
                    valueText: '${settings.fontSize.round()}',
                    valueWidth: 32,
                    onChanged: (v) => settings.setFontSize(v.roundToDouble()),
                  ),
                  _SliderRow(
                    label: '锚点位置',
                    value: settings.readLineFraction.clamp(0.35, 0.70),
                    min: 0.35,
                    max: 0.70,
                    divisions: 35,
                    valueText: '${(settings.readLineFraction * 100).round()}%',
                    valueWidth: 44,
                    onChanged: (v) => settings.setReadLineFraction((v * 100).round() / 100),
                  ),
                  const _Caption('跟读时当前朗读行固定在框内的高度比例（QCam 实测约 56%）。'),
                  _SliderRow(
                    label: '滚动柔缓度',
                    value: settings.featherFraction.clamp(0.06, 0.5),
                    min: 0.06,
                    max: 0.5,
                    valueText: '${(settings.featherFraction * 100).toInt()}%',
                    valueWidth: 44,
                    onChanged: settings.setFeatherFraction,
                  ),
                  const _Caption('柔缓度越大滚动越顺滑（跟得松），越小越紧贴。'),
                  _ToggleRow(
                    label: '智能自动断行',
                    value: settings.autoLineBreak,
                    onChanged: settings.setAutoLineBreak,
                  ),
                  const _Caption('在逗号、句号等气口处自动换行（每行约 7–11 字）；只影响显示排版，不改稿件原文。提词页「⋯ → 排版」里也能开关。'),
                ]),
                _section('固定速度模式', [
                  _SliderRow(
                    label: '滚动速度',
                    // 与提词页滚动速度面板同口径：每档 6 pt/s（档位 13 ≈ 78 pt/s，默认）
                    value: settings.autoSpeed.clamp(6.0, 180.0),
                    min: 6,
                    max: 180,
                    divisions: 29,
                    valueText: '${settings.autoSpeed.round()}',
                    valueWidth: 40,
                    onChanged: (v) => settings.setAutoSpeed(((v / 6).round() * 6).toDouble()),
                  ),
                  _Caption('当前档位 ${(settings.autoSpeed / 6).round()}（提词页「⋯ → 速度」面板可调）。'),
                ]),
                _section('镜像翻转（提词器玻璃反射用）', [
                  _ToggleRow(
                    label: '水平镜像',
                    value: settings.mirrorH,
                    onChanged: settings.setMirrorH,
                  ),
                  _ToggleRow(
                    label: '垂直镜像',
                    value: settings.mirrorV,
                    onChanged: settings.setMirrorV,
                  ),
                ]),
                _section('录制', [
                  _CountdownPicker(
                    value: settings.recordCountdown,
                    onChanged: settings.setRecordCountdown,
                  ),
                  const _Caption('按下录制键后先显示倒计时再开始录制（倒计时结束才真正开录，前几秒不进视频）；倒计时中再点一下录制键可取消。'),
                ]),
                _section('版本与更新', [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '当前版本 V$appVersion',
                        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: Colors.white),
                      ),
                    ),
                  ),
                  const Divider(height: 0.5, thickness: 0.5, indent: 16, color: Color(0x24FFFFFF)),
                  const _Disclosure(title: '历史更新记录', entries: kUpdateLog),
                ]),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _section(String title, List<Widget> children) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(32, 20, 20, 8),
          child: Text(
            title,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: Colors.white.withValues(alpha: 0.55)),
          ),
        ),
        Container(
          margin: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: const Color(0xFF1C1C1E),
            borderRadius: BorderRadius.circular(12),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(children: children),
        ),
      ],
    );
  }
}

class _Caption extends StatelessWidget {
  const _Caption(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 2),
      child: Text(
        text,
        style: TextStyle(fontSize: 12, height: 1.3, color: Colors.white.withValues(alpha: 0.45)),
      ),
    );
  }
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.valueText,
    required this.valueWidth,
    required this.onChanged,
    this.divisions,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final int? divisions;
  final String valueText;
  final double valueWidth;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Text(label, style: const TextStyle(fontSize: 17, color: Colors.white)),
            Expanded(
              child: SliderTheme(
                data: SliderThemeData(
                  trackHeight: 4,
                  activeTrackColor: CueLineColors.accentRed,
                  inactiveTrackColor: Colors.white.withValues(alpha: 0.18),
                  thumbColor: Colors.white,
                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 10),
                ),
                child: Slider(
                  key: Key('slider-$label'),
                  value: value,
                  min: min,
                  max: max,
                  divisions: divisions,
                  onChanged: onChanged,
                ),
              ),
            ),
            SizedBox(
              width: valueWidth,
              child: Text(
                valueText,
                textAlign: TextAlign.right,
                style: const TextStyle(
                  fontSize: 15,
                  color: Colors.white70,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ToggleRow extends StatelessWidget {
  const _ToggleRow({required this.label, required this.value, required this.onChanged});

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 46,
      child: Padding(
        padding: const EdgeInsets.only(left: 16, right: 8),
        child: Row(
          children: [
            Expanded(child: Text(label, style: const TextStyle(fontSize: 17, color: Colors.white))),
            Switch(
              key: Key('toggle-$label'),
              value: value,
              onChanged: onChanged,
              activeThumbColor: Colors.white,
              activeTrackColor: CueLineColors.accentRed,
              inactiveThumbColor: Colors.white,
              inactiveTrackColor: Colors.white.withValues(alpha: 0.18),
            ),
          ],
        ),
      ),
    );
  }
}

/// 录制倒计时选择：关闭 / 3 秒 / 5 秒 / 7 秒（分段控件）
class _CountdownPicker extends StatelessWidget {
  const _CountdownPicker({required this.value, required this.onChanged});

  final int value;
  final ValueChanged<int> onChanged;

  static const List<(int, String)> _options = [(0, '关闭'), (3, '3 秒'), (5, '5 秒'), (7, '7 秒')];

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Container(
        height: 34,
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(9),
        ),
        child: Row(
          children: [
            for (final (v, title) in _options)
              Expanded(
                child: GestureDetector(
                  key: Key('countdown-$v'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onChanged(v),
                  child: Container(
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: v == value ? Colors.white.withValues(alpha: 0.20) : Colors.transparent,
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: Text(
                      title,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: v == value ? FontWeight.w700 : FontWeight.w500,
                        color: Colors.white.withValues(alpha: v == value ? 1.0 : 0.75),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 折叠面板「历史更新记录」
class _Disclosure extends StatefulWidget {
  const _Disclosure({required this.title, required this.entries});

  final String title;
  final List<UpdateEntry> entries;

  @override
  State<_Disclosure> createState() => _DisclosureState();
}

class _DisclosureState extends State<_Disclosure> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GestureDetector(
          key: const Key('updateLogDisclosure'),
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => _expanded = !_expanded),
          child: SizedBox(
            height: 46,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Expanded(
                    child: Text(widget.title, style: const TextStyle(fontSize: 17, color: Colors.white)),
                  ),
                  AnimatedRotation(
                    turns: _expanded ? 0.25 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: Icon(Icons.chevron_right, size: 20, color: Colors.white.withValues(alpha: 0.45)),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_expanded)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final entry in widget.entries)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(entry.version, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.white)),
                            const Spacer(),
                            Text(entry.date, style: TextStyle(fontSize: 12, color: Colors.white.withValues(alpha: 0.5))),
                          ],
                        ),
                        for (final item in entry.items)
                          Padding(
                            padding: const EdgeInsets.only(top: 5),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('•', style: TextStyle(fontSize: 12, color: Colors.white.withValues(alpha: 0.6))),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(item, style: TextStyle(fontSize: 12, height: 1.35, color: Colors.white.withValues(alpha: 0.62))),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

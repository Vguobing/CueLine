import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/script_repository.dart';
import '../library/library_page.dart';
import '../models/script_item.dart';
import '../prompter/prompter_tab_page.dart';
import '../settings/settings_page.dart';
import 'chrome_state.dart';
import 'debug_scenario.dart';
import 'settings_store.dart';
import 'theme.dart';

/// CueLine 跨平台 App 根（M3：界面复刻 V0.0.049，无相机）
class CueLineApp extends StatelessWidget {
  const CueLineApp({super.key, required this.settings, required this.repo});

  final SettingsStore settings;
  final ScriptRepository repo;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CueLine',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: Colors.black,
        canvasColor: Colors.black,
        colorScheme: const ColorScheme.dark(
          primary: CueLineColors.accentRed,
          secondary: CueLineColors.accentRed,
          surface: Color(0xFF1C1C1E),
        ),
        splashFactory: InkSparkle.splashFactory,
        highlightColor: Colors.transparent,
      ),
      home: RootView(settings: settings, repo: repo),
    );
  }
}

/// 根容器（对应 iOS `RootView`）：
/// - tag 约定：0 = 文稿 · 1 = 拍摄 · 2 = 设置；默认页 = 拍摄（V0.0.049 D1）
/// - 自绘全宽固定底栏（拍摄 · 文稿 · 设置，贴底铺满）；全屏提词台时隐藏
/// - 拍摄页隐藏系统状态栏（自绘顶部状态行）
class RootView extends StatefulWidget {
  const RootView({super.key, required this.settings, required this.repo, this.initialTab = 1});

  final SettingsStore settings;
  final ScriptRepository repo;
  final int initialTab;

  @override
  State<RootView> createState() => _RootViewState();
}

class _RootViewState extends State<RootView> {
  late int _tab = DebugScenario.active ? 1 : widget.initialTab;
  final ChromeState _chrome = ChromeState();

  @override
  void initState() {
    super.initState();
    if (DebugScenario.isOn('library') || DebugScenario.isOn('editor')) _tab = 0;
    if (DebugScenario.isOn('settings')) _tab = 2;
    widget.repo.seedSamplesIfNeeded();
    _chrome.addListener(_onChromeChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _applySystemUi());
  }

  @override
  void dispose() {
    _chrome.removeListener(_onChromeChanged);
    _chrome.dispose();
    // 恢复系统状态栏（离开页面时兜底）
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void _onChromeChanged() {
    if (mounted) setState(() {});
  }

  /// 拍摄页（tab 1）使用自绘状态行：隐藏系统状态栏；其余页面显示系统状态栏
  void _applySystemUi() {
    if (_tab == 1) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual, overlays: const []);
      SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle.light);
    } else {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual, overlays: SystemUiOverlay.values);
      SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle.light);
    }
  }

  void _selectTab(int tag) {
    if (_tab == tag) return;
    HapticFeedback.lightImpact();
    setState(() => _tab = tag);
    _applySystemUi();
  }

  /// 行尾「▶ 提词」/ 编辑页「▶ 开始提词」：设为当前提词稿并切到拍摄页
  void _openInPrompter(ScriptItem item) {
    HapticFeedback.lightImpact();
    widget.settings.setLastScriptID(item.id);
    _selectTab(1);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          Positioned.fill(
            child: IndexedStack(
              index: _tab,
              children: [
                // 0 = 文稿
                LibraryPage(
                  settings: widget.settings,
                  repo: widget.repo,
                  onOpenPrompter: _openInPrompter,
                ),
                // 1 = 拍摄
                PrompterTabPage(
                  settings: widget.settings,
                  repo: widget.repo,
                  chrome: _chrome,
                  isActive: _tab == 1,
                ),
                // 2 = 设置
                SettingsPage(settings: widget.settings),
              ],
            ),
          ),
          if (!_chrome.isStageMode)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: BottomTabBar(selection: _tab, onSelect: _selectTab),
            ),
        ],
      ),
    );
  }
}

/// 底部固定栏（自绘）：全宽贴底、左右铺满，顶部细分隔线 + 深色玻璃底，底部安全区由背景延伸铺满。
/// 三项等距：拍摄（最左，红色相机图标）· 文稿 · 设置；选中项白色加粗，其余灰。
class BottomTabBar extends StatelessWidget {
  const BottomTabBar({super.key, required this.selection, required this.onSelect});

  final int selection;
  final void Function(int tag) onSelect;

  @override
  Widget build(BuildContext context) {
    final bottomInset = ScreenInsets.bottom(context);
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color.fromARGB(242, 22, 24, 30), Color.fromARGB(255, 7, 8, 10)],
        ),
      ),
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(height: 0.5, color: Colors.white.withValues(alpha: 0.15)),
          SizedBox(
            height: RootChrome.bottomBarHeight,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                children: [
                  Expanded(
                    child: _TabButton(
                      key: const Key('tabShoot'),
                      title: '拍摄',
                      icon: Icons.camera_alt,
                      selected: selection == 1,
                      iconTint: CueLineColors.accentRed,
                      onTap: () => onSelect(1),
                    ),
                  ),
                  Expanded(
                    child: _TabButton(
                      key: const Key('tabScripts'),
                      title: '文稿',
                      icon: Icons.description,
                      selected: selection == 0,
                      onTap: () => onSelect(0),
                    ),
                  ),
                  Expanded(
                    child: _TabButton(
                      key: const Key('tabSettings'),
                      title: '设置',
                      icon: Icons.settings,
                      selected: selection == 2,
                      onTap: () => onSelect(2),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TabButton extends StatelessWidget {
  const _TabButton({
    super.key,
    required this.title,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.iconTint,
  });

  final String title;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;
  final Color? iconTint;

  @override
  Widget build(BuildContext context) {
    final iconColor = iconTint ?? (selected ? Colors.white : CueLineColors.tabIdle);
    final textColor = selected ? Colors.white : CueLineColors.tabIdle;
    return Semantics(
      button: true,
      selected: selected,
      label: title,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              height: 22,
              child: Icon(icon, size: 20, color: iconColor),
            ),
            const SizedBox(height: 4),
            Text(
              title,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                letterSpacing: 0.5,
                color: textColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

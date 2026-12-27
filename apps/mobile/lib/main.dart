import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/app.dart';
import 'app/debug_scenario.dart';
import 'app/settings_store.dart';
import 'data/script_repository.dart';
import 'prompter/native_bridge.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  // M4：探测原生插件（相机 / 语音 / 亮度）；无插件环境自动回退占位实现
  await NativeBridge.probe();
  final settings = SettingsStore(prefs);
  final repo = ScriptRepository(prefs);
  // 仅 DEBUG：`-cuelineShot <场景>` 启动参数直达指定界面（截图验收用，release 无影响）
  final shot = prefs.getString('cuelineShot');
  if (shot != null && shot.isNotEmpty) {
    assert(() {
      DebugScenario.value = shot;
      return true;
    }());
    if (DebugScenario.active) {
      repo.seedSamplesIfNeeded();
      if (repo.byId(settings.lastScriptID) == null && repo.items.isNotEmpty) {
        settings.setLastScriptID(repo.items.first.id);
      }
    }
  }
  runApp(CueLineApp(settings: settings, repo: repo));
}

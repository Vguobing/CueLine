import 'package:cueline/app/settings_store.dart';
import 'package:cueline/data/script_repository.dart';
import 'package:cueline/models/script_item.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 把测试画布设成 iPhone 竖屏逻辑尺寸 402×874（安全区上 59 / 下 34），与 iOS 真机同口径
void usePhoneSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(402 * 3, 874 * 3);
  tester.view.devicePixelRatio = 3.0;
  const pad = FakeViewPadding(top: 59 * 3, bottom: 34 * 3);
  tester.view.viewPadding = pad;
  tester.view.padding = pad;
  addTearDown(tester.view.reset);
}

Future<(SettingsStore, ScriptRepository)> makeDeps([Map<String, Object> initial = const {}]) async {
  SharedPreferences.setMockInitialValues(initial);
  final prefs = await SharedPreferences.getInstance();
  return (SettingsStore(prefs), ScriptRepository(prefs));
}

/// 预置示例稿并选中一篇为当前提词稿（默认第 1 篇长稿；content 指定时新建一篇测试稿）
Future<(SettingsStore, ScriptRepository, ScriptItem)> makePrompterDeps({
  int sampleIndex = 0,
  String? content,
}) async {
  final (store, repo) = await makeDeps();
  repo.seedSamplesIfNeeded();
  final item = content != null ? repo.add(title: '测试稿', content: content) : repo.items[sampleIndex];
  store.setLastScriptID(item.id);
  return (store, repo, item);
}

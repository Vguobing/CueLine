import 'package:cueline/app/settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<SettingsStore> storeWith([Map<String, Object> initial = const {}]) async {
  SharedPreferences.setMockInitialValues(initial);
  final prefs = await SharedPreferences.getInstance();
  return SettingsStore(prefs);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SettingsStore 默认值（与 iOS @AppStorage 对齐）', () {
    test('全部键的默认值', () async {
      final s = await storeWith();
      expect(s.fontSize, 33.0);
      expect(s.lineHeightRatio, 1.15);
      expect(s.textMargin, 0.10);
      expect(s.textAlign, 'left');
      expect(s.autoLineBreak, true);
      expect(s.featherFraction, 0.13);
      expect(s.readLineFraction, 0.56);
      expect(s.autoSpeed, 78.0);
      expect(s.recordCountdown, 3);
      expect(s.panelHeightLevel, 1);
      expect(s.panelTopOffset, 0.0);
      expect(s.mirrorH, false);
      expect(s.mirrorV, false);
      expect(s.beautyEnabled, true);
      expect(s.beautySmooth, 30);
      expect(s.beautyBright, 15);
      expect(s.beautyClear, 20);
      expect(s.panelOpacity, 0.35);
      expect(s.lastScriptID, '');
    });
  });

  group('写入与通知', () {
    test('写入后读取一致并通知监听者；写相同值不通知', () async {
      final s = await storeWith();
      var notified = 0;
      s.addListener(() => notified++);
      s.setFontSize(40);
      expect(s.fontSize, 40);
      expect(notified, 1);
      s.setFontSize(40);
      expect(notified, 1);
      s.setBeautySmooth(50);
      expect(s.beautySmooth, 50);
      s.setMirrorH(true);
      expect(s.mirrorH, true);
      s.setTextAlign('center');
      expect(s.textAlign, 'center');
      s.setLastScriptID('abc');
      expect(s.lastScriptID, 'abc');
      expect(notified, 5);
    });

    test('同类型数值跨 int/double 读取兼容', () async {
      final s = await storeWith({'fontSize': 36, 'autoSpeed': 90});
      expect(s.fontSize, 36.0);
      expect(s.autoSpeed, 90.0);
    });
  });

  group('迁移（V0.0.047 / V0.0.048）', () {
    test('旧默认浓度 80% / 55% → 新默认 35%', () async {
      expect((await storeWith({'panelOpacity': 0.80})).panelOpacity, 0.35);
      expect((await storeWith({'panelOpacity': 0.55})).panelOpacity, 0.35);
    });

    test('用户手动调过的浓度不动', () async {
      expect((await storeWith({'panelOpacity': 0.60})).panelOpacity, 0.60);
      expect((await storeWith({'panelOpacity': 0.45})).panelOpacity, 0.45);
    });

    test('高度档位 2（大）→ 1（中），一次性迁移（带标记）', () async {
      final s = await storeWith({'panelHeightLevel': 2});
      expect(s.panelHeightLevel, 1);
      // 迁移后用户再手动选「大」：标记已写入，不会被反复改回
      s.setPanelHeightLevel(2);
      SharedPreferences.setMockInitialValues({
        'panelHeightLevel': 2,
        'panelHeightLevelDefaultMigrated048': true,
      });
      final prefs = await SharedPreferences.getInstance();
      expect(SettingsStore(prefs).panelHeightLevel, 2);
    });

    test('高度档位非 2 不动', () async {
      expect((await storeWith({'panelHeightLevel': 0})).panelHeightLevel, 0);
    });
  });

  group('DEBUG 重置', () {
    test('-resetSettings 17 键还原为默认；panelOpacity / lastScriptID 保留', () async {
      final s = await storeWith({
        'fontSize': 40,
        'beautySmooth': 60,
        'panelOpacity': 0.6,
        'lastScriptID': 'keep-me',
      });
      expect(SettingsStore.resettableKeys.length, 17);
      s.resetSettingsForDebug();
      expect(s.fontSize, 33.0);
      expect(s.beautySmooth, 30);
      expect(s.panelOpacity, 0.6, reason: '外观浓度属于用户偏好，重置不动它');
      expect(s.lastScriptID, 'keep-me');
    });
  });
}

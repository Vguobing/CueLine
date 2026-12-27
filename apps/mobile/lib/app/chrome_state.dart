import 'package:flutter/foundation.dart';

/// 根容器共享的界面状态（对应 iOS `RootChromeState`）：全屏提词台显示时隐藏底部固定栏
class ChromeState extends ChangeNotifier {
  bool _isStageMode = false;

  bool get isStageMode => _isStageMode;

  void setStageMode(bool v) {
    if (_isStageMode == v) return;
    _isStageMode = v;
    notifyListeners();
  }
}

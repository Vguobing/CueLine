import 'generated/pinyin_data.dart';

/// 拼音音近键（移植自 `CueCore/PhoneticKey`）。
///
/// 汉字 → 无声调拼音的表由 `tool/gen_maps.swift` 在 macOS 上用与 Swift 完全相同的
/// CoreFoundation 变换生成（`kCFStringTransformMandarinLatin` + 去声调 + 小写），
/// 因此与 iOS 原生版逐个汉字的读音完全一致。
class PhoneticKey {
  PhoneticKey._();

  /// 汉字 → 无声调拼音（懒加载：首次使用时把按读音分组的表展开成单字索引）
  static final Map<String, String> _charToPinyin = _buildIndex();

  static Map<String, String> _buildIndex() {
    final index = <String, String>{};
    kPinyinGroups.forEach((key, chars) {
      for (final r in chars.runes) {
        index[String.fromCharCode(r)] = key;
      }
    });
    return index;
  }

  /// 单个汉字 → 无声调拼音（如「你」→ "ni"）。
  /// 表外的字符（生僻字 / 非汉字）退回原字符，保证键非空且稳定（同 Swift 的失败兜底）。
  static String pinyinKey(String hanzi) => _charToPinyin[hanzi] ?? hanzi;

  /// 宽松键：zh/ch/sh → z/c/s 折叠，容忍平翘舌口音
  static String looseKey(String key) {
    var s = key;
    s = s.replaceAll('zh', 'z');
    s = s.replaceAll('ch', 'c');
    s = s.replaceAll('sh', 's');
    return s;
  }

  /// 去掉组合声调符号（U+0300~U+036F）。对应 Swift 的 NFD 分解 + 过滤。
  static String stripToneMarks(String s) {
    final decomposed = _toNfd(s);
    final out = StringBuffer();
    for (final r in decomposed.runes) {
      if (r >= 0x0300 && r <= 0x036F) continue;
      out.writeCharCode(r);
    }
    return out.toString();
  }

  /// 最小 NFD：把带声调的拉丁元音（拼音声调只落在 a/e/i/o/u/ü 上）拆成基字母 + 组合符号。
  /// 仅用于自检/测试；生成表时已在 Swift 侧用系统 NFD 处理。
  static String _toNfd(String s) {
    const table = <int, String>{
      0x0101: 'a\u0304', 0x00E1: 'a\u0301', 0x01CE: 'a\u030C', 0x00E0: 'a\u0300', //
      0x0113: 'e\u0304', 0x00E9: 'e\u0301', 0x011B: 'e\u030C', 0x00E8: 'e\u0300',
      0x012B: 'i\u0304', 0x00ED: 'i\u0301', 0x01D0: 'i\u030C', 0x00EC: 'i\u0300',
      0x014D: 'o\u0304', 0x00F3: 'o\u0301', 0x01D2: 'o\u030C', 0x00F2: 'o\u0300',
      0x016B: 'u\u0304', 0x00FA: 'u\u0301', 0x01D4: 'u\u030C', 0x00F9: 'u\u0300',
      0x01D6: 'u\u0308\u0304', 0x01D8: 'u\u0308\u0301', 0x01DA: 'u\u0308\u030C',
      0x01DC: 'u\u0308\u0300', 0x00FC: 'u\u0308', 0x00EA: 'e\u0302', 0x00E2: 'a\u0302',
    };
    final out = StringBuffer();
    for (final r in s.runes) {
      final mapped = table[r];
      if (mapped != null) {
        out.write(mapped);
      } else {
        out.writeCharCode(r);
      }
    }
    return out.toString();
  }
}

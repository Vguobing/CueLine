import 'generated/t2s_data.dart';

/// 文本归一化（移植自 `CueCore/TextNormalizer.swift`）。
///
/// 归一化流水线：全半角 → 繁转简 → 小写 → 独立数字串转中文读法 → 去标点符号。
/// 稿件与识别结果必须走同一套流水线，保证两侧可比。
class TextNormalizer {
  TextNormalizer._();

  /// 中文数字字符（数字读法归一用）
  static const List<String> _digitChinese = [
    '零', '一', '二', '三', '四', '五', '六', '七', '八', '九', //
  ];

  static String normalize(String raw) {
    var s = raw;

    // 1. 全角 → 半角
    s = _fullwidthToHalfwidth(s);
    // 2. 繁体 → 简体
    s = _traditionalToSimplified(s);
    // 3. 英文统一小写
    s = s.toLowerCase();

    // 4. 独立数字串 → 中文数字读法（如 2026 → 二零二六）。
    //    仅处理两侧不紧邻字母/数字的数字串（"iPhone17" 这类词内数字保留原样）。
    s = _convertStandaloneDigits(s);

    // 5. 去标点：只保留汉字、拉丁字母和空格；连字符替换为空格（"state-of-the-art" → 三个词）
    s = s.replaceAll('-', ' ');
    s = s.replaceAll('–', ' ');
    s = s.replaceAll('—', ' ');
    final out = StringBuffer();
    for (final v in s.runes) {
      final isHan = (v >= 0x4E00 && v <= 0x9FFF) || (v >= 0x3400 && v <= 0x4DBF);
      final isLatin = (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A);
      final isSpace = v == 0x20;
      if (isHan || isLatin || isSpace) {
        out.writeCharCode(v);
      } else if (v == 0x09 || v == 0x0A || v == 0x0D) {
        out.writeCharCode(0x20); // 换行/制表符当作词分隔
      }
      // 其余（标点、emoji、符号）丢弃
    }
    return out.toString();
  }

  /// 全角 → 半角（对应系统 `.fullwidthToHalfwidth` 变换的常用区段）。
  static String _fullwidthToHalfwidth(String s) {
    final out = StringBuffer();
    for (final v in s.runes) {
      if (v >= 0xFF01 && v <= 0xFF5E) {
        out.writeCharCode(v - 0xFEE0);
      } else if (v == 0x3000) {
        out.writeCharCode(0x20);
      } else if (v == 0xFF5F) {
        out.writeCharCode(0x2985);
      } else if (v == 0xFF60) {
        out.writeCharCode(0x2986);
      } else if (v >= 0xFFE0 && v <= 0xFFE6) {
        const map = [0xA2, 0xA3, 0xAC, 0xAF, 0xA6, 0xA5, 0x20A9];
        out.writeCharCode(map[v - 0xFFE0]);
      } else {
        out.writeCharCode(v);
      }
    }
    return out.toString();
  }

  /// 繁体 → 简体（逐字查表，表由 `tool/gen_maps.swift` 用与 Swift 相同的系统变换生成）。
  static String _traditionalToSimplified(String s) {
    final out = StringBuffer();
    for (final v in s.runes) {
      final ch = String.fromCharCode(v);
      out.write(kTraditionalToSimplified[ch] ?? ch);
    }
    return out.toString();
  }

  /// 独立数字串 → 中文数字（逐位读法）。两侧同样处理，因此「2026」与「二零二六」可互相匹配。
  static String _convertStandaloneDigits(String s) {
    final scalars = s.runes.toList();
    final out = StringBuffer();
    var i = 0;
    while (i < scalars.length) {
      final v = scalars[i];
      if (v >= 0x30 && v <= 0x39) {
        // 先找出完整数字串，再判断边界（串内邻居必是数字，不能逐字判断）
        var end = i;
        while (end + 1 < scalars.length &&
            scalars[end + 1] >= 0x30 &&
            scalars[end + 1] <= 0x39) {
          end += 1;
        }
        final prev = i > 0 ? scalars[i - 1] : 0;
        final next = end + 1 < scalars.length ? scalars[end + 1] : 0;
        if (_isLetterOrDigit(prev) || _isLetterOrDigit(next)) {
          // 词内数字（如 iPhone17）保留原样
          for (var k = i; k <= end; k++) {
            out.writeCharCode(scalars[k]);
          }
        } else {
          for (var k = i; k <= end; k++) {
            final d = scalars[k] - 0x30;
            out.write(_digitChinese[d]);
          }
        }
        i = end + 1;
        continue;
      }
      out.writeCharCode(v);
      i += 1;
    }
    return out.toString();
  }

  static bool _isLetterOrDigit(int v) {
    final isDigit = v >= 0x30 && v <= 0x39;
    final isLatin = (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A);
    return isDigit || isLatin;
  }
}

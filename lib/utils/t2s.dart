import 't2s_table.dart';

/// 把字串逐字轉成簡體（搜尋與搜尋建議送出前使用）；表中沒有的字原樣保留。
String toSimplified(String input) {
  if (input.isEmpty) return input;
  final out = StringBuffer();
  for (final cu in input.codeUnits) {
    var lo = 0;
    var hi = kT2sKeys.length - 1;
    var found = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final k = kT2sKeys.codeUnitAt(mid);
      if (k == cu) {
        found = mid;
        break;
      } else if (k < cu) {
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    out.writeCharCode(found >= 0 ? kT2sValues.codeUnitAt(found) : cu);
  }
  return out.toString();
}

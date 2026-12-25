import 'dart:async';
import 'package:flutter/material.dart';

/// 右上角時鐘（HH:mm）。
///
/// * 只在畫面看得到時計時：所在分頁被 IndexedStack 藏起來，或整個首頁被
///   播放器蓋住時，計時器會停掉；重新出現時立刻校正一次。
/// * 對齊到下一個整分鐘才更新，不再每秒 setState。
class TimeDisplay extends StatefulWidget {
  final TextStyle? textStyle;

  const TimeDisplay({super.key, this.textStyle});

  @override
  State<TimeDisplay> createState() => _TimeDisplayState();
}

class _TimeDisplayState extends State<TimeDisplay> {
  Timer? _timer;
  bool _active = false;
  String _timeString = _format(DateTime.now());

  static String _format(DateTime now) {
    final h = now.hour.toString().padLeft(2, '0');
    final m = now.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 兩者都會建立依賴：可見性或 TickerMode 改變時會再進來這裡
    final active =
        Visibility.of(context) && TickerMode.valuesOf(context).enabled;
    if (active == _active) return;
    _active = active;
    if (active) {
      // 接下來就會 build，不需要 setState
      _timeString = _format(DateTime.now());
      _scheduleNextMinute();
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  void _scheduleNextMinute() {
    _timer?.cancel();
    final now = DateTime.now();
    final msIntoMinute = now.second * 1000 + now.millisecond;
    // 多等 50ms，確保醒來時已經跨過整分鐘
    _timer = Timer(Duration(milliseconds: 60000 - msIntoMinute + 50), _onTick);
  }

  void _onTick() {
    if (!mounted || !_active) return;
    final text = _format(DateTime.now());
    if (text != _timeString) {
      setState(() => _timeString = text);
    }
    _scheduleNextMinute();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Text(
      _timeString, // 'HH:mm'
      style:
          widget.textStyle ??
          const TextStyle(
            color: Colors.white,
            fontSize: 24,
            fontWeight: FontWeight.bold,
            shadows: [
              Shadow(blurRadius: 4, color: Colors.black, offset: Offset(0, 1)),
            ],
          ),
    );
  }
}

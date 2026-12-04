import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';

/// 起播分段计时（设置里「显示起播耗时」开启时生效）。
///
/// 从点击视频卡片（没有点击记录时从进入播放页）开始计时，在各阶段打点，
/// 首帧出现时弹出提示，显示每个阶段距起点的毫秒数，用于在真机上定位起播慢在哪里。
abstract final class StartupTrace {
  static int? _tapUs;
  static int? _originUs;
  static final List<(String, int)> _marks = [];

  static int get _nowUs => DateTime.now().microsecondsSinceEpoch;

  /// 点击视频卡片时调用；1 秒内的重复调用保留最早的一次
  static void tap() {
    final now = _nowUs;
    if (_tapUs case final last? when now - last < 1000000) return;
    _tapUs = now;
  }

  /// 进入播放页时调用，开始一次计时
  static void begin() {
    final tap = _tapUs;
    _tapUs = null;
    _marks.clear();
    if (!Pref.showStartupTime) {
      _originUs = null;
      return;
    }
    final now = _nowUs;
    if (tap != null && now - tap < 3000000) {
      _originUs = tap;
      _marks.add(('进入页面', (now - tap) ~/ 1000));
    } else {
      _originUs = now;
    }
  }

  static bool get active => _originUs != null;

  static void mark(String label) {
    final origin = _originUs;
    if (origin == null) return;
    _marks.add((label, (_nowUs - origin) ~/ 1000));
  }

  /// 首帧出现（或超时）时调用，弹出提示并结束本次计时
  static void finish(String label) {
    if (!active) return;
    mark(label);
    _originUs = null;
    final text = _marks.map((e) => '${e.$1} ${e.$2}ms').join('\n');
    _marks.clear();
    SmartDialog.showToast(
      '起播耗时（自点击起）\n$text',
      displayTime: const Duration(seconds: 6),
    );
  }

  static void cancel() {
    _originUs = null;
    _marks.clear();
  }
}

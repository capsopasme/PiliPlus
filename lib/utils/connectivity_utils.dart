import 'dart:async' show StreamSubscription;

import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:connectivity_plus/connectivity_plus.dart';

abstract final class ConnectivityUtils {
  /// 最近一次得到的网络类型，由系统网络变化回调更新（不轮询）
  static bool? _cachedIsWiFi;
  // 应用全生命周期监听，不需要取消
  // ignore: cancel_subscriptions
  static StreamSubscription<List<ConnectivityResult>>? _sub;

  static bool _isWiFi(List<ConnectivityResult> result) =>
      PlatformUtils.isMobile && result.contains(ConnectivityResult.wifi);

  static void _watch() {
    if (_sub != null || !PlatformUtils.isMobile) return;
    try {
      _sub = Connectivity().onConnectivityChanged.listen(
        (result) => _cachedIsWiFi = _isWiFi(result),
        onError: (_) => _cachedIsWiFi = null,
      );
    } catch (_) {}
  }

  /// 已知的网络类型（同步，可能为 null）。
  ///
  /// 打开视频时用它选择默认画质，免得每次都先走一趟平台通道再发播放地址请求。
  static bool? get cachedIsWiFi {
    if (!PlatformUtils.isMobile) return false;
    return _cachedIsWiFi;
  }

  static void warmup() {
    if (PlatformUtils.isMobile && _sub == null) {
      isWiFi.ignore();
    }
  }

  static Future<bool> get isWiFi async {
    try {
      final result = _isWiFi(await Connectivity().checkConnectivity());
      _cachedIsWiFi = result;
      _watch();
      return result;
    } catch (_) {
      return true;
    }
  }
}

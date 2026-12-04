import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/pages/common/common_list_controller.dart';
import 'package:PiliPlus/models/home/rcmd/result.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:dio/dio.dart' show Options;

class RcmdController extends CommonListController {
  late bool enableSaveLastData = Pref.enableSaveLastData;
  final bool appRcmd = Pref.appRcmd;

  int? lastRefreshAt;
  late bool savedRcmdTip = Pref.savedRcmdTip;

  @override
  bool get isEnd => false;

  @override
  void onInit() {
    super.onInit();
    page = 0;
    queryData();
  }

  /// app 端推荐：上一页最后一张卡片的 idx。官方客户端加载下一页时传它，
  /// 而不是页码；下拉刷新时传 0。
  int? _lastIdx;

  @override
  Future<LoadingState> customGetData() {
    if (!appRcmd) {
      return VideoHttp.rcmdVideoList(freshIdx: page, ps: 20);
    }
    return VideoHttp.rcmdVideoListApp(
      freshIdx: page == 0 ? 0 : (_lastIdx ?? page),
      isRefresh: page == 0,
    ).then((res) {
      if (res case Success(:final response)) {
        for (int i = response.length - 1; i >= 0; i--) {
          final idx = response[i].idx;
          if (idx != null) {
            _lastIdx = idx;
            break;
          }
        }
        _fillFaces(response);
      }
      return res;
    });
  }

  /// UP 主头像缓存（mid → face），整个应用生命周期内复用
  static final Map<int, String> _faceCache = <int, String>{};

  /// app 端推荐卡片不带 UP 主头像：先用缓存补上，缺的合并成一次批量请求，
  /// 回来后刷新列表。每页最多 2 个请求（主接口失败时换备用接口）。
  ///
  /// 这两个批量接口都要求登录（不带 Cookie 会返回 -101「账号未登录」），
  /// 所以必须带上当前登录账号；未登录时直接不请求，卡片显示灰色圆点。
  void _fillFaces(List<RcmdVideoItemAppModel> list) {
    final account = Accounts.main;
    if (!account.isLogin) return;
    final missing = <int>{};
    for (final item in list) {
      final owner = item.owner;
      if (owner is! RcmdOwner || owner.face != null) continue;
      final mid = owner.mid;
      if (mid == null || mid <= 0) continue;
      final cached = _faceCache[mid];
      if (cached != null) {
        owner.face = cached;
      } else {
        missing.add(mid);
      }
    }
    if (missing.isEmpty) return;
    _fetchFaces(missing.take(50).join(','), account).then((ok) {
      if (!ok || isClosed) return;
      var changed = false;
      for (final item in list) {
        final owner = item.owner;
        if (owner is RcmdOwner && owner.face == null) {
          final face = _faceCache[owner.mid];
          if (face != null) {
            owner.face = face;
            changed = true;
          }
        }
      }
      if (changed) loadingState.refresh();
    });
  }

  /// 批量取头像写入缓存，返回是否取到了数据
  static Future<bool> _fetchFaces(String uids, Account account) async {
    final options = Options(extra: {'account': account});
    try {
      // 主接口：data 是数组
      final res = await Request().get(
        'https://api.vc.bilibili.com/account/v1/user/cards',
        queryParameters: {'uids': uids},
        options: options,
      );
      final data = res.data;
      if (data is Map && data['code'] == 0 && data['data'] is List) {
        var got = false;
        for (final e in data['data'] as List) {
          if (e is Map) got = _putFace(e['mid'], e['face']) || got;
        }
        if (got) return true;
      }
      // 备用接口：data 是以 mid 为键的对象
      final res2 = await Request().get(
        'https://api.bilibili.com/x/polymer/pc-electron/v1/user/cards',
        queryParameters: {'uids': uids},
        options: Options(extra: {'account': account}),
      );
      final data2 = res2.data;
      if (data2 is Map && data2['code'] == 0 && data2['data'] is Map) {
        var got = false;
        for (final e in (data2['data'] as Map).values) {
          if (e is Map) got = _putFace(e['mid'], e['face']) || got;
        }
        return got;
      }
    } catch (_) {}
    return false;
  }

  static bool _putFace(Object? mid, Object? face) {
    final id = mid is int ? mid : (mid is String ? int.tryParse(mid) : null);
    if (id == null || face is! String || face.isEmpty) return false;
    _faceCache[id] = face;
    return true;
  }

  @override
  bool handleError(String? errMsg) {
    return enableSaveLastData;
  }

  @override
  void handleListResponse(List dataList) {
    if (enableSaveLastData && page == 0) {
      if (loadingState.value case Success(:final response)) {
        if (response != null && response.isNotEmpty) {
          if (savedRcmdTip) {
            lastRefreshAt = dataList.length;
          }
          if (response.length > 200) {
            dataList.addAll(response.take(50));
          } else {
            dataList.addAll(response);
          }
        }
      }
    }
  }

  @override
  Future<void> onRefresh() {
    page = 0;
    isEnd = false;
    return queryData();
  }
}

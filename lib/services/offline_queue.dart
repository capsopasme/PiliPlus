import 'dart:async';
import 'dart:math' show Random;

import 'package:PiliPlus/models_new/download/bili_download_entry_info.dart';
import 'package:PiliPlus/models_new/download/download_info.dart';
import 'package:PiliPlus/plugin/pl_player/models/play_repeat.dart';
import 'package:PiliPlus/services/download/download_service.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:get/get.dart';

/// 离线缓存的播放队列。[instance] 是用户保存的队列（跨播放页保留，重启后恢复）；
/// 点开队列之外的视频时，该播放页另用一个不落盘的临时队列，见 [openFor]。
///
/// 写盘只发生在队列内容/模式变化和切换曲目时（合并 1 秒内的多次修改），
/// 播放过程中不写，一首几分钟的歌只产生一次几百字节的写入。
class OfflineQueue {
  OfflineQueue._() : _saved = null {
    _load();
  }

  /// 临时队列：循环方式、听歌模式与 [saved] 共用，内容和随机状态独立
  OfflineQueue._temporary(OfflineQueue saved) : _saved = saved {
    shuffle.value = saved.shuffle.value;
    _service.flagNotifier.add(_sync);
  }

  /// 临时队列所依附的已保存队列；本身就是已保存队列时为 null
  final OfflineQueue? _saved;

  bool get isTemporary => _saved != null;

  static final OfflineQueue instance = OfflineQueue._();

  /// 离线队列可选的循环方式（没有「自动连播」）
  static const repeatModes = [
    PlayRepeat.listOrder,
    PlayRepeat.listCycle,
    PlayRepeat.singleCycle,
    PlayRepeat.pause,
  ];

  final items = RxList<BiliDownloadEntryInfo>();

  /// 当前（或最近一次）播放的位置
  final index = (-1).obs;
  late final Rx<PlayRepeat> repeat = _saved?.repeat ?? PlayRepeat.listOrder.obs;
  final shuffle = false.obs;

  /// 听歌模式：只解码音频、整首一次读入、后台不暂停
  late final RxBool audioOnly = _saved?.audioOnly ?? false.obs;

  /// 开启随机前的顺序（cid），关闭随机时恢复
  List<int>? _originalOrder;

  final _random = Random();
  Timer? _saveTimer;

  DownloadService get _service => Get.find<DownloadService>();

  BiliDownloadEntryInfo? get current {
    final i = index.value;
    return i >= 0 && i < items.length ? items[i] : null;
  }

  bool contains(BiliDownloadEntryInfo entry) =>
      items.any((e) => e.cid == entry.cid);

  // ---------------------------------------------------------------- 持久化

  /// 保存的队列在缓存列表读取完成前无法还原，先记下
  List<int>? _pendingCids;
  Object? _pendingCur;
  List<int>? _pendingOrig;

  void _load() {
    final raw = GStorage.video.get(VideoBoxKey.offlineQueue);
    if (raw is Map) {
      try {
        final repeatIdx = raw['repeat'];
        if (repeatIdx is int &&
            repeatIdx >= 0 &&
            repeatIdx < PlayRepeat.values.length) {
          final mode = PlayRepeat.values[repeatIdx];
          if (repeatModes.contains(mode)) repeat.value = mode;
        }
        shuffle.value = raw['shuffle'] == true;
        audioOnly.value = raw['audioOnly'] == true;
        final cids = (raw['cids'] as List?)?.whereType<int>().toList();
        if (cids != null && cids.isNotEmpty) {
          _pendingCids = cids;
          _pendingCur = raw['cur'];
          _pendingOrig = (raw['orig'] as List?)?.whereType<int>().toList();
        }
      } catch (_) {}
    }
    final service = _service;
    // 缓存服务是懒加载的，此时可能还没读完缓存目录
    _restorePending();
    if (_pendingCids != null) {
      service.waitForInitialization.then((_) => _restorePending());
    }
    // 删除缓存、重新读取缓存目录后同步队列
    service.flagNotifier.add(_sync);
  }

  void _restorePending() {
    final cids = _pendingCids;
    if (cids == null) return;
    if (items.isNotEmpty) {
      // 还原前已经设定了新队列
      _pendingCids = _pendingOrig = _pendingCur = null;
      return;
    }
    final byCid = _completedByCid();
    if (byCid.isEmpty) return;
    items.value = [
      for (final cid in cids) ?byCid[cid],
    ];
    final i = items.indexWhere((e) => e.cid == _pendingCur);
    index.value = i != -1 ? i : (items.isEmpty ? -1 : 0);
    if (shuffle.value) _originalOrder = _pendingOrig;
    _pendingCids = _pendingOrig = _pendingCur = null;
  }

  Map<int, BiliDownloadEntryInfo> _completedByCid() => {
    for (final e in _service.downloadList)
      if (e.isCompleted) e.cid: e,
  };

  /// 用缓存列表中的最新对象替换队列条目，去掉已删除的
  void _sync() {
    if (items.isEmpty) return;
    final byCid = _completedByCid();
    final cur = current?.cid;
    final list = [
      for (final e in items) ?byCid[e.cid],
    ];
    if (list.length == items.length &&
        list.indexed.every((e) => identical(e.$2, items[e.$1]))) {
      return;
    }
    items.value = list;
    final i = list.indexWhere((e) => e.cid == cur);
    index.value = i != -1 ? i : (list.isEmpty ? -1 : 0);
    _scheduleSave();
  }

  void _scheduleSave() {
    if (isTemporary) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 1), _save);
  }

  void _save() {
    _saveTimer = null;
    GStorage.video.put(VideoBoxKey.offlineQueue, {
      'cids': [for (final e in items) e.cid],
      'cur': current?.cid,
      'repeat': repeat.value.index,
      'shuffle': shuffle.value,
      'audioOnly': audioOnly.value,
      if (shuffle.value && _originalOrder != null) 'orig': _originalOrder,
    });
  }

  // ---------------------------------------------------------------- 设定队列

  static List<BiliDownloadEntryInfo> _dedupeCompleted(
    Iterable<BiliDownloadEntryInfo> list,
  ) {
    final seen = <int>{};
    return [
      for (final e in list)
        if (e.isCompleted && seen.add(e.cid)) e,
    ];
  }

  /// 把合集/分P展开成可播放的条目（按集数排序，只取已完成的）
  static List<BiliDownloadEntryInfo> expandSeasons(
    Iterable<DownloadSeasonInfo> seasons,
  ) {
    return _dedupeCompleted(
      seasons.expand(
        (season) => season.pages.expand(
          (page) => page.entries.toList()..sort(downloadEntrySort),
        ),
      ),
    );
  }

  /// 全部已完成的缓存，顺序与缓存页一致（最近更新的视频在前，同一视频的分P按集数）
  List<BiliDownloadEntryInfo> libraryEntries() {
    final groups = <String, List<BiliDownloadEntryInfo>>{};
    for (final e in _service.downloadList) {
      if (!e.isCompleted) continue;
      final key = e.seasonInfo != null ? 's:${e.seasonInfo!.id}' : e.pageId;
      (groups[key] ??= []).add(e);
    }
    return _dedupeCompleted(
      groups.values.expand((list) => list..sort(downloadEntrySort)),
    );
  }

  /// 用 [list] 替换队列，从 [start] 开始播放。
  ///
  /// [shuffle] 为空时沿用当前的随机设置。
  void setQueue(
    Iterable<BiliDownloadEntryInfo> list, {
    BiliDownloadEntryInfo? start,
    bool? shuffle,
  }) {
    final entries = _dedupeCompleted(list);
    if (entries.isEmpty) {
      // 缓存列表尚未读完等情况：至少保证正在打开的视频在队列中
      if (start == null) return;
      entries.add(start);
    }
    if (shuffle != null) this.shuffle.value = shuffle;
    int startIdx = start == null
        ? 0
        : entries.indexWhere((e) => e.cid == start.cid);
    if (startIdx == -1) {
      entries.insert(0, start!);
      startIdx = 0;
    }
    if (this.shuffle.value) {
      _originalOrder = [for (final e in entries) e.cid];
      final first = start == null
          ? entries.removeAt(_random.nextInt(entries.length))
          : entries.removeAt(startIdx);
      entries
        ..shuffle(_random)
        ..insert(0, first);
      startIdx = 0;
    } else {
      _originalOrder = null;
    }
    items.value = entries;
    index.value = startIdx;
    _scheduleSave();
  }

  /// 打开离线播放页时为 [entry] 选定队列：
  /// - 已在保存的队列中：沿用它并跳到该位置；
  /// - 保存的队列为空：以 [context]（所在列表，缺省为全部缓存）建立队列；
  /// - 否则返回一个临时队列，保存的队列原样不动。
  static OfflineQueue openFor(
    BiliDownloadEntryInfo entry, [
    List<BiliDownloadEntryInfo>? context,
  ]) {
    // 重启后缓存目录读得较晚时，先把保存的队列还原出来再判断
    final saved = instance.._restorePending();
    final i = saved.items.indexWhere((e) => e.cid == entry.cid);
    if (i != -1) {
      return saved..setIndex(i);
    }
    final queue = saved.items.isEmpty ? saved : OfflineQueue._temporary(saved);
    return queue..setQueue(context ?? queue.libraryEntries(), start: entry);
  }

  /// 播放页关闭时调用；对保存的队列无效
  void release() {
    if (isTemporary) _service.flagNotifier.remove(_sync);
  }

  /// 追加到队尾，返回实际新增的数量
  int addAll(Iterable<BiliDownloadEntryInfo> list) {
    final existing = {for (final e in items) e.cid};
    final added = [
      for (final e in _dedupeCompleted(list))
        if (!existing.contains(e.cid)) e,
    ];
    if (added.isEmpty) return 0;
    items.addAll(added);
    _originalOrder?.addAll(added.map((e) => e.cid));
    if (index.value == -1) index.value = 0;
    _scheduleSave();
    return added.length;
  }

  /// 插到当前曲目之后（已在队列中的会移过来）
  void playNext(Iterable<BiliDownloadEntryInfo> list) {
    final entries = _dedupeCompleted(list);
    final cur = current;
    entries.removeWhere((e) => e.cid == cur?.cid);
    if (entries.isEmpty) return;
    final cids = {for (final e in entries) e.cid};
    final remaining = items.where((e) => !cids.contains(e.cid)).toList();
    final curIdx = cur == null
        ? -1
        : remaining.indexWhere((e) => e.cid == cur.cid);
    remaining.insertAll(curIdx + 1, entries);
    _originalOrder
      ?..removeWhere(cids.contains)
      ..addAll(cids);
    items.value = remaining;
    index.value = curIdx == -1 ? 0 : curIdx;
    _scheduleSave();
  }

  /// 移除；当前曲目不可移除
  void removeAt(int i) {
    if (i < 0 || i >= items.length || i == index.value) return;
    final removed = items.removeAt(i);
    _originalOrder?.remove(removed.cid);
    if (i < index.value) index.value--;
    _scheduleSave();
  }

  /// 拖动排序。[newIndex] 为移除原位置之后的目标位置（onReorderItem 的约定）
  void move(int oldIndex, int newIndex) {
    if (oldIndex == newIndex ||
        oldIndex < 0 ||
        oldIndex >= items.length ||
        newIndex < 0 ||
        newIndex >= items.length) {
      return;
    }
    final cur = current;
    final item = items.removeAt(oldIndex);
    items.insert(newIndex, item);
    if (cur != null) index.value = items.indexOf(cur);
    _scheduleSave();
  }

  /// 清空队列，保留 [keep]（正在播放的曲目）
  void clear({BiliDownloadEntryInfo? keep}) {
    if (keep != null) {
      items.value = [keep];
      index.value = 0;
      _originalOrder = shuffle.value ? [keep.cid] : null;
    } else {
      items.clear();
      index.value = -1;
      _originalOrder = null;
    }
    _scheduleSave();
  }

  // ---------------------------------------------------------------- 模式

  void setRepeat(PlayRepeat mode) {
    if (!repeatModes.contains(mode) || repeat.value == mode) return;
    repeat.value = mode;
    (_saved ?? this)._scheduleSave();
  }

  void cycleRepeat() {
    final i = repeatModes.indexOf(repeat.value);
    setRepeat(repeatModes[(i + 1) % repeatModes.length]);
  }

  void setAudioOnly(bool value) {
    if (audioOnly.value == value) return;
    audioOnly.value = value;
    (_saved ?? this)._scheduleSave();
  }

  /// 开启：当前曲目排到第一，其余随机；关闭：恢复开启前的顺序
  void toggleShuffle() {
    final cur = current;
    if (shuffle.value) {
      shuffle.value = false;
      final orig = _originalOrder;
      _originalOrder = null;
      if (orig != null) {
        final byCid = {for (final e in items) e.cid: e};
        final restored = <BiliDownloadEntryInfo>[
          for (final cid in orig) ?byCid.remove(cid),
          ...byCid.values, // 开启随机后加入、未记录顺序的
        ];
        items.value = restored;
        if (cur != null) index.value = restored.indexOf(cur);
      }
    } else {
      shuffle.value = true;
      _originalOrder = [for (final e in items) e.cid];
      if (items.length > 1) {
        final list = items.toList();
        if (cur != null) list.remove(cur);
        list.shuffle(_random);
        if (cur != null) list.insert(0, cur);
        items.value = list;
        index.value = cur != null ? 0 : index.value;
      }
    }
    _scheduleSave();
  }

  /// 列表循环 + 随机：一轮播完后重新打乱，并避免新一轮第一首与刚播完的相同
  void _reshuffle() {
    if (items.length < 2) return;
    final last = current;
    final list = items.toList()..shuffle(_random);
    if (identical(list.first, last)) {
      final swap = 1 + _random.nextInt(list.length - 1);
      list[0] = list[swap];
      list[swap] = last!;
    }
    items.value = list;
  }

  // ---------------------------------------------------------------- 切换

  void setIndex(int i) {
    if (i < 0 || i >= items.length || i == index.value) return;
    index.value = i;
    _scheduleSave();
  }

  /// 下一首的位置；没有下一首时返回 null。
  ///
  /// [auto] 为 true 表示播完自动切换：按循环方式处理「播完暂停」「单曲循环」；
  /// 手动下一首（通知栏、耳机）始终切到下一首，到队尾时只有列表循环会回到开头。
  /// 返回当前位置表示重播当前曲目。
  int? nextIndex({required bool auto}) {
    if (items.isEmpty) return null;
    final mode = repeat.value;
    if (auto) {
      if (mode == PlayRepeat.pause) return null;
      if (mode == PlayRepeat.singleCycle) return index.value;
    }
    final next = index.value + 1;
    if (next < items.length) return next;
    if (mode != PlayRepeat.listCycle) return null;
    if (items.length == 1) return 0;
    if (shuffle.value) _reshuffle();
    return 0;
  }

  int? prevIndex() {
    if (items.isEmpty) return null;
    final prev = index.value - 1;
    if (prev >= 0) return prev;
    if (repeat.value == PlayRepeat.listCycle && items.length > 1) {
      return items.length - 1;
    }
    return null;
  }
}

import 'package:PiliPlus/pages/download/queue/offline_queue_widgets.dart';
import 'package:PiliPlus/pages/video/introduction/local/controller.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 离线播放页的播放队列
class LocalIntroPanel extends StatefulWidget {
  const LocalIntroPanel({super.key, required this.heroTag});

  final String heroTag;

  @override
  State<LocalIntroPanel> createState() => _LocalIntroPanelState();
}

class _LocalIntroPanelState extends State<LocalIntroPanel>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  late final _controller = Get.find<LocalIntroController>(tag: widget.heroTag);

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return buildLocalQueueSlivers(_controller);
  }
}

/// 队列头部 + 列表，供简介页与全屏队列面板共用
Widget buildLocalQueueSlivers(LocalIntroController controller) {
  return SliverMainAxisGroup(
    slivers: [
      SliverToBoxAdapter(
        child: OfflineQueueHeader(
          queue: controller.queue,
          onAudioOnly: controller.setAudioOnly,
          onClear: () => controller.queue.clear(keep: controller.queue.current),
        ),
      ),
      OfflineQueueSliverList(
        queue: controller.queue,
        onTap: (index, entry) => controller.playIndex(index, entry: entry),
      ),
    ],
  );
}

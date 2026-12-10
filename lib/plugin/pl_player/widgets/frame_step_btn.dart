import 'dart:async';

import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:flutter/material.dart';

/// 全屏逐帧步进按钮。前进支持长按连续步进（约 10 帧/秒）；
/// 后退开销大（每次都要从关键帧重新解码），只响应单击。
class FrameStepButton extends StatefulWidget {
  const FrameStepButton({
    super.key,
    required this.controller,
    required this.back,
    this.width = 35,
  });

  final PlPlayerController controller;
  final bool back;
  final double width;

  @override
  State<FrameStepButton> createState() => _FrameStepButtonState();
}

class _FrameStepButtonState extends State<FrameStepButton> {
  Timer? _repeat;

  void _step() {
    widget.controller
      ..frameStep(back: widget.back)
      // 步进期间保持控制栏显示（重新开始自动隐藏计时）
      ..hideTaskControls();
  }

  void _stopRepeat() {
    _repeat?.cancel();
    _repeat = null;
  }

  @override
  void dispose() {
    _stopRepeat();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final back = widget.back;
    return Tooltip(
      message: back ? '上一帧' : '下一帧（长按连续）',
      child: SizedBox(
        width: widget.width,
        height: 30,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _step,
          onLongPressStart: back
              ? null
              : (_) {
                  _step();
                  _repeat?.cancel();
                  _repeat = Timer.periodic(
                    const Duration(milliseconds: 100),
                    (_) => _step(),
                  );
                },
          onLongPressEnd: back ? null : (_) => _stopRepeat(),
          onLongPressCancel: back ? null : _stopRepeat,
          child: Icon(
            back ? Icons.chevron_left : Icons.chevron_right,
            size: 26,
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}

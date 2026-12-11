import 'package:flutter/material.dart';

/// 轮盘（摇杆）的整体外观：外圈 + 四个方向键名 + 中心摇杆。
/// 叠加层、编辑器和按键选择页共用，保证“整个转盘是一个整体”。
class XiaKeyWheel extends StatelessWidget {
  const XiaKeyWheel({
    super.key,
    required this.labels,
    this.knob = Offset.zero,
    this.active = false,
    this.selected = false,
  });

  /// 上、左、下、右四个方向显示的文字。
  final List<String> labels;

  /// 中心摇杆相对圆心的偏移（像素）。
  final Offset knob;

  /// 正在操控（蓝色高亮）。
  final bool active;

  /// 被选中（编辑态描边）。
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest.shortestSide;
        final radius = size / 2;
        final fontSize = (size * 0.14).clamp(11.0, 20.0).toDouble();
        Widget label(String text, Alignment alignment) => Align(
              alignment: alignment,
              child: Padding(
                padding: EdgeInsets.all(size * 0.07),
                child: Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.clip,
                  style: TextStyle(
                    color: active ? Colors.white : const Color(0xB3FFFFFF),
                    fontSize: fontSize,
                    height: 1.0,
                  ),
                ),
              ),
            );
        return Container(
          decoration: BoxDecoration(
            color: active ? const Color(0xCC3B6BF6) : const Color(0x73000000),
            shape: BoxShape.circle,
            border: Border.all(
              color: selected ? Colors.white : const Color(0xB3FFFFFF),
              width: selected ? 2 : 1.2,
            ),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (labels.isNotEmpty) label(labels[0], Alignment.topCenter),
              if (labels.length > 1) label(labels[1], Alignment.centerLeft),
              if (labels.length > 2) label(labels[2], Alignment.bottomCenter),
              if (labels.length > 3) label(labels[3], Alignment.centerRight),
              Transform.translate(
                offset: knob,
                child: Container(
                  width: radius * 0.7,
                  height: radius * 0.7,
                  decoration: const BoxDecoration(
                    color: Color(0xCCFFFFFF),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

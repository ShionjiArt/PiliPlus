import 'package:material_ui/material_ui.dart';

/// 直播间输入栏中间的粉丝勋章和「发送弹幕」。右侧栏较窄时先缩小勋章，
/// 还放不下时「发送弹幕」显示省略号，不会挤成几行或溢出
class LiveInputHint extends StatelessWidget {
  const LiveInputHint({super.key, required this.color, this.medal});

  final Color color;
  final Widget? medal;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => Row(
        children: [
          if (medal case final medal?)
            Flexible(
              child: FittedBox(
                fit: .scaleDown,
                child: Padding(padding: const .only(right: 6), child: medal),
              ),
            ),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: constraints.maxWidth),
            child: Text(
              '发送弹幕',
              maxLines: 1,
              overflow: .ellipsis,
              style: TextStyle(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

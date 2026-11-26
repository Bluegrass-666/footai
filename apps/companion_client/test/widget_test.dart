// S2 最小页的验收测试：只证明"页面安静、可解释、不自动联网"。
import 'package:companion_client/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('首屏显示环境横幅、版本与检查按钮，且不自动发起请求', (tester) async {
    await tester.pumpWidget(const CompanionApp());

    // 横幅明确告知不是真实赛事环境
    expect(find.text('本机开发环境 · 无真实赛事数据'), findsOneWidget);

    // 版本与契约版本可见
    expect(find.text('版本 $kAppVersion'), findsOneWidget);
    expect(find.text('契约版本 $kContractVersion'), findsOneWidget);

    // 唯一的主操作是"检查服务"
    expect(find.text('检查服务'), findsOneWidget);

    // 未点击前状态为"尚未检查"——页面不会自动联网
    expect(find.text('尚未检查'), findsOneWidget);

    // 明确告知用户本页不索取权限、不写本地存储
    expect(
      find.textContaining('不请求麦克风、通知或定位'),
      findsOneWidget,
    );
  });
}

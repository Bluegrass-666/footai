// 终场结语识别：只有结语文案会触发「已结束」状态切换。
import 'package:companion_client/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('只把终场结语认成结束', () {
    expect(
      isFinalWhistleCopy('终场哨响，比赛落下帷幕。双方拼满 90 分钟……'),
      isTrue,
    );
    expect(isFinalWhistleCopy('Kylian Mbappé进球，主队 4:6 客队。'), isFalse);
    expect(isFinalWhistleCopy('上半场结束，进入中场休息。'), isFalse);
    expect(isFinalWhistleCopy(''), isFalse);
  });
}

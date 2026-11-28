import 'dart:convert';

import 'package:companion_client/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('能力为 off 时没有声音开关资格', () {
    final s = SessionInfo.fromJson(jsonDecode(
            '{"session_id":"s","state":"active","mode":"quiet","control_version":1,"text_only":true,"voice_capability":"off"}')
        as Map<String, dynamic>);
    expect(s.voiceAvailable, isFalse);
    expect(s.textOnly, isTrue);
  });

  test('能力为 local 时允许声音', () {
    final s = SessionInfo.fromJson(jsonDecode(
            '{"session_id":"s","state":"active","mode":"quiet","control_version":1,"text_only":false,"voice_capability":"local"}')
        as Map<String, dynamic>);
    expect(s.voiceAvailable, isTrue);
    expect(s.textOnly, isFalse);
  });
}

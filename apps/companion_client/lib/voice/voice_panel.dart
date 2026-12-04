// 房间页里的语音入口与状态显示。
//
// 约束（49 号方案 §3.4、§4.1；施工设计 §4.3）：
//   · 用户主动开始才请求麦克风；未开始时不出现任何上传
//   · 八个状态各有固定文案，界面不得显示与真实行为不符的话
//   · 文字输入、结束本场始终可用；语音只是可选入口
//   · 采用终稿后把文字交给文字提问入口，服务端仍只记录采用这一刻

import 'dart:async';

import 'package:companion_client/accessibility/announcer.dart';
import 'package:companion_client/capabilities/capability_probe.dart';
import 'package:material_ui/material_ui.dart';

import 'capture.dart';
import 'voice_api.dart';
import 'voice_turn.dart';

/// 语音输入状态：供房间输入条显示「正在听 / 没听清」等。
final ValueNotifier<String> voiceInputStatus = ValueNotifier<String>('');


/// 语音面板。
class VoicePanel extends StatefulWidget {
  const VoicePanel({
    super.key,
    required this.sessionId,
    required this.baseUrl,
    this.transport,
    this.capturePort,
    this.onAdopted,
    this.disabledReason,
    this.probeMicrophone,
    this.onCapabilityChanged,
    this.onAnnouncement,
  });

  final String sessionId;
  final String baseUrl;

  /// 测试用注入；为空时按 `baseUrl` 建 HTTP 传输。
  final VoiceTurnTransport? transport;

  /// 测试用注入；为空时用当前平台的采集端口。
  final VoiceCapturePort? capturePort;

  /// 采用终稿后把文字与来源回合交给上层，用于预填文字提问入口。
  final void Function(String text, String? voiceTurnId)? onAdopted;

  /// CP6c：本场结束或 D2 及以下时的原因；非空时入口禁用但仍可见。
  final String? disabledReason;

  /// CP6c：点"开始说话"时的只读探测（用户意图触发，不在进房时探测）。
  final Future<CapabilityState> Function()? probeMicrophone;

  /// 探测或采集失败码的结果回传给上层，用于状态说明。
  final void Function(CapabilityState state)? onCapabilityChanged;

  /// CP6d：语音开始/停止交给统一的受控播报（design D2）。
  final void Function(AnnouncementKind kind, String message)? onAnnouncement;

  @override
  State<VoicePanel> createState() => _VoicePanelState();
}

class _VoicePanelState extends State<VoicePanel> {
  late final VoiceCapturePort _capture = widget.capturePort ?? VoiceCapturePort.create();
  late final VoiceTurnController _controller = VoiceTurnController(
    sessionId: widget.sessionId,
    transport: widget.transport ?? HttpVoiceTransport(baseUrl: widget.baseUrl),
  );

  VoiceTurnState _state = VoiceTurnState.idle;
  CapabilityState? _capability;
  String _note = '';
  bool _releaseWhileStarting = false;
  StreamSubscription<String>? _partialSub;
  final TextEditingController _text = TextEditingController();

  @override
  void dispose() {
    _partialSub?.cancel();
    _capture.stop();
    _text.dispose();
    super.dispose();
  }

  void _setNote(String value) {
    if (!mounted) return;
    setState(() => _note = value);
    voiceInputStatus.value = value;
  }

  void _syncStatus() {
    switch (_state) {
      case VoiceTurnState.requesting:
      case VoiceTurnState.preparing:
        voiceInputStatus.value = '正在准备麦克风…';
      case VoiceTurnState.capturing:
        voiceInputStatus.value = '正在听…';
      case VoiceTurnState.sealing:
        voiceInputStatus.value = '正在整理…';
      case VoiceTurnState.review:
        voiceInputStatus.value = '听清了，可以修改后发送';
      case VoiceTurnState.uncertain:
        voiceInputStatus.value = '这一段不太确定，可以修改或重说';
      case VoiceTurnState.failed:
        voiceInputStatus.value = '这一句没有听清';
      case VoiceTurnState.cancelled:
        voiceInputStatus.value = '这一轮已取消';
      case VoiceTurnState.idle:
        voiceInputStatus.value = '';
    }
  }

  void _reportCapability(CapabilityState state) {
    _capability = state;
    widget.onCapabilityChanged?.call(state);
  }

  /// 探测结果；没探测过按"点了才请求"看待。
  CapabilityState get micState =>
      _capability ?? CapabilityState.needsUserAction;

  bool get _canStart =>
      widget.disabledReason == null && micState != CapabilityState.notSupported;

  /// 入口能否用、为什么不能用——用文字说，不靠颜色或图标。


  Future<void> _begin() async {
    final blocked = widget.disabledReason;
    if (blocked != null) {
      _setNote(blocked);
      return;
    }
    // 用户点了才探测：这一步只读，不申请许可（design D1）。
    final probe = widget.probeMicrophone;
    if (probe != null) {
      final probed = await probe();
      if (!mounted) return;
      _reportCapability(probed);
      // 不支持时只更新能力行：同一句话不印两遍。
      if (probed == CapabilityState.notSupported) {
        voiceInputStatus.value = '麦克风不可用，可以继续用文字。';
        return;
      }
    }
    if (!_capture.isSupported) {
      _reportCapability(CapabilityState.notSupported);
      return;
    }
    setState(() {
      _note = '';
      _text.text = '';
      _releaseWhileStarting = false;
    });

    final started = await _controller.begin();
    if (!started) {
      setState(() => _state = _controller.state);
      _setNote(_messageForState(_controller.state));
      return;
    }
    setState(() => _state = VoiceTurnState.preparing);

    // 临时文字只用于显示：订阅来的内容不会推动任何状态转换。
    _partialSub?.cancel();
    _partialSub = _controller.partials().listen((_) {});

    final result = await _capture.start(
      onFrame: _controller.onFrame,
      onCaptureState: (value) {
        if (!mounted) return;
        setState(() => _state = _controller.state);
        _syncStatus();
        if (_state == VoiceTurnState.capturing && _releaseWhileStarting) {
          _releaseWhileStarting = false;
          unawaited(_stopAndSeal());
        }
      },
      onVad: (value) {
      },
      onError: (code, message) async {
        if (!mounted) return;
        // 服务端作废这一轮，但界面停在 failed，不能显示成"已取消"。
        await _controller.cancel();
        if (!mounted) return;
        setState(() => _state = VoiceTurnState.failed);
        _reportCapability(microphoneStateFromFailure(code));
        _setNote(_messageForCaptureError(code, message));
      },
      onSeal: _seal,
    );

    if (result.started) {
      widget.onAnnouncement?.call(AnnouncementKind.voiceStarted, '正在听，可随时停止。');
    }
    if (!result.started && mounted) {
      await _controller.cancel();
      if (!mounted) return;
      setState(() => _state = VoiceTurnState.failed);
      _reportCapability(microphoneStateFromFailure(result.errorCode));
      _setNote(_messageForCaptureError(result.errorCode, result.errorMessage));
    }
  }

  /// 用户点停止：先停采集，再封口。
  Future<void> _stopAndSeal() async {
    _capture.stop();
    widget.onAnnouncement?.call(AnnouncementKind.voiceStopped, '已停止接收声音。');
    await _seal();
  }

  Future<void> _seal() async {
    setState(() => _state = VoiceTurnState.sealing);
    final result = await _controller.finish();
    if (!mounted) return;
    if (result == null) {
      setState(() => _state = _controller.state);
      _setNote('这一轮没有拿到文字，可以重说或改用文字。');
      return;
    }
    setState(() {
      _state = result.state;
      if (result.text != null) _text.text = result.text!;
    });
    _setNote(_messageForState(result.state));
  }

  /// 采用终稿。服务端只记录"用户确认了这段字"，文字随后交给上层。
  Future<void> _adopt() async {
    final ok = await _controller.adopt(
      editedText: _text.text,
      onAdopted: (text) => widget.onAdopted?.call(text, _controller.turnId),
    );
    if (!mounted) return;
    if (ok) {
      setState(() => _state = VoiceTurnState.review);
      _setNote('已记录你的采用，这段文字已带到上方提问框。');
    } else {
      _setNote('这次没能记录采用，可以稍后再试。');
    }
  }



  String _messageForCaptureError(String? code, String? fallback) {
    switch (code) {
      case 'permission_denied':
        return '没有麦克风许可，仍可完整使用文字。';
      case 'device_unavailable':
        return '暂时找不到可用麦克风。';
      case 'unsupported':
        return '当前环境不支持语音采集，可以继续用文字。';
      default:
        return fallback ?? '无法开始采集声音，可以继续用文字。';
    }
  }

  /// 面板副标题：失败时直接显示原因，不叠一句笼统的话。


  String _messageForState(VoiceTurnState state) {
    switch (state) {
      case VoiceTurnState.requesting:
        return '正在请求麦克风许可，尚未开始接收。';
      case VoiceTurnState.preparing:
        return '正在准备麦克风，尚未发送内容。';
      case VoiceTurnState.capturing:
        return '正在听，可随时停止。';
      case VoiceTurnState.sealing:
        return '已停止接收，正在整理文字。';
      case VoiceTurnState.review:
        return '这段文字可以编辑、发送或放弃。';
      case VoiceTurnState.uncertain:
        return '没有听清楚，可以编辑、重说或改用文字。';
      case VoiceTurnState.failed:
        return '这次没能整理成文字，文字输入仍可用。';
      case VoiceTurnState.cancelled:
        return '这一轮已取消。';
      case VoiceTurnState.idle:
        return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final listening = _state == VoiceTurnState.capturing;
    final showText = _state == VoiceTurnState.review || _state == VoiceTurnState.uncertain;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        Center(
          child: Semantics(
            button: true,
            enabled: _canStart,
            label: listening ? '松开结束' : '按住说话',
            excludeSemantics: true,
            onTap: _state == VoiceTurnState.idle
                ? (_canStart ? () => unawaited(_begin()) : null)
                : (listening ? () => unawaited(_stopAndSeal()) : null),
            child: GestureDetector(
              onTapDown: (_) {
                if (_state == VoiceTurnState.idle && _canStart) {
                  unawaited(_begin());
                }
              },
              onTapUp: (_) {
                if (_state == VoiceTurnState.capturing) {
                  unawaited(_stopAndSeal());
                } else {
                  _releaseWhileStarting = true;
                }
              },
              onTapCancel: () {
                if (_state == VoiceTurnState.capturing) {
                  unawaited(_stopAndSeal());
                } else {
                  _releaseWhileStarting = true;
                }
              },
              child: Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: listening
                      ? const Color(0xFFB3261E)
                      : const Color(0xFFE5422B),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.mic, color: Colors.white, size: 30),
              ),
            ),
          ),
        ),
        if (_state == VoiceTurnState.review ||
            _state == VoiceTurnState.uncertain ||
            _state == VoiceTurnState.failed ||
            _state == VoiceTurnState.cancelled)
          Center(
            child: TextButton(
              onPressed: _begin,
              child: const Text('重说'),
            ),
          ),
        if (showText) ...[
          const SizedBox(height: 8),
          // 采用按钮放在输入框上方：底部有固定操作条，放下面会被挤出可视区
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton(
              onPressed: _state == VoiceTurnState.review ? _adopt : null,
              child: const Text('采用这段文字'),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _text,
            maxLines: 3,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              labelText: '识别到的文字（可编辑）',
            ),
          ),
        ],
        if (_note.isNotEmpty &&
            _state != VoiceTurnState.failed &&
            _note != _messageForState(_state)) ...[
          const SizedBox(height: 8),
          Text(_note, style: theme.textTheme.bodySmall),
        ],
      ],
    );
  }
}

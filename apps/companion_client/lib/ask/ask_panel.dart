// 房间页里的文字提问面板。
//
// 约束（50 号入口；与 services/companion 的回合流程对齐）：
//   · 文字优先：语音只是可选入口，采用后的文字会带到这里
//   · 回复正文只在 reply.ready 里出现；等待时只显示"正在整理"
//   · 取消立即停手；本场结束后整块面板不可用
//   · 超时给出可继续看球的说明，不把等待无限拖长

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'ask_api.dart';
import 'audio_player.dart';
import 'measure.dart';

/// 文字提问面板。
class AskPanel extends StatefulWidget {
  const AskPanel({
    super.key,
    required this.sessionId,
    required this.baseUrl,
    this.sessionEnded = false,
    this.api,
    this.voiceAllowed = false,
    this.player,
    this.replyTimeout = const Duration(seconds: 12),
  });

  final String sessionId;
  final String baseUrl;

  /// 本场是否已结束。结束后整块面板禁用，不再发起任何请求。
  final bool sessionEnded;

  /// 测试用注入；为空时按 `baseUrl` 建 HTTP 客户端。
  final AskApi? api;

  /// 本场是否允许声音。默认关闭；只有服务端不再限制仅文字时才打开。
  final bool voiceAllowed;

  /// 测试用注入的播放器；为空时按平台创建。
  final AudioPlayer? player;

  /// 等待回复的上限。超时后给出可继续看球的说明。
  final Duration replyTimeout;

  @override
  State<AskPanel> createState() => AskPanelState();
}

/// 面板状态。公开是为了让房间页能通过 GlobalKey 把语音采用的文字带进来。
class AskPanelState extends State<AskPanel> {
  static const String _endedMessage = '本场已经结束，问答已停止。';
  static const String _emptyMessage = '先写一句再发。';
  static const String _waitingMessage = '正在整理';
  static const String _deadlineMessage = '这次没有及时整理好，你可以继续看比赛或改用文字。';
  static const String _cancelledMessage = '这一轮已停止。';
  static const String _speakingMessage = '正在说话';
  static const String _mutedMessage = '已静音';

  late final AskApi _api = widget.api ?? AskApi(baseUrl: widget.baseUrl);
  late final AudioPlayer _player = widget.player ?? AudioPlayer();
  final TextEditingController _text = TextEditingController();

  String _status = '';
  String? _answer;
  bool _inFlight = false;
  bool _speaking = false;
  final List<_SpeechSegment> _queue = <_SpeechSegment>[];
  String? _turnId;

  /// 只有通过语音采用带进来的发送才带这个 id；用过一次即清空。
  String? _sourceVoiceTurnId;

  StreamSubscription<AskEvent>? _eventsSub;
  Timer? _timeoutTimer;

  /// 每次发送/停止都加一，避免旧请求的回调覆盖新状态。
  int _requestSeq = 0;

  bool get _disabled => widget.sessionEnded;

  @override
  void initState() {
    super.initState();
    if (widget.sessionEnded) _status = _endedMessage;
  }

  @override
  void didUpdateWidget(covariant AskPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.sessionEnded && !oldWidget.sessionEnded) {
      _abortForEnded();
    }
    // 用户关回仅文字：立刻静音并清空队列，不等下一段事件。
    if (oldWidget.voiceAllowed && !widget.voiceAllowed) {
      _player.stop();
      _queue.clear();
      _speaking = false;
      _status = '';
    }
  }

  @override
  void dispose() {
    _player.stop();
    _timeoutTimer?.cancel();
    _eventsSub?.cancel();
    _text.dispose();
    super.dispose();
  }

  /// 语音采用后由房间页调用：预填文字，并记下这段文字的来源回合。
  void prefillFromVoice({required String text, String? voiceTurnId}) {
    if (!mounted) return;
    setState(() {
      _text.text = text;
      _text.selection = TextSelection.collapsed(offset: text.length);
      _sourceVoiceTurnId = voiceTurnId;
    });
  }

  Future<void> _send() async {
    if (_disabled || _inFlight) return;

    final text = _text.text.trim();
    if (text.isEmpty) {
      setState(() {
        _status = _emptyMessage;
        _answer = null;
      });
      return;
    }

    final voiceTurnId = _sourceVoiceTurnId;
    _sourceVoiceTurnId = null;

    _player.stop();
    _queue.clear();
    _speaking = false;
    final seq = ++_requestSeq;
    setState(() {
      _inFlight = true;
      _status = _waitingMessage;
      _answer = null;
      _turnId = null;
    });

    _timeoutTimer?.cancel();
    _timeoutTimer = Timer(widget.replyTimeout, () => _onDeadline(seq));

    try {
      final turn = await _api.openTurn(
        sessionId: widget.sessionId,
        text: text,
        sourceVoiceTurnId: voiceTurnId,
      );
      if (!mounted || seq != _requestSeq) return;
      _turnId = turn.turnId;

      _eventsSub?.cancel();
      _eventsSub = _api
          .events(turn.turnId)
          .listen(
            (event) => _onEvent(event, seq),
            onError: (Object error, StackTrace stack) => _onError(error, seq),
            cancelOnError: true,
          );
    } catch (error) {
      _onError(error, seq);
    }
  }

  void _onEvent(AskEvent event, int seq) {
    if (!mounted || seq != _requestSeq) return;

    if (event.name == 'reply.ready') {
      final text = event.text;
      if (text == null) return;
      // 文字已经到了，不再计时；但允许声音时还要等 audio.ready，不能提前退订。
      _timeoutTimer?.cancel();
      _timeoutTimer = null;
      setState(() {
        _inFlight = false;
        _status = '';
        _answer = text;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        mark('text_visible', <String, Object?>{'session': widget.sessionId});
      });
      return;
    }
    if (event.name == 'audio.ready') {
      if (!widget.voiceAllowed) return;
      final speechId = event.data['speech_id'];
      if (speechId is! String || speechId.isEmpty) return;
      final index = (event.data['segment_index'] as num?)?.toInt() ?? 0;
      final count = (event.data['segment_count'] as num?)?.toInt() ?? 1;
      mark('audio_event', <String, Object?>{'speech_id': speechId, 'segment': index});
      _queue.add(_SpeechSegment(speechId, index, count));
      if (!_speaking) _playNext();
      return;
    }
    if (event.name == 'reply.cancelled') {
      _stopWaiting();
      setState(() {
        _inFlight = false;
        _status = _cancelledMessage;
        _answer = null;
      });
    }
    // reply.planned / session.degraded 不改变等待文案。
  }

  void _onError(Object error, int seq) {
    if (!mounted || seq != _requestSeq) return;
    _stopWaiting();
    final code = error is AskApiException ? error.code : '';
    final ended =
        code == 'COMPANION_SESSION_NOT_ACTIVE' || code == 'session_not_active';
    setState(() {
      _inFlight = false;
      _status = ended ? _endedMessage : _deadlineMessage;
      _answer = null;
    });
  }

  void _onDeadline(int seq) {
    if (!mounted || seq != _requestSeq) return;
    _timeoutTimer = null;
    _eventsSub?.cancel();
    _eventsSub = null;

    // 超时不再等待：尽力让服务端停止这一轮，失败了也不打扰用户。
    final turnId = _turnId;
    _turnId = null;
    if (turnId != null) {
      unawaited(_api.cancel(turnId).catchError((_) {}));
    }

    setState(() {
      _inFlight = false;
      _status = _deadlineMessage;
      _answer = null;
    });
  }

  Future<void> _stop() async {
    if (!_inFlight && !_speaking) return;
    // 先本地静音并清空队列，再上报；服务端确认与否都不改变"已停止"的显示。
    _player.stop();
    _queue.clear();
    _speaking = false;
    if (!_inFlight) {
      // 正在说话时按停止：只静音，不说"这一轮已停止"。
      setState(() {
        _status = _mutedMessage;
      });
      return;
    }
    _requestSeq += 1;
    _stopWaiting();
    final turnId = _turnId;
    _turnId = null;
    setState(() {
      _inFlight = false;
      _status = _cancelledMessage;
      _answer = null;
    });
    if (turnId != null) {
      try {
        await _api.cancel(turnId);
      } catch (_) {
        // 停止是本地优先；服务端取消失败不改变"已停止"的显示。
      }
    }
  }

  void _abortForEnded() {
    _player.stop();
    _queue.clear();
    _speaking = false;
    _requestSeq += 1;
    _stopWaiting();
    final turnId = _turnId;
    _turnId = null;
    if (turnId != null) {
      unawaited(_api.cancel(turnId).catchError((_) {}));
    }
    if (!mounted) return;
    setState(() {
      _inFlight = false;
      _status = _endedMessage;
      _answer = null;
    });
  }

  /// 播放队列里的下一段；队列空时说明整轮声音结束。
  void _playNext() {
    if (!mounted) return;
    if (_queue.isEmpty) {
      setState(() {
        _speaking = false;
        _status = '';
      });
      mark('audio_ended');
      return;
    }
    final seg = _queue.removeAt(0);
    setState(() {
      _speaking = true;
      _status = _speakingMessage;
    });
    _player.play(speechAudioUrl(seg.speechId, widget.sessionId), onEnded: () {
      if (!mounted) return;
      mark('segment_ended', <String, Object?>{'segment': seg.index});
      _playNext();
    }).then((_) {
      mark('play_called', <String, Object?>{'speech_id': seg.speechId});
    });
  }

  void _stopWaiting() {
    _timeoutTimer?.cancel();
    _timeoutTimer = null;
    _eventsSub?.cancel();
    _eventsSub = null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        Text('文字提问', style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        TextField(
          controller: _text,
          enabled: !_disabled,
          maxLines: 3,
          textInputAction: TextInputAction.newline,
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
            labelText: '想问什么',
            hintText: '问一句，或采用刚才那段语音',
          ),
        ),
        const SizedBox(height: 8),
        if (!_disabled)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (!_inFlight && !_speaking)
                FilledButton(onPressed: _send, child: const Text('发送')),
              if (_inFlight || _speaking)
                TextButton(onPressed: _stop, child: const Text('停止')),
            ],
          ),
        if (_status.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(_status, style: theme.textTheme.bodySmall),
        ],
        if (_answer != null) ...[
          const SizedBox(height: 8),
          Text(_answer!, style: theme.textTheme.bodyLarge),
        ],
      ],
    );
  }
}


/// 一段待播音频。
class _SpeechSegment {
  const _SpeechSegment(this.speechId, this.index, this.count);
  final String speechId;
  final int index;
  final int count;
}

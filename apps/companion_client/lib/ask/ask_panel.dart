// 房间页里的文字提问面板。
//
// 约束（50 号入口；与 services/companion 的回合流程对齐）：
//   · 文字优先：语音只是可选入口，采用后的文字会带到这里
//   · 回复正文只在 reply.ready 里出现；等待时只显示"正在整理"
//   · 取消立即停手；本场结束后整块面板不可用
//   · 超时给出可继续看球的说明，不把等待无限拖长

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'ask_api.dart';
import 'audio_player.dart';
import 'measure.dart';
import 'playback_reporter.dart';
import '../stage/live2d_state.dart';
import '../voice/voice_panel.dart';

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
    this.controlVersion = 0,
    this.playbackReporter,
    this.voiceStopReason = 'voice_off',
    this.replyTimeout = const Duration(seconds: 12),
    this.recallBaseUrl,
    this.onEndSession,
  });

  final String sessionId;
  final String baseUrl;

  /// gateway 地址（许可与召回）；为空时用内置默认值。
  final String? recallBaseUrl;

  /// 边界情境下的"结束本场"入口；为空时不显示该按钮。
  final Future<void> Function()? onEndSession;

  /// 本场是否已结束。结束后整块面板禁用，不再发起任何请求。
  final bool sessionEnded;

  /// 测试用注入；为空时按 `baseUrl` 建 HTTP 客户端。
  final AskApi? api;

  /// 本场是否允许声音。默认关闭；只有服务端不再限制仅文字时才打开。
  final bool voiceAllowed;

  /// 测试用注入的播放器；为空时按平台创建。
  final AudioPlayer? player;

  /// 本场当前控制版本；上报播放状态时带上。0 表示没有接入 director。
  final int controlVersion;

  /// 播放状态上报；为空时不做任何上报。
  final PlaybackReporter? playbackReporter;

  /// 允许声音切换为 false 时上报的停止原因。
  final String voiceStopReason;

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
  static const String _voiceInUseMessage = '另一位正在使用声音，本句只有文字。';
  static const String _noVoiceMessage = '这轮没有声音，文字在上方。';
  /// 回复到达后等音频的宽限：合成不可用时服务端会发 speech_failed，
  /// 万一那个事件丢了，也不能让界面一直沉默。
  static const Duration _voiceGrace = Duration(seconds: 3);

  late final AskApi _api = widget.api ?? AskApi(baseUrl: widget.baseUrl);
  late final AudioPlayer _player = widget.player ?? AudioPlayer();
  late final PlaybackReporter _reporter =
      widget.playbackReporter ?? NoopPlaybackReporter();
  late final RecallApi _recallApi = RecallApi(baseUrl: widget.recallBaseUrl);
  final TextEditingController _text = TextEditingController();

  String _status = '';
  String? _answer;
  bool _inFlight = false;
  bool _speaking = false;
  final List<_SpeechSegment> _queue = <_SpeechSegment>[];

  /// 主动提醒的播报队列：按顺序播，但下一段在当前段播放时就开始合成，
  /// 保证每个新事件都被念到，段与段之间不留合成等待。
  final List<_SystemSpeechJob> _systemJobs = <_SystemSpeechJob>[];
  bool _systemSpeaking = false;
  Completer<void>? _systemSpeechDone;

  /// 本次回答之后可以关掉的已保存内容；来源说明由服务端给出。
  List<RecallItem> _recallItems = const [];
  String _recallNote = '';

  /// 边界情境（情绪、风险、被拦下）下要给出三个出口。
  bool _needsExit = false;
  String? _turnId;

  /// 当前回合的播放上报状态。director 是单一事实源。
  String? _playbackTurnId;
  bool _playbackActive = false;
  bool _reportedPlaying = false;
  bool _audioRevoked = false;
  bool _arming = false;
  int _segmentTotal = 1;
  int _lastSegmentIndex = -1;
  int _playbackSeq = 0;

  /// 只有通过语音采用带进来的发送才带这个 id；用过一次即清空。
  String? _sourceVoiceTurnId;

  StreamSubscription<AskEvent>? _eventsSub;
  Timer? _timeoutTimer;
  Timer? _voiceWaitTimer;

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
    // 用户关回仅文字或切到共享显示：立刻静音并清空队列，不等下一段事件。
    if (oldWidget.voiceAllowed && !widget.voiceAllowed) {
      _revokeAudio(widget.voiceStopReason);
      _status = '';
    }
  }

  @override
  void dispose() {
    _player.stop();
    final systemDone = _systemSpeechDone;
    if (systemDone != null && !systemDone.isCompleted) systemDone.complete();
    _timeoutTimer?.cancel();
    _voiceWaitTimer?.cancel();
    _eventsSub?.cancel();
    _text.dispose();
    ttsSpeaking.value = false;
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

  /// 读取"这次可以提起什么"。关闭、共享显示、删除处理中都不当作错误，
  /// 只在需要时给一句说明；失败时什么都不显示。
  Future<void> _refreshRecall() async {
    if (widget.sessionEnded) return;
    final result = await _recallApi.fetchRecall(sessionId: widget.sessionId);
    if (!mounted) return;
    setState(() {
      _recallItems = result.items.where((item) => item.canClose).toList();
      _recallNote = result.items.isEmpty ? result.note : '';
    });
  }

  /// 关掉一项：撤回许可，立即从界面消失，不追问理由。
  Future<void> _closeRecall(RecallItem item) async {
    final ok = await _recallApi.revokeConsent(
      sessionId: widget.sessionId,
      consentType: item.consentType,
      scope: item.kind,
    );
    if (!mounted) return;
    if (ok) {
      setState(() {
        _recallItems = _recallItems
            .where((entry) => entry.kind != item.kind)
            .toList();
        _status = '已关掉「${item.label}」，本场与以后都不再使用。';
      });
    } else {
      setState(() => _status = '暂时无法关掉这项，请稍后再试。');
    }
  }

  /// 尽力上报播放状态；失败不影响本地已生效的结果。
  void _report(String state, {String reason = ''}) {
    final turnId = _playbackTurnId ?? _turnId;
    if (turnId == null || turnId.isEmpty) return;
    if (widget.controlVersion <= 0) return;
    unawaited(_reporter.report(
      sessionId: widget.sessionId,
      turnId: turnId,
      controlVersion: widget.controlVersion,
      state: state,
      reason: reason,
    ));
  }

  /// 播放状态变化时同步给舞台口型；不进入任何持久化状态。
  void _setPlaybackActive(bool value) {
    _playbackActive = value;
    ttsSpeaking.value = value;
  }

  /// 本地静音并作废本回合剩余音频；播放中时上报 stopped。
  void _revokeAudio(String reason) {
    _player.stop();
    final systemDone = _systemSpeechDone;
    if (systemDone != null && !systemDone.isCompleted) systemDone.complete();
    for (final job in _systemJobs) {
      if (job.done != null && !job.done!.isCompleted) job.done!.complete();
    }
    _systemJobs.clear();
    _queue.clear();
    _speaking = false;
    _audioRevoked = true;
    _playbackSeq += 1;
    if (_playbackActive) {
      _report('stopped', reason: reason);
      _setPlaybackActive(false);
      _reportedPlaying = false;
    }
  }

  /// 在用户手势里解锁音频；由房间页"开启声音"或本面板"发送"触发。
  void unlockAudio() {
    unawaited(_player.unlock());
  }

  /// 播报一段系统模板文案（主动提醒）。失败只返回 false，不影响文字。
  ///
  /// 多条提醒按到达顺序排队，一条播完再播下一条：同一分钟内出现进球、
  /// 换人等事件时，每条都要被念出来，不能互相打断。
  Future<bool> speakSystemText(
    String text, {
    required String turnId,
    required int controlVersion,
    required int factVersion,
  }) {
    final chunks = _speechChunks(text);
    if (chunks.isEmpty) return Future<bool>.value(false);
    final done = Completer<void>();
    for (var i = 0; i < chunks.length; i++) {
      _systemJobs.add(_SystemSpeechJob(
        chunks[i],
        '$turnId-$i',
        controlVersion,
        factVersion,
        i == chunks.length - 1 ? done : null,
      ));
    }
    unawaited(_pumpSystemSpeech());
    return done.future.then((_) => true);
  }

  /// 播报进场欢迎语，返回是否真正开始出声。
  ///
  /// 浏览器拒绝自动播放时返回 false，调用方可以留到第一次触摸再试。
  Future<bool> speakGreeting(
    String text, {
    required String turnId,
    required int controlVersion,
    required int factVersion,
  }) {
    final chunks = _speechChunks(text);
    if (chunks.isEmpty) return Future<bool>.value(false);
    final result = Completer<bool>();
    for (var i = 0; i < chunks.length; i++) {
      _systemJobs.add(_SystemSpeechJob(
        chunks[i],
        '$turnId-$i',
        controlVersion,
        factVersion,
        null,
        result: i == 0 ? result : null,
      ));
    }
    unawaited(_pumpSystemSpeech());
    return result.future.timeout(const Duration(seconds: 15), onTimeout: () => false);
  }

  /// 单条队列：当前段在播时，下一段已在合成，跨事件也无合成等待。
  Future<void> _pumpSystemSpeech() async {
    if (_systemSpeaking) return;
    _systemSpeaking = true;
    try {
      Future<String?>? pending;
      while (_systemJobs.isNotEmpty && !_audioRevoked) {
        final job = _systemJobs.first;
        pending ??= _postSystemSpeech(
          job.text,
          turnId: job.turnId,
          controlVersion: job.controlVersion,
          factVersion: job.factVersion,
        );
        final speechId = await pending;
        _systemJobs.removeAt(0);
        pending = _systemJobs.isEmpty
            ? null
            : _postSystemSpeech(
                _systemJobs.first.text,
                turnId: _systemJobs.first.turnId,
                controlVersion: _systemJobs.first.controlVersion,
                factVersion: _systemJobs.first.factVersion,
              );
        if (speechId != null && !_audioRevoked) {
          final played = await _playSystemAudio(speechId);
          if (job.result != null && !job.result!.isCompleted) {
            job.result!.complete(played);
          }
        } else if (job.result != null && !job.result!.isCompleted) {
          job.result!.complete(false);
        }
        if (job.done != null && !job.done!.isCompleted) job.done!.complete();
      }
    } finally {
      _systemSpeaking = false;
    }
  }

  /// 把长文案切成短句：单条合成的时长上限有限，长结语一次合成会被拒绝。
  /// 只在句末标点断开，不改变原文；短句合并到约 26 字，避免碎成一地。
  static List<String> _speechChunks(String text, {int maxChars = 26}) {
    final sentences = <String>[];
    final buf = StringBuffer();
    const stops = '。！？；!?;';
    for (final rune in text.runes) {
      final ch = String.fromCharCode(rune);
      buf.write(ch);
      if (stops.contains(ch)) {
        final s = buf.toString().trim();
        if (s.isNotEmpty) sentences.add(s);
        buf.clear();
      }
    }
    final tail = buf.toString().trim();
    if (tail.isNotEmpty) sentences.add(tail);

    final chunks = <String>[];
    var current = '';
    for (final s in sentences) {
      if (current.isEmpty) {
        current = s;
      } else if ((current + s).runes.length <= maxChars) {
        current += s;
      } else {
        chunks.add(current);
        current = s;
      }
    }
    if (current.isNotEmpty) chunks.add(current);

    // 没有标点的超长句再按字数硬切，保证每条都在合成上限内。
    final out = <String>[];
    for (final chunk in chunks) {
      final runes = chunk.runes.toList();
      for (var i = 0; i < runes.length; i += maxChars) {
        final end = (i + maxChars < runes.length) ? i + maxChars : runes.length;
        out.add(String.fromCharCodes(runes.sublist(i, end)));
      }
    }
    return out;
  }

  /// 只负责合成，返回语音包 id；失败返回 null，由调用方跳过这一段。
  Future<String?> _postSystemSpeech(
    String text, {
    required String turnId,
    required int controlVersion,
    required int factVersion,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('$kTtsBaseUrl/v1/speech'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'speech_id': 'sys-$turnId',
              'turn_id': turnId,
              'session_id': widget.sessionId,
              'control_version': controlVersion,
              'fact_snapshot_version': 'fact-v$factVersion',
              'voice_policy': 'voice_optional',
              'text': text,
              'max_duration_ms': 20000,
              'lang': 'zh',
            }),
          )
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 202) return null;
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final speechId = body['speech_id'] as String?;
      if (speechId == null || speechId.isEmpty) return null;
      return speechId;
    } catch (_) {
      return null;
    }
  }

  /// 播完一段；30 秒兜底，避免单段异常卡住整个队列。
  ///
  /// 返回是否真正开始出声：浏览器拒绝自动播放时返回 false。
  Future<bool> _playSystemAudio(String speechId) async {
    final done = Completer<void>();
    final started = Completer<bool>();
    _systemSpeechDone = done;
    void settle() {
      if (!done.isCompleted) done.complete();
    }

    void startedOk() {
      if (!started.isCompleted) started.complete(true);
    }

    void startedFail() {
      if (!started.isCompleted) started.complete(false);
    }

    try {
      await _player.play(
        speechAudioUrl(speechId, widget.sessionId),
        onPlaying: startedOk,
        onEnded: () {
          startedOk();
          settle();
        },
        onError: () {
          startedFail();
          settle();
        },
      );
      final ok =
          await started.future.timeout(const Duration(seconds: 10), onTimeout: () => false);
      await done.future.timeout(const Duration(seconds: 30), onTimeout: () {});
      return ok;
    } finally {
      _systemSpeechDone = null;
    }
  }

  Future<void> _send() async {
    if (_disabled || _inFlight) return;
    // 发送是用户手势：先解锁音频元素，避免 TTS 稍后播放被浏览器拦截。
    unlockAudio();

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
    _playbackSeq = seq;
    _audioRevoked = false;
    _setPlaybackActive(false);
    _reportedPlaying = false;
    _arming = false;
    _segmentTotal = 1;
    _lastSegmentIndex = -1;
    _playbackTurnId = null;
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
      final replyClass = (event.data['class'] as String?) ?? '';
      setState(() {
        _inFlight = false;
        _status = '';
        _answer = text;
        // 情绪、风险、关系边界与被拦下的回合要给出可结束、可改文字、可关闭三个出口。
        _needsExit = replyClass == 'emotion' ||
            replyClass == 'risk' ||
            replyClass == 'relation_guard' ||
            replyClass == 'rejected';
      });
      unawaited(_refreshRecall());
      WidgetsBinding.instance.addPostFrameCallback((_) {
        mark('text_visible', <String, Object?>{'session': widget.sessionId});
      });
      // 开了声音却等不到 audio.ready：给一句说明，不留空。
      _voiceWaitTimer?.cancel();
      if (widget.voiceAllowed) {
        _voiceWaitTimer = Timer(_voiceGrace, () {
          if (!mounted || _speaking || _audioRevoked) return;
          setState(() {
            _status = _noVoiceMessage;
          });
        });
      }
      return;
    }
    if (event.name == 'audio.ready') {
      _voiceWaitTimer?.cancel();
      _voiceWaitTimer = null;
      if (!widget.voiceAllowed || _audioRevoked) return;
      final speechId = event.data['speech_id'];
      if (speechId is! String || speechId.isEmpty) return;
      final index = (event.data['segment_index'] as num?)?.toInt() ?? 0;
      final count = (event.data['segment_count'] as num?)?.toInt() ?? 1;
      final turnId = event.data['turn_id'];
      if (turnId is String && turnId.isNotEmpty) {
        _playbackTurnId = turnId;
      }
      mark('audio_event', <String, Object?>{'speech_id': speechId, 'segment': index});
      _queue.add(_SpeechSegment(speechId, index, count));
      if (!_speaking && !_arming) unawaited(_playNext());
      return;
    }
    if (event.name == 'reply.cancelled') {
      _stopWaiting();
      setState(() {
        _inFlight = false;
        _status = _cancelledMessage;
        _answer = null;
      });
      return;
    }
    if (event.name == 'session.degraded') {
      final reason = event.data['reason'];
      // 语音槽位已满：其他会话正占用声音，本轮只有文字。
      if (reason == 'voice_in_use' && !_speaking) {
        setState(() {
          _status = _voiceInUseMessage;
        });
        return;
      }
      // 合成不可用：说明这一轮没有声音，避免界面假装成功。
      if ((reason == 'speech_failed' || reason == 'speech_cooldown') && !_speaking) {
        _voiceWaitTimer?.cancel();
        _voiceWaitTimer = null;
        setState(() {
          _status = _noVoiceMessage;
        });
      }
      return;
    }
    // reply.planned 不改变等待文案。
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
    if (!_inFlight && !_speaking && !_arming && !_playbackActive) return;
    // 先本地静音并清空队列，再上报；服务端确认与否都不改变"已停止"的显示。
    _revokeAudio('user_stop');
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
    _revokeAudio('session_ended');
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
  Future<void> _playNext() async {
    if (!mounted || _audioRevoked || _arming) return;
    if (_queue.isEmpty) {
      final complete = _reportedPlaying &&
          _segmentTotal > 0 &&
          _lastSegmentIndex + 1 >= _segmentTotal;
      setState(() {
        _speaking = false;
        _status = '';
      });
      mark('audio_ended');
      if (complete) {
        _report('ended');
        _setPlaybackActive(false);
        _reportedPlaying = false;
      }
      return;
    }
    final seg = _queue.removeAt(0);
    final seq = _playbackSeq;
    if (!_playbackActive) {
      _arming = true;
      final ok = await _reporter.beforePlay(
        sessionId: widget.sessionId,
        turnId: _playbackTurnId ?? _turnId ?? '',
        controlVersion: widget.controlVersion,
      );
      _arming = false;
      if (!mounted || seq != _playbackSeq || _audioRevoked) return;
      if (!ok) {
        // 失败关闭：不复核通过就不出声，文字与输入框保持可用。
        _audioRevoked = true;
        _queue.clear();
        setState(() {
          _speaking = false;
          _status = '';
        });
        return;
      }
      _setPlaybackActive(true);
    }
    _lastSegmentIndex = seg.index;
    _segmentTotal = seg.count;
    setState(() {
      _speaking = true;
      _status = _speakingMessage;
    });
    _player.play(
      speechAudioUrl(seg.speechId, widget.sessionId),
      onPlaying: () {
        if (!mounted || seq != _playbackSeq || _audioRevoked) return;
        if (_reportedPlaying) return;
        _reportedPlaying = true;
        _report('playing');
      },
      onHidden: () {
        if (!mounted || seq != _playbackSeq) return;
        _revokeAudio('hidden');
        setState(() {
          _status = '';
        });
      },
      onEnded: () {
        if (!mounted) return;
        mark('segment_ended', <String, Object?>{'segment': seg.index});
        unawaited(_playNext());
      },
      onError: () {
        if (!mounted || seq != _playbackSeq) return;
        // 失败关闭：这一段没播出来，也不再尝试本轮剩余音频。
        _revokeAudio('playback_failed');
        setState(() {
          _status = '这段声音没能播放，文字仍在上方。';
        });
      },
    ).then((_) {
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
    const ink = Color(0xFF1D2A20);
    const muted = Color(0xCCFFFFFF);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 4),
        ValueListenableBuilder<String>(
          valueListenable: voiceInputStatus,
          builder: (context, voiceStatus, _) {
            final line = voiceStatus.isNotEmpty ? voiceStatus : _status;
            return Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                    color: Color(0xFFE5422B),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    line,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: muted,
                      fontSize: 12.5,
                      height: 1.3,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 8),
        // 提问卡：浮在草皮上的一张白卡，绿色圆形发送钮。
        Container(
          padding: const EdgeInsets.only(left: 14, right: 4),
          decoration: BoxDecoration(
            color: const Color(0xF9FFFFFF),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0x262E7D5B)),
            boxShadow: const [
              BoxShadow(
                color: Color(0x1F000000),
                blurRadius: 12,
                offset: Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _text,
                  enabled: !_disabled,
                  maxLines: 1,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _send(),
                  cursorColor: const Color(0xFF2E7D5B),
                  style: const TextStyle(color: ink, fontSize: 15),
                  decoration: const InputDecoration(
                    border: InputBorder.none,
                    hintText: '想问什么',
                    hintStyle: TextStyle(
                      color: Color(0xFF7B8B80),
                      fontSize: 15,
                    ),
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(vertical: 13),
                  ),
                ),
              ),
              if (!_disabled)
                Padding(
                  padding: const EdgeInsets.all(5),
                  child: Material(
                    color: _inFlight || _speaking
                        ? const Color(0xFFE5422B)
                        : const Color(0xFF2E7D5B),
                    shape: const CircleBorder(),
                    child: IconButton(
                      onPressed: _inFlight || _speaking ? _stop : _send,
                      tooltip: _inFlight || _speaking ? '停止' : '发送',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 42,
                        height: 42,
                      ),
                      iconSize: 20,
                      icon: Icon(
                        _inFlight || _speaking
                            ? Icons.stop
                            : Icons.keyboard_return,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (_answer != null) ...[
          const SizedBox(height: 8),
          Text(
            _answer!,
            style: theme.textTheme.bodyLarge?.copyWith(color: Colors.white),
          ),
        ],
        if (_needsExit) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              TextButton(
                onPressed: _disabled ? null : _stop,
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white,
                  disabledForegroundColor: const Color(0x66FFFFFF),
                ),
                child: const Text('改用文字继续'),
              ),
              if (_recallItems.isNotEmpty)
                TextButton(
                  onPressed: () => unawaited(_closeRecall(_recallItems.first)),
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white,
                    disabledForegroundColor: const Color(0x66FFFFFF),
                  ),
                  child: Text('关掉「${_recallItems.first.label}」'),
                ),
              if (widget.onEndSession != null)
                TextButton(
                  onPressed: _disabled
                      ? null
                      : () => unawaited(widget.onEndSession!()),
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white,
                    disabledForegroundColor: const Color(0x66FFFFFF),
                  ),
                  child: const Text('结束本场'),
                ),
            ],
          ),
          const Text(
            '这三个入口随时可用，不需要说明理由。',
            style: TextStyle(fontSize: 12, color: Color(0xCCFFFFFF)),
          ),
        ],
        if (_recallItems.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            '这次可以参考你保存过的内容',
            style: theme.textTheme.bodySmall?.copyWith(
              color: const Color(0xCCFFFFFF),
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final item in _recallItems)
                InputChip(
                  label: Text(item.label),
                  labelStyle: const TextStyle(color: Colors.white),
                  backgroundColor: const Color(0x26FFFFFF),
                  side: const BorderSide(color: Color(0x40FFFFFF)),
                  deleteIconColor: const Color(0xCCFFFFFF),
                  tooltip: '${item.recalledBecause}（${item.expiryLabel}）',
                  onDeleted: () => unawaited(_closeRecall(item)),
                  deleteButtonTooltipMessage: '关掉「${item.label}」',
                ),
            ],
          ),
        ],
        if (_recallNote.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            _recallNote,
            style: theme.textTheme.bodySmall?.copyWith(
              color: const Color(0xCCFFFFFF),
            ),
          ),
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

/// 一段待播报的系统文案；版本在入队时固定，避免会话切换后串版本。
class _SystemSpeechJob {
  const _SystemSpeechJob(
    this.text,
    this.turnId,
    this.controlVersion,
    this.factVersion,
    this.done, {
    this.result,
  });

  final String text;
  final String turnId;
  final int controlVersion;
  final int factVersion;
  final Completer<void>? done;

  /// 只给欢迎语用：第一段是否真正开始出声。
  final Completer<bool>? result;
}

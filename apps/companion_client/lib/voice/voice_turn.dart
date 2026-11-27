// 语音回合状态机与上传编排。
//
// 约束（49 号方案 §4.3；施工设计 §4.2、§6.5）：
//   · 只有 capturing 状态上传帧；未开始、整理中、已取消都不传
//   · 取消立即生效：之后不再发帧、不再封口
//   · 帧序号只增不减；同一序号不重发
//   · 上传串行，保证服务端看到的顺序与采集顺序一致
//   · 本文件不碰网络实现，传输由外部注入，便于测试

/// 回合状态。与施工设计 §4.2 的状态键一一对应。
enum VoiceTurnState {
  idle,
  requesting,
  preparing,
  capturing,
  sealing,
  review,
  uncertain,
  failed,
  cancelled,
}

/// 一段音频。载荷是 base64 的 pcm_s16le。
class VoiceFrame {
  const VoiceFrame({
    required this.sequence,
    required this.audioOffsetMs,
    required this.durationMs,
    required this.pcmBase64,
  });

  final int sequence;
  final int audioOffsetMs;
  final int durationMs;
  final String pcmBase64;
}

/// 封口结果。
class VoiceSealResult {
  const VoiceSealResult({required this.state, this.text, this.reason, this.stub = true});

  final VoiceTurnState state;
  final String? text;
  final String? reason;
  final bool stub;
}

/// 回合的传输能力。实现可以走 HTTP、也可以走测试桩。
abstract class VoiceTurnTransport {
  /// 创建回合并返回回合标识。
  Future<String> create({required String operationId, required String sessionId});

  /// 标记用户已明确开始接收。
  Future<void> start({required String turnId, required String operationId});

  /// 上传一段音频。
  Future<void> sendFrame({required String turnId, required VoiceFrame frame});

  /// 封口并取回候选文字。
  Future<VoiceSealResult> seal({
    required String turnId,
    required String operationId,
    required int lastSequence,
  });

  /// 取消本轮。
  Future<void> cancel({required String turnId, required String operationId});

  /// 记录"用户采用这段文字"。本轮不提交给问答（入口属 50 号）。
  Future<void> adopt({required String turnId, required String operationId});

  /// 订阅临时文字。实现方应以"只用于显示"的方式使用，不得触发动作。
  Stream<String> subscribePartials(String turnId);
}

/// 生成操作去重键。
typedef OperationIdFactory = String Function();

/// 驱动一次语音回合：开始、上传、封口、取消。
class VoiceTurnController {
  VoiceTurnController({
    required this.sessionId,
    required this.transport,
    OperationIdFactory? operationIdFactory,
  }) : _newOperationId = operationIdFactory ?? _defaultOperationId;

  final String sessionId;
  final VoiceTurnTransport transport;
  final OperationIdFactory _newOperationId;

  VoiceTurnState _state = VoiceTurnState.idle;
  String? _turnId;
  int _lastSentSequence = 0;
  int _queuedSequence = 0;
  bool _cancelled = false;
  Future<void> _uploadTail = Future<void>.value();
  Object? _lastError;

  /// 当前状态。
  VoiceTurnState get state => _state;

  /// 最近一次上传失败的原因；成功上传时清空。
  Object? get lastError => _lastError;

  /// 已成功提交给传输层的最大序号。
  int get lastSentSequence => _lastSentSequence;

  /// 回合标识；未创建时为空。
  String? get turnId => _turnId;

  /// 创建并开始回合。返回是否进入 capturing。
  Future<bool> begin() async {
    if (_state == VoiceTurnState.capturing || _state == VoiceTurnState.requesting) {
      return false;
    }
    _cancelled = false;
    _lastSentSequence = 0;
    _queuedSequence = 0;
    _lastError = null;
    _state = VoiceTurnState.requesting;
    try {
      _turnId = await transport.create(operationId: _newOperationId(), sessionId: sessionId);
      _state = VoiceTurnState.preparing;
      await transport.start(turnId: _turnId!, operationId: _newOperationId());
      if (_cancelled) {
        return false;
      }
      _state = VoiceTurnState.capturing;
      return true;
    } catch (error) {
      _lastError = error;
      _state = VoiceTurnState.failed;
      return false;
    }
  }

  /// 收到一段音频。只有 capturing 且未取消时才排队上传。
  void onFrame(VoiceFrame frame) {
    if (_cancelled || _state != VoiceTurnState.capturing) {
      return;
    }
    // 去重看在途队列，而不是只看已完成的上传，否则同一序号会重复入队。
    if (_turnId == null || frame.sequence <= _queuedSequence) {
      return;
    }
    _queuedSequence = frame.sequence;
    final turnId = _turnId!;
    _uploadTail = _uploadTail.then((_) async {
      // 排队期间可能已被取消：出队时再确认一次。
      if (_cancelled) {
        return;
      }
      try {
        await transport.sendFrame(turnId: turnId, frame: frame);
        _lastSentSequence = frame.sequence;
        _lastError = null;
      } catch (error) {
        _lastError = error;
      }
    });
  }

  /// 浏览器侧判定说完时调用：封口并返回候选文字。
  Future<VoiceSealResult?> finish() async {
    if (_turnId == null || _cancelled) {
      return null;
    }
    final turnId = _turnId!;
    _state = VoiceTurnState.sealing;
    await _uploadTail;
    if (_cancelled) {
      return null;
    }
    try {
      final result = await transport.seal(
        turnId: turnId,
        operationId: _newOperationId(),
        lastSequence: _lastSentSequence,
      );
      _state = result.state;
      return result;
    } catch (error) {
      _lastError = error;
      _state = VoiceTurnState.failed;
      return null;
    }
  }

  /// 临时文字流。这里只转发，不参与任何状态转换：临时文字不能推动回合往前走。
  Stream<String> partials() {
    final turnId = _turnId;
    if (turnId == null) {
      return const Stream<String>.empty();
    }
    return transport.subscribePartials(turnId);
  }

  /// 采用当前终稿。服务端只记录采用这一刻；文字交给调用方处置。
  ///
  /// [onAdopted] 在服务端确认后触发，带回采用时的文字（编辑版优先），
  /// 供房间页预填文字提问入口。控制器本身不发起问答。
  Future<bool> adopt({
    String? editedText,
    void Function(String text)? onAdopted,
  }) async {
    final turnId = _turnId;
    if (turnId == null || _state != VoiceTurnState.review) {
      return false;
    }
    // 编辑后的文字以本地为准；本轮不把它发出去，只记下用户改过。
    editedTextUsed = editedText;
    try {
      await transport.adopt(turnId: turnId, operationId: _newOperationId());
      _adopted = true;
      final adoptedText = editedText;
      if (adoptedText != null && adoptedText.trim().isNotEmpty) {
        onAdopted?.call(adoptedText);
      }
      return true;
    } catch (error) {
      _lastError = error;
      return false;
    }
  }

  bool _adopted = false;

  /// 是否已经采用过终稿。
  bool get adopted => _adopted;

  /// 用户采用时该段文字（编辑版优先）。本轮只用于本地展示与记录。
  String? editedTextUsed;

  /// 取消本轮。立即生效，不等在途请求。
  Future<void> cancel() async {
    if (_cancelled) {
      return;
    }
    _cancelled = true;
    final wasActive = _state != VoiceTurnState.idle;
    _state = VoiceTurnState.cancelled;
    final turnId = _turnId;
    if (!wasActive || turnId == null) {
      return;
    }
    try {
      await transport.cancel(turnId: turnId, operationId: _newOperationId());
    } catch (error) {
      _lastError = error;
    }
  }

  static String _defaultOperationId() {
    final micros = DateTime.now().microsecondsSinceEpoch;
    return 'op_${micros.toRadixString(36)}_${_randomSuffix()}';
  }

  static int _counter = 0;
  static String _randomSuffix() {
    _counter = (_counter + 1) & 0xffff;
    return _counter.toRadixString(16);
  }
}

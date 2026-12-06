import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:just_audio/just_audio.dart';

import 'gemini_service.dart';
import 'ride_settings.dart';

class RideAudioHandler extends BaseAudioHandler with QueueHandler, SeekHandler {
  RideAudioHandler({GeminiService? gemini})
      : _gemini = gemini ?? GeminiService() {
    _player.playbackEventStream.listen(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {
        _publish('Audio playback error: $error');
      },
    );
    mediaItem.add(const MediaItem(
      id: 'ridelingo',
      title: 'RideLingo',
      artist: 'Hands-free language practice',
    ));
    _publish('Ready');
  }

  final AudioPlayer _player = AudioPlayer();
  final FlutterTts _tts = FlutterTts();
  final GeminiService _gemini;
  final List<SentencePair> _queue = [];
  final List<String> _recentSources = [];
  final Set<String> _knownSources = {};
  RideSettings _settings = const RideSettings();
  String _apiKey = '';
  SentencePair? _currentPair;
  String _phase = 'Ready';
  bool _running = false;
  bool _paused = false;
  bool _fetching = false;
  bool _skipRequested = false;
  bool _replayRequested = false;
  bool _fatalApiError = false;
  int _sessionToken = 0;
  Completer<void> _controlSignal = Completer<void>();

  bool get isRunning => _running;

  Future<void> startRide({
    required RideSettings settings,
    required String apiKey,
  }) async {
    await _configureSpeech();
    await _player.setAudioSource(
      AudioSource.uri(Uri.dataFromBytes(_wav(), mimeType: 'audio/wav')),
    );
    _settings = settings;
    _apiKey = apiKey;
    _queue.clear();
    _recentSources.clear();
    _knownSources.clear();
    _fatalApiError = false;
    _currentPair = null;
    _skipRequested = false;
    _replayRequested = false;
    _running = true;
    _paused = false;
    final token = ++_sessionToken;
    await (await AudioSession.instance)
        .configure(const AudioSessionConfiguration.speech());
    _publish('Connecting');
    unawaited(_fetchBatch(token));
    unawaited(_driveGuarded(token));
  }

  @override
  Future<dynamic> customAction(String name, [Map<String, dynamic>? extras]) async {
    switch (name) {
      case 'startRide':
        final values = extras ?? <String, dynamic>{};
        await startRide(
          settings: RideSettings.fromMap(values),
          apiKey: values['apiKey'] as String? ?? '',
        );
        return null;
      case 'updateSettings':
        await updateSettings(RideSettings.fromMap(extras ?? {}));
        return null;
      default:
        return super.customAction(name, extras);
    }
  }

  Future<void> updateSettings(RideSettings settings) async {
    _settings = settings;
    _queue.clear();
    if (!_running) {
      _publish('Ready');
      return;
    }
    _currentPair = null;
    _replayRequested = false;
    final token = ++_sessionToken;
    _notifyControl();
    await _tts.stop();
    await _player.stop();
    _publish('Updating language settings');
    unawaited(_fetchBatch(token));
    unawaited(_driveGuarded(token));
  }

  @override
  Future<void> play() async {
    if (!_running || !_paused) return;
    _paused = false;
    _notifyControl();
    _publish(_phase);
  }

  @override
  Future<void> pause() async {
    if (!_running || _paused) return;
    _paused = true;
    _notifyControl();
    await _tts.stop();
    await _player.pause();
    _publish('Paused');
  }

  @override
  Future<void> skipToNext() async {
    if (!_running) return;
    if (_phase == 'Your turn' || _phase == 'Rest break') {
      _skipRequested = true;
      _notifyControl();
    }
  }

  @override
  Future<void> skipToPrevious() async {
    if (!_running || _currentPair == null) return;
    _replayRequested = true;
    final token = ++_sessionToken;
    _notifyControl();
    await _tts.stop();
    await _player.stop();
    _publish('Replaying sentence');
    unawaited(_driveGuarded(token));
  }

  @override
  Future<void> stop() async {
    _running = false;
    _paused = false;
    _sessionToken++;
    _notifyControl();
    await _tts.stop();
    await _player.stop();
    _queue.clear();
    _publish('Ride stopped');
    playbackState.add(playbackState.value.copyWith(
      playing: false,
      processingState: AudioProcessingState.idle,
      controls: const [MediaControl.play],
    ));
    await super.stop();
  }

  Future<void> _configureSpeech() async {
    if (Platform.isAndroid) {
      await _tts.setEngine('com.google.android.tts');
    }
    await _tts.awaitSpeakCompletion(true);
    await _tts.setSpeechRate(0.47);
    await _tts.setPitch(1.0);
  }

  Future<void> _drive(int token) async {
    while (_isCurrent(token)) {
      if (_paused) {
        await _waitForControl();
        continue;
      }

      if (_replayRequested && _currentPair != null) {
        _replayRequested = false;
      } else {
        _currentPair = await _nextPair(token);
      }
      if (!_isCurrent(token) || _currentPair == null) return;
      final pair = _currentPair!;

      if (!await _speak(pair.source, _settings.sourceCode, 'Source · pass 1', token)) {
        return;
      }
      if (!await _wait(const Duration(milliseconds: 2500), token)) return;
      if (!await _speak(pair.source, _settings.sourceCode, 'Source · pass 2', token)) {
        return;
      }
      if (!await _chime(330, token)) return;
      if (!await _countdown(
        _settings.attemptSeconds,
        'Your turn',
        token,
        skippable: true,
      )) {
        return;
      }
      if (!await _chime(660, token)) return;
      if (!await _speak(pair.target, _settings.targetCode, 'Answer · pass 1', token)) {
        return;
      }
      if (!await _wait(const Duration(milliseconds: 2500), token)) return;
      if (!await _speak(pair.target, _settings.targetCode, 'Answer · pass 2', token)) {
        return;
      }
      if (!await _countdown(
        _settings.breakSeconds,
        'Rest break',
        token,
        skippable: true,
      )) {
        return;
      }
    }
  }

  Future<void> _driveGuarded(int token) async {
    try {
      await _drive(token);
    } on Exception catch (error) {
      if (_isCurrent(token)) {
        _running = false;
        _sessionToken++;
        await _tts.stop();
        await _player.stop();
        _publish('Ride error: $error');
      }
    }
  }

  Future<SentencePair?> _nextPair(int token) async {
    while (_isCurrent(token)) {
      if (_fatalApiError) return null;
      if (_queue.isNotEmpty) {
        final pair = _queue.removeAt(0);
        _recentSources.add('[${_settings.sourceCode}] ${pair.source}');
        if (_recentSources.length > 10) _recentSources.removeAt(0);
        if (_queue.length < 2) unawaited(_fetchBatch(token));
        return pair;
      }
      _publish('Waiting for sentences');
      await _fetchBatch(token);
      if (_queue.isEmpty && _isCurrent(token)) {
        await _wait(const Duration(seconds: 2), token, keepSilence: false);
      }
    }
    return null;
  }

  Future<void> _fetchBatch(int token) async {
    if (_fetching || !_isCurrent(token)) return;
    _fetching = true;
    var delay = const Duration(seconds: 1);
    try {
      while (_isCurrent(token)) {
        try {
          final pairs = await _gemini.generateBatch(
            key: _apiKey,
            settings: _settings,
            recentSources: List<String>.of(_recentSources),
          );
          if (!_isCurrent(token)) return;
          final freshPairs = pairs.where((pair) {
            return _knownSources
                .add(_sourceKey(_settings.sourceCode, pair.source));
          }).toList();
          if (freshPairs.isEmpty) {
            throw const GeminiException(
              'Gemini repeated recent sentences. Requesting a fresh batch.',
            );
          }
          _queue.addAll(freshPairs);
          _publish(_paused ? 'Paused' : 'Ready for next sentence');
          return;
        } on GeminiException catch (error) {
          if (!_isCurrent(token)) return;
          _publish('Connection issue · retrying');
          if (error.message.startsWith('That API key was rejected')) {
            _fatalApiError = true;
            _running = false;
            _sessionToken++;
            _notifyControl();
            await _tts.stop();
            await _player.stop();
            _publish(error.message);
            return;
          }
          await _wait(delay, token, keepSilence: false);
          if (delay < const Duration(seconds: 8)) {
            delay *= 2;
          }
        }
      }
    } finally {
      _fetching = false;
    }
  }

  Future<bool> _speak(
    String sentence,
    String locale,
    String phase,
    int token,
  ) async {
    while (_isCurrent(token)) {
      await _waitUntilResumed(token);
      if (!_isCurrent(token)) return false;
      _phase = phase;
      _publish('$phase · $sentence');
      try {
        await _tts.setLanguage(locale);
        await _tts.speak(sentence);
      } on Exception catch (error) {
        _publish('TTS error: $error');
        return false;
      }
      if (!_isCurrent(token)) return false;
      if (_paused) continue;
      return true;
    }
    return false;
  }

  Future<bool> _countdown(
    int seconds,
    String phase,
    int token, {
    required bool skippable,
  }) async {
    _phase = phase;
    await _playSilence();
    for (var remaining = seconds; remaining > 0; remaining--) {
      if (!_isCurrent(token)) return false;
      _publish('$phase · ${remaining}s');
      final elapsed = await _wait(
        const Duration(seconds: 1),
        token,
        skippable: skippable,
        stopSilenceWhenDone: false,
      );
      if (!elapsed || !_isCurrent(token)) {
        if (_isCurrent(token) && !_paused) await _player.stop();
        return false;
      }
      if (_skipRequested) {
        _skipRequested = false;
        break;
      }
    }
    if (_isCurrent(token) && !_paused) await _player.stop();
    return _isCurrent(token);
  }

  Future<bool> _wait(
    Duration duration,
    int token, {
    bool keepSilence = true,
    bool skippable = false,
    bool stopSilenceWhenDone = true,
  }) async {
    var remaining = duration;
    while (_isCurrent(token) && remaining > Duration.zero) {
      if (skippable && _skipRequested) return true;
      if (_paused) {
        await _waitForControl();
        continue;
      }
      if (keepSilence) await _playSilence();
      final signal = _controlSignal.future;
      final elapsed = Stopwatch()..start();
      await Future.any<void>([
        Future<void>.delayed(remaining > const Duration(seconds: 1)
            ? const Duration(seconds: 1)
            : remaining),
        signal,
      ]);
      elapsed.stop();
      if (!_paused) {
        remaining -= elapsed.elapsed;
        if (remaining < Duration.zero) remaining = Duration.zero;
      }
      if (keepSilence &&
          (_paused || !_isCurrent(token) ||
              (stopSilenceWhenDone && remaining == Duration.zero))) {
        await _player.stop();
      }
    }
    if (keepSilence && stopSilenceWhenDone && _isCurrent(token) && !_paused) {
      await _player.stop();
    }
    return _isCurrent(token);
  }

  Future<void> _waitUntilResumed(int token) async {
    while (_paused && _isCurrent(token)) {
      await _waitForControl();
    }
  }

  Future<void> _waitForControl() {
    final signal = _controlSignal.future;
    return signal;
  }

  void _notifyControl() {
    final previous = _controlSignal;
    _controlSignal = Completer<void>();
    if (!previous.isCompleted) previous.complete();
  }

  Future<bool> _chime(int frequency, int token) async {
    if (!_isCurrent(token)) return false;
    await _player.stop();
    await _player.setLoopMode(LoopMode.off);
    await _player.setAudioSource(
      AudioSource.uri(Uri.dataFromBytes(
        _wav(frequency: frequency, durationMilliseconds: 120),
        mimeType: 'audio/wav',
      )),
    );
    await _player.play();
    return _isCurrent(token);
  }

  Future<void> _playSilence() async {
    if (!_player.playing) {
      await _player.setAudioSource(
        AudioSource.uri(Uri.dataFromBytes(_wav(), mimeType: 'audio/wav')),
      );
      await _player.setLoopMode(LoopMode.one);
      unawaited(_player.play().catchError((Object error) {
        _publish('Silent audio loop error: $error');
      }));
    }
  }

  bool _isCurrent(int token) => _running && token == _sessionToken;

  String _sourceKey(String languageCode, String sentence) =>
      '$languageCode:${sentence.toLowerCase().trim().replaceAll(RegExp(r'\s+'), ' ')}';

  void _publish(String message) {
    customEvent.add({
      'type': 'status',
      'status': message,
      'running': _running,
      'paused': _paused,
      'phase': _phase,
    });
    final playing = _running && !_paused;
    playbackState.add(PlaybackState(
      controls: [
        MediaControl.skipToPrevious,
        playing ? MediaControl.pause : MediaControl.play,
        MediaControl.skipToNext,
        MediaControl.stop,
      ],
      systemActions: const {
        MediaAction.play,
        MediaAction.pause,
        MediaAction.skipToNext,
        MediaAction.skipToPrevious,
        MediaAction.stop,
      },
      androidCompactActionIndices: const [0, 1, 2],
      processingState: _running
          ? AudioProcessingState.ready
          : AudioProcessingState.idle,
      playing: playing,
    ));
  }

  Uint8List _wav({
    int sampleRate = 8000,
    int? frequency,
    int durationMilliseconds = 1000,
  }) {
    final sampleCount = sampleRate * durationMilliseconds ~/ 1000;
    final bytes = ByteData(44 + sampleCount * 2);
    final dataLength = sampleCount * 2;
    void writeAscii(int offset, String value) {
      for (var i = 0; i < value.length; i++) {
        bytes.setUint8(offset + i, value.codeUnitAt(i));
      }
    }

    writeAscii(0, 'RIFF');
    bytes.setUint32(4, 36 + dataLength, Endian.little);
    writeAscii(8, 'WAVE');
    writeAscii(12, 'fmt ');
    bytes.setUint32(16, 16, Endian.little);
    bytes.setUint16(20, 1, Endian.little);
    bytes.setUint16(22, 1, Endian.little);
    bytes.setUint32(24, sampleRate, Endian.little);
    bytes.setUint32(28, sampleRate * 2, Endian.little);
    bytes.setUint16(32, 2, Endian.little);
    bytes.setUint16(34, 16, Endian.little);
    writeAscii(36, 'data');
    bytes.setUint32(40, dataLength, Endian.little);
    for (var i = 0; i < sampleCount; i++) {
      final envelope = frequency == null ? 0.0 : (1 - i / sampleCount);
      final sample = frequency == null
          ? 0
          : (1200 *
                  envelope *
                  math.sin(i * frequency * 2 * math.pi / sampleRate))
              .round();
      bytes.setInt16(44 + i * 2, sample, Endian.little);
    }
    return bytes.buffer.asUint8List();
  }
}

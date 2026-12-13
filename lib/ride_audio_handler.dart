import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:just_audio/just_audio.dart';

import 'ride_settings.dart';

class RideAudioHandler extends BaseAudioHandler with QueueHandler, SeekHandler {
  RideAudioHandler() {
    _player.playbackEventStream.listen(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {
        _publish('Audio playback error: $error');
      },
    );
    mediaItem.add(
      const MediaItem(
        id: 'ridelingo',
        title: 'RideLingo',
        artist: 'Hands-free language practice',
      ),
    );
    _publish('Ready');
  }

  final AudioPlayer _player = AudioPlayer();
  final FlutterTts _tts = FlutterTts();
  final math.Random _random = math.Random();
  final List<SentencePair> _ridePairs = [];
  RideSettings _settings = const RideSettings();
  SentencePair? _currentPair;
  String? _lastPlayedSource;
  int _pairIndex = 0;
  String _phase = 'Ready';
  bool _running = false;
  bool _paused = false;
  bool _skipRequested = false;
  bool _replayRequested = false;
  int _sessionToken = 0;
  Completer<void> _controlSignal = Completer<void>();

  bool get isRunning => _running;

  Future<void> startRide({
    required RideSettings settings,
    required List<SentencePair> sentencePairs,
  }) async {
    if (sentencePairs.isEmpty) {
      throw StateError(
        'Load sentences for this selection before starting a ride.',
      );
    }
    await _configureSpeech();
    await _player.setAudioSource(
      AudioSource.uri(Uri.dataFromBytes(_wav(), mimeType: 'audio/wav')),
    );
    _settings = settings;
    _ridePairs
      ..clear()
      ..addAll(sentencePairs)
      ..shuffle(_random);
    _pairIndex = 0;
    _lastPlayedSource = null;
    _currentPair = null;
    _skipRequested = false;
    _replayRequested = false;
    _running = true;
    _paused = false;
    final token = ++_sessionToken;
    await (await AudioSession.instance).configure(
      const AudioSessionConfiguration.speech(),
    );
    _publish('Connecting');
    unawaited(_driveGuarded(token));
  }

  @override
  Future<dynamic> customAction(
    String name, [
    Map<String, dynamic>? extras,
  ]) async {
    switch (name) {
      case 'startRide':
        final values = extras ?? <String, dynamic>{};
        await startRide(
          settings: RideSettings.fromMap(values),
          sentencePairs: _pairsFrom(values['pairs']),
        );
        return null;
      case 'updateSettings':
        await updateSettings(RideSettings.fromMap(extras ?? {}));
        return null;
      case 'updateLibrary':
        final values = extras ?? <String, dynamic>{};
        final rawSettings = values['settings'];
        if (rawSettings is! Map) {
          throw const FormatException('Ride settings were missing.');
        }
        await updateLibrary(
          RideSettings.fromMap(rawSettings),
          _pairsFrom(values['pairs']),
        );
        return null;
      default:
        return super.customAction(name, extras);
    }
  }

  List<SentencePair> _pairsFrom(Object? rawPairs) {
    if (rawPairs is! List) {
      throw const FormatException('Sentence bank data was missing.');
    }
    final pairs = rawPairs
        .map((item) {
          if (item is! Map ||
              item['source'] is! String ||
              item['target'] is! String) {
            throw const FormatException(
              'Sentence bank contains an invalid pair.',
            );
          }
          return SentencePair(
            source: (item['source'] as String).trim(),
            target: (item['target'] as String).trim(),
          );
        })
        .toList(growable: true);
    if (pairs.any((pair) => pair.source.isEmpty || pair.target.isEmpty)) {
      throw const FormatException('Sentence bank contains an empty sentence.');
    }
    return pairs;
  }

  Future<void> updateSettings(RideSettings settings) async {
    _settings = settings;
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
    unawaited(_driveGuarded(token));
  }

  Future<void> updateLibrary(
    RideSettings settings,
    List<SentencePair> sentencePairs,
  ) async {
    _settings = settings;
    _sessionToken++;
    final token = _sessionToken;
    _notifyControl();
    await _tts.stop();
    await _player.stop();
    _ridePairs
      ..clear()
      ..addAll(sentencePairs)
      ..shuffle(_random);
    _pairIndex = 0;
    _lastPlayedSource = null;
    _currentPair = null;
    _replayRequested = false;
    _skipRequested = false;

    if (sentencePairs.isEmpty) {
      _running = false;
      _paused = false;
      _publish('No sentences saved for this selection');
      return;
    }
    _running = true;
    _paused = false;
    _publish('Playing selected sentence bank');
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
    _ridePairs.clear();
    _publish('Ride stopped');
    playbackState.add(
      playbackState.value.copyWith(
        playing: false,
        processingState: AudioProcessingState.idle,
        controls: const [MediaControl.play],
      ),
    );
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
        _currentPair = _nextPair();
      }
      if (!_isCurrent(token)) return;
      if (_currentPair == null) {
        _running = false;
        _publish('Sentence bank is empty');
        return;
      }
      final pair = _currentPair!;

      if (!await _speak(
        pair.source,
        _settings.sourceCode,
        'Source · pass 1',
        token,
      )) {
        return;
      }
      if (!await _wait(const Duration(milliseconds: 2500), token)) return;
      if (!await _speak(
        pair.source,
        _settings.sourceCode,
        'Source · pass 2',
        token,
      )) {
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
      if (!await _speak(
        pair.target,
        _settings.targetCode,
        'Answer · pass 1',
        token,
      )) {
        return;
      }
      if (!await _wait(const Duration(milliseconds: 2500), token)) return;
      if (!await _speak(
        pair.target,
        _settings.targetCode,
        'Answer · pass 2',
        token,
      )) {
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

  SentencePair? _nextPair() {
    if (_ridePairs.isEmpty) return null;
    if (_pairIndex == _ridePairs.length) {
      _ridePairs.shuffle(_random);
      if (_ridePairs.length > 1 &&
          _ridePairs.first.source == _lastPlayedSource) {
        final differentIndex = 1 + _random.nextInt(_ridePairs.length - 1);
        final first = _ridePairs[0];
        _ridePairs[0] = _ridePairs[differentIndex];
        _ridePairs[differentIndex] = first;
      }
      _pairIndex = 0;
    }
    final pair = _ridePairs[_pairIndex++];
    _lastPlayedSource = pair.source;
    return pair;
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
        Future<void>.delayed(
          remaining > const Duration(seconds: 1)
              ? const Duration(seconds: 1)
              : remaining,
        ),
        signal,
      ]);
      elapsed.stop();
      if (!_paused) {
        remaining -= elapsed.elapsed;
        if (remaining < Duration.zero) remaining = Duration.zero;
      }
      if (keepSilence &&
          (_paused ||
              !_isCurrent(token) ||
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
      AudioSource.uri(
        Uri.dataFromBytes(
          _wav(frequency: frequency, durationMilliseconds: 120),
          mimeType: 'audio/wav',
        ),
      ),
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
      unawaited(
        _player.play().catchError((Object error) {
          _publish('Silent audio loop error: $error');
        }),
      );
    }
  }

  bool _isCurrent(int token) => _running && token == _sessionToken;

  void _publish(String message) {
    customEvent.add({
      'type': 'status',
      'status': message,
      'running': _running,
      'paused': _paused,
      'phase': _phase,
    });
    final playing = _running && !_paused;
    playbackState.add(
      PlaybackState(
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
      ),
    );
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

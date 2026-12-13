import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'gemini_service.dart';
import 'ride_audio_handler.dart';
import 'ride_settings.dart';
import 'sentence_library.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(RideLingoApp());
}

class RideLingoApp extends StatelessWidget {
  RideLingoApp({super.key, SentenceLibrary? sentenceLibrary})
    : _sentenceLibrary = sentenceLibrary ?? SqliteSentenceLibrary();

  final SentenceLibrary _sentenceLibrary;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'RideLingo',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      brightness: Brightness.dark,
      scaffoldBackgroundColor: const Color(0xFF0B1110),
      colorScheme: const ColorScheme.dark(
        primary: Color(0xFFB9F36A),
        secondary: Color(0xFFB9F36A),
        surface: Color(0xFF141E1B),
        error: Color(0xFFFF8B80),
      ),
      fontFamily: 'Roboto',
      appBarTheme: const AppBarTheme(
        backgroundColor: Color(0xFF0B1110),
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xFF1A2622),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 15,
        ),
      ),
      snackBarTheme: const SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
      ),
    ),
    home: RideLingoHome(sentenceLibrary: _sentenceLibrary),
  );
}

class RideLingoHome extends StatefulWidget {
  const RideLingoHome({required this.sentenceLibrary, super.key});

  final SentenceLibrary sentenceLibrary;

  @override
  State<RideLingoHome> createState() => _RideLingoHomeState();
}

class _RideLingoHomeState extends State<RideLingoHome>
    with WidgetsBindingObserver {
  static const _apiKeyPref = 'gemini_api_key';
  static const _settingsPref = 'ride_settings';

  final GeminiService _gemini = GeminiService();
  final FlutterTts _tts = FlutterTts();
  SharedPreferences? _preferences;
  RideSettings _settings = const RideSettings();
  AudioHandler? _audioHandler;
  StreamSubscription<dynamic>? _audioEvents;
  String? _apiKey;
  String? _loadError;
  String? _voiceError;
  String _rideStatus = 'Ready when you are';
  bool _ready = false;
  bool _startingRide = false;
  bool _rideActive = false;
  bool _ridePaused = false;
  bool _settingsSaving = false;
  bool _voiceCheckRunning = false;
  bool _sentenceBankLoading = false;
  bool _sentenceBankClearing = false;
  int _sentenceBankProgress = 0;
  int _sentenceCount = 0;
  String? _sentenceBankError;
  int _settingsWritesPending = 0;
  Future<void> _settingsWrite = Future<void>.value();

  bool get _sentenceBankSettingsEnabled =>
      !_sentenceBankLoading && !_sentenceBankClearing && !_rideActive;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadPreferences());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _apiKey != null &&
        Platform.isAndroid) {
      unawaited(_checkVoicePacks());
    }
  }

  Future<void> _loadPreferences() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      RideSettings settings = const RideSettings();
      final encodedSettings = preferences.getString(_settingsPref);
      if (encodedSettings != null) {
        final decoded = jsonDecode(encodedSettings) as Map<String, dynamic>;
        settings = RideSettings.fromMap(decoded);
      }
      await widget.sentenceLibrary.open();
      final sentenceCount = await widget.sentenceLibrary.countFor(settings);
      if (!mounted) return;
      setState(() {
        _preferences = preferences;
        _apiKey = preferences.getString(_apiKeyPref);
        _settings = settings;
        _sentenceCount = sentenceCount;
        _ready = true;
      });
      if (_apiKey != null && Platform.isAndroid) {
        unawaited(_checkVoicePacks());
      }
    } on Exception catch (error) {
      if (mounted) setState(() => _loadError = error.toString());
    }
  }

  Future<void> _checkVoicePacks() async {
    if (_voiceCheckRunning) return;
    _voiceCheckRunning = true;
    try {
      await _tts.setEngine('com.google.android.tts');
      final voices = await _tts.getVoices as List<dynamic>;
      final installedLocales = voices
          .whereType<Map<dynamic, dynamic>>()
          .map((voice) => voice['locale']?.toString().toLowerCase() ?? '')
          .where((locale) => locale.isNotEmpty)
          .toList();
      final missing = RideLanguage.all.where((language) {
        final expectedLocale = language.code.toLowerCase();
        return !installedLocales.any(
          (locale) => locale.replaceAll('_', '-') == expectedLocale,
        );
      }).toList();
      if (mounted) {
        setState(() {
          _voiceError = missing.isEmpty
              ? null
              : 'Download Google TTS voices for ${missing.map((v) => v.name).join(', ')} '
                    'before your ride.';
        });
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _voiceError = 'Could not check Google TTS voices: $error',
        );
      }
    } finally {
      _voiceCheckRunning = false;
    }
  }

  Future<void> _saveVerifiedKey(String key) async {
    await _gemini.verifyKey(key);
    final saved = await _preferences!.setString(_apiKeyPref, key);
    if (!saved) {
      throw const GeminiException('Could not save the API key on this device.');
    }
    if (!mounted) return;
    setState(() => _apiKey = key);
    if (Platform.isAndroid) unawaited(_checkVoicePacks());
  }

  Future<String?> _verifyAndSaveKey(String key) async {
    try {
      await _saveVerifiedKey(key);
      return null;
    } on GeminiException catch (error) {
      return error.message;
    } on Exception catch (error) {
      return 'Could not verify the key: $error';
    }
  }

  Future<void> _showKeyDialog() async {
    await showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: const Color(0xFF141E1B),
        insetPadding: const EdgeInsets.all(20),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: KeySetupForm(inDialog: true, onVerify: _verifyAndSaveKey),
        ),
      ),
    );
  }

  Future<void> _saveSettings(RideSettings settings) async {
    final previous = _settings;
    final sentenceBankChanged =
        previous.sourceCode != settings.sourceCode ||
        previous.targetCode != settings.targetCode ||
        previous.level != settings.level;
    setState(() {
      _settings = settings;
      _settingsSaving = true;
      _settingsWritesPending++;
      if (sentenceBankChanged) {
        _sentenceCount = 0;
        _sentenceBankError = null;
      }
    });
    final write = _settingsWrite.then((_) async {
      final saved = await _preferences!.setString(
        _settingsPref,
        jsonEncode(settings.toMap()),
      );
      if (!saved) throw StateError('Settings could not be saved.');
      final count = await widget.sentenceLibrary.countFor(settings);
      if (mounted && _sameSentenceBank(settings, _settings)) {
        setState(() => _sentenceCount = count);
      }
      if (_rideActive && _audioHandler != null) {
        if (sentenceBankChanged) {
          final pairs = await widget.sentenceLibrary.readFor(settings);
          await _audioHandler!.customAction('updateLibrary', {
            'settings': settings.toMap(),
            'pairs': _pairsToMaps(pairs),
          });
        } else {
          await _audioHandler!.customAction('updateSettings', settings.toMap());
        }
      }
    });
    _settingsWrite = write.catchError((Object _) {});
    try {
      await write;
    } on Exception catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Settings could not be saved: $error')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _settingsWritesPending--;
          _settingsSaving = _settingsWritesPending > 0;
        });
      }
    }
  }

  Future<void> _loadSentenceBank() async {
    final apiKey = _apiKey;
    if (apiKey == null || _sentenceBankLoading || _rideActive) return;
    final settings = _settings;
    var saved = 0;
    setState(() {
      _sentenceBankLoading = true;
      _sentenceBankProgress = 0;
      _sentenceBankError = null;
    });

    try {
      final recent = await widget.sentenceLibrary.recentSourcesFor(
        settings,
        limit: 20,
      );
      var attempts = 0;
      while (saved < 50 && attempts < 20) {
        attempts++;
        final batch = await _gemini.generateBatch(
          key: apiKey,
          settings: settings,
          recentSources: List<String>.of(recent),
        );
        final remaining = 50 - saved;
        final candidates = batch.take(remaining).toList(growable: false);
        final added =
            await widget.sentenceLibrary.insertBatch(settings, candidates);
        saved += added;
        for (final pair in batch) {
          if (!recent.any(
            (source) => source.toLowerCase() == pair.source.toLowerCase(),
          )) {
            recent.add(pair.source);
          }
        }
        if (recent.length > 20) {
          recent.removeRange(0, recent.length - 20);
        }
        if (mounted) setState(() => _sentenceBankProgress = saved);
      }
      if (saved < 50) {
        throw GeminiException(
          'Gemini returned too many repeated sentences. Saved $saved of 50; '
          'tap Load 50 more to try again.',
        );
      }
    } on GeminiException catch (error) {
      if (mounted) {
        setState(() {
          _sentenceBankError = saved == 0
              ? error.message
              : 'Saved $saved of 50. ${error.message}';
        });
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _sentenceBankError = saved == 0
              ? 'Could not save this sentence batch: $error'
              : 'Saved $saved of 50. Could not continue: $error';
        });
      }
    } finally {
      try {
        final count = await widget.sentenceLibrary.countFor(settings);
        if (mounted && _sameSentenceBank(settings, _settings)) {
          setState(() => _sentenceCount = count);
        }
      } on Exception catch (error) {
        if (mounted) {
          setState(
            () => _sentenceBankError ??=
                'Could not refresh the sentence count: $error',
          );
        }
      }
      if (mounted) setState(() => _sentenceBankLoading = false);
    }

    if (saved == 50 && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Added 50 sentences to this bank.')),
      );
    }
  }

  Future<void> _clearSentenceBank() async {
    if (_rideActive ||
        _sentenceBankLoading ||
        _sentenceBankClearing ||
        _sentenceCount == 0) {
      return;
    }
    final settings = _settings;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear this sentence bank?'),
        content: Text(
          'This removes only ${settings.source.name} → ${settings.target.name} '
          'sentences at ${settings.level}. Other language and difficulty banks '
          'will stay saved.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFFF8B80),
              foregroundColor: const Color(0xFF291311),
            ),
            child: const Text('Clear bank'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() {
      _sentenceBankClearing = true;
      _sentenceBankError = null;
    });
    try {
      await widget.sentenceLibrary.clearFor(settings);
      final count = await widget.sentenceLibrary.countFor(settings);
      if (mounted && _sameSentenceBank(settings, _settings)) {
        setState(() => _sentenceCount = count);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('This sentence bank was cleared.')),
        );
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _sentenceBankError = 'Could not clear this bank: $error',
        );
      }
    } finally {
      if (mounted) setState(() => _sentenceBankClearing = false);
    }
  }

  bool _sameSentenceBank(RideSettings first, RideSettings second) =>
      first.sourceCode == second.sourceCode &&
      first.targetCode == second.targetCode &&
      first.level == second.level;

  List<Map<String, String>> _pairsToMaps(List<SentencePair> pairs) => pairs
      .map((pair) => {'source': pair.source, 'target': pair.target})
      .toList(growable: false);

  Future<void> _startRide() async {
    if (_apiKey == null || _rideActive || _startingRide) return;
    setState(() {
      _startingRide = true;
      _rideStatus = 'Loading selected sentence bank…';
    });
    try {
      final settings = _settings;
      final pairs = await widget.sentenceLibrary.readFor(settings);
      if (pairs.isEmpty) {
        if (mounted) {
          setState(() {
            _rideStatus =
                'No saved sentence pairs for this selection. Load a bank first.';
          });
        }
        return;
      }
      final handler =
          _audioHandler ??
          await AudioService.init<RideAudioHandler>(
            builder: RideAudioHandler.new,
            config: const AudioServiceConfig(
              androidNotificationChannelId: 'com.ridelingo.audio',
              androidNotificationChannelName: 'RideLingo playback',
              androidNotificationOngoing: false,
              androidStopForegroundOnPause: false,
            ),
          );
      if (_audioHandler == null) {
        _audioHandler = handler;
        _audioEvents = handler.customEvent.listen(_handleAudioEvent);
      }
      if (mounted) {
        setState(() {
          _rideActive = true;
          _ridePaused = false;
          _rideStatus = 'Starting ride…';
        });
      }
      await handler.customAction('startRide', {
        ...settings.toMap(),
        'pairs': _pairsToMaps(pairs),
      });
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _rideActive = false;
          _rideStatus = 'Could not start the ride: $error';
        });
      }
    } finally {
      if (mounted) setState(() => _startingRide = false);
    }
  }

  void _handleAudioEvent(dynamic event) {
    if (!mounted || event is! Map) return;
    final status = event['status']?.toString();
    if (status == null) return;
    setState(() {
      _rideStatus = status;
      _ridePaused = event['paused'] == true;
      _rideActive = event['running'] == true;
    });
  }

  Future<void> _togglePause() async {
    final handler = _audioHandler;
    if (handler == null) return;
    if (_ridePaused) {
      await handler.play();
    } else {
      await handler.pause();
    }
  }

  Future<void> _stopRide() async {
    final handler = _audioHandler;
    if (handler == null) return;
    await handler.stop();
    if (mounted) {
      setState(() {
        _rideActive = false;
        _ridePaused = false;
        _rideStatus = 'Ride stopped';
      });
    }
  }

  Future<void> _openTtsSettings() async {
    try {
      await const MethodChannel(
        'ridelingo/tts',
      ).invokeMethod<void>('openInstallSettings');
    } on PlatformException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not open TTS settings: ${error.message}'),
          ),
        );
      }
    } on MissingPluginException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('TTS settings are available on Android.'),
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_audioEvents?.cancel());
    unawaited(widget.sentenceLibrary.close());
    _gemini.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return Scaffold(
        body: Center(
          child: _loadError == null
              ? const CircularProgressIndicator()
              : _ErrorPanel(message: _loadError!, onRetry: _loadPreferences),
        ),
      );
    }
    if (_apiKey == null) {
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: KeySetupForm(onVerify: _verifyAndSaveKey),
              ),
            ),
          ),
        ),
      );
    }
    return _buildRideScreen();
  }

  Widget _buildRideScreen() => Scaffold(
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(22, 16, 22, 30),
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: const Color(0xFFB9F36A).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(
                      Icons.pedal_bike_rounded,
                      color: Color(0xFFB9F36A),
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'RIDELINGO',
                          style: TextStyle(
                            letterSpacing: 2.2,
                            fontWeight: FontWeight.w800,
                            fontSize: 16,
                          ),
                        ),
                        Text(
                          'Your pocket-sized language coach',
                          style: TextStyle(
                            color: Color(0xFF9BAAA3),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Replace Gemini API key',
                    onPressed: _showKeyDialog,
                    icon: const Icon(Icons.key_rounded),
                    color: const Color(0xFFB9F36A),
                  ),
                ],
              ),
              const SizedBox(height: 27),
              Text(
                'A little language.\nA lot of road.',
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  height: 1.08,
                  letterSpacing: -0.8,
                ),
              ),
              const SizedBox(height: 9),
              const Text(
                'Set your session before you roll. Then keep your phone tucked away.',
                style: TextStyle(color: Color(0xFF9BAAA3), height: 1.45),
              ),
              if (_voiceError != null) ...[
                const SizedBox(height: 18),
                _VoiceWarning(
                  message: _voiceError!,
                  onOpenSettings: _openTtsSettings,
                ),
              ],
              const SizedBox(height: 23),
              _SettingsCard(
                title: 'LANGUAGE PAIR',
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: _LanguageDropdown(
                            label: 'SOURCE',
                            value: _settings.sourceCode,
                            options: RideLanguage.all
                                .where(
                                  (language) =>
                                      language.code != _settings.targetCode,
                                )
                                .toList(),
                            enabled: _sentenceBankSettingsEnabled,
                            onChanged: (code) => _saveSettings(
                              _settings.copyWith(sourceCode: code),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(top: 19),
                          child: IconButton.filledTonal(
                            tooltip: 'Swap languages',
                            onPressed: _sentenceBankSettingsEnabled
                                ? () => _saveSettings(
                                    _settings.copyWith(
                                      sourceCode: _settings.targetCode,
                                      targetCode: _settings.sourceCode,
                                    ),
                                  )
                                : null,
                            style: IconButton.styleFrom(
                              foregroundColor: const Color(0xFFB9F36A),
                              backgroundColor: const Color(0xFF26362E),
                            ),
                            icon: const Icon(Icons.swap_horiz_rounded),
                          ),
                        ),
                        Expanded(
                          child: _LanguageDropdown(
                            label: 'TARGET',
                            value: _settings.targetCode,
                            options: RideLanguage.all
                                .where(
                                  (language) =>
                                      language.code != _settings.sourceCode,
                                )
                                .toList(),
                            enabled: _sentenceBankSettingsEnabled,
                            onChanged: (code) => _saveSettings(
                              _settings.copyWith(targetCode: code),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 13),
              _SettingsCard(
                title: 'DIFFICULTY',
                child: _ChoiceRow(
                  values: const ['A1-A2', 'B1-B2', 'C1-C2'],
                  selected: _settings.level,
                  enabled: _sentenceBankSettingsEnabled,
                  onSelected: (value) =>
                      _saveSettings(_settings.copyWith(level: value)),
                ),
              ),
              const SizedBox(height: 13),
              _SettingsCard(
                title: 'SENTENCE BANK',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${_settings.source.name} → ${_settings.target.name} '
                      '· ${_settings.level}',
                      style: const TextStyle(
                        color: Color(0xFFD4DDD8),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '$_sentenceCount '
                      '${_sentenceCount == 1 ? 'sentence pair' : 'sentence pairs'} saved',
                      style: const TextStyle(
                        color: Color(0xFF9BAAA3),
                        fontSize: 13,
                      ),
                    ),
                    if (_sentenceBankLoading) ...[
                      const SizedBox(height: 12),
                      LinearProgressIndicator(
                        value: _sentenceBankProgress / 50,
                        minHeight: 5,
                        borderRadius: BorderRadius.circular(4),
                        backgroundColor: const Color(0xFF29362F),
                      ),
                      const SizedBox(height: 7),
                      Text(
                        'Adding $_sentenceBankProgress of 50 new pairs…',
                        style: const TextStyle(
                          color: Color(0xFF9BAAA3),
                          fontSize: 12,
                        ),
                      ),
                    ],
                    if (_sentenceBankError != null) ...[
                      const SizedBox(height: 9),
                      Text(
                        _sentenceBankError!,
                        style: const TextStyle(
                          color: Color(0xFFFF8B80),
                          height: 1.35,
                          fontSize: 12,
                        ),
                      ),
                    ],
                    if (_sentenceCount == 0 && !_sentenceBankLoading) ...[
                      const SizedBox(height: 8),
                      const Text(
                        'Load a sentence bank to enable Start ride.',
                        style: TextStyle(
                          color: Color(0xFF87968E),
                          fontSize: 12,
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: SizedBox(
                            height: 48,
                            child: FilledButton.icon(
                              onPressed: _sentenceBankSettingsEnabled
                                  ? _loadSentenceBank
                                  : null,
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xFFB9F36A),
                                foregroundColor: const Color(0xFF172014),
                                disabledBackgroundColor: const Color(
                                  0xFF334032,
                                ),
                                disabledForegroundColor: const Color(
                                  0xFF9BAAA3,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                              ),
                              icon: _sentenceBankLoading
                                  ? const SizedBox.square(
                                      dimension: 17,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(
                                      Icons.download_rounded,
                                      size: 19,
                                    ),
                              label: const Text('Load 50 pairs'),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: SizedBox(
                            height: 48,
                            child: OutlinedButton.icon(
                              onPressed:
                                  _sentenceBankSettingsEnabled &&
                                      _sentenceCount > 0 &&
                                      !_sentenceBankClearing
                                  ? _clearSentenceBank
                                  : null,
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFFFF8B80),
                                disabledForegroundColor: const Color(
                                  0xFF718078,
                                ),
                                side: const BorderSide(
                                  color: Color(0xFF543A38),
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                              ),
                              icon: _sentenceBankClearing
                                  ? const SizedBox.square(
                                      dimension: 17,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(
                                      Icons.delete_outline_rounded,
                                      size: 19,
                                    ),
                              label: const Text('Clear bank'),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (_rideActive) ...[
                      const SizedBox(height: 9),
                      const Text(
                        'Stop the ride before changing or clearing this bank.',
                        style: TextStyle(
                          color: Color(0xFF87968E),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 13),
              _SettingsCard(
                title: 'YOUR TRANSLATION WINDOW',
                subtitle: 'Time to think and say it out loud',
                child: _ChoiceRow(
                  values: const ['10s', '15s', '20s', '30s', '45s'],
                  selected: '${_settings.attemptSeconds}s',
                  onSelected: (value) => _saveSettings(
                    _settings.copyWith(
                      attemptSeconds: int.parse(
                        value.substring(0, value.length - 1),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 13),
              _SettingsCard(
                title: 'REST BREAK',
                subtitle: 'After the answer, before the next sentence',
                child: _ChoiceRow(
                  values: const ['10s', '15s', '20s', '30s'],
                  selected: '${_settings.breakSeconds}s',
                  onSelected: (value) => _saveSettings(
                    _settings.copyWith(
                      breakSeconds: int.parse(
                        value.substring(0, value.length - 1),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              _RideStatus(
                status: _rideStatus,
                active: _rideActive,
                saving: _settingsSaving,
              ),
              const SizedBox(height: 14),
              if (!_rideActive)
                SizedBox(
                  height: 58,
                  child: FilledButton.icon(
                    onPressed: _sentenceCount > 0 && !_startingRide
                        ? _startRide
                        : null,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFFB9F36A),
                      foregroundColor: const Color(0xFF172014),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(18),
                      ),
                      disabledBackgroundColor: const Color(0xFF334032),
                      disabledForegroundColor: const Color(0xFF9BAAA3),
                      textStyle: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    icon: _startingRide
                        ? const SizedBox.square(
                            dimension: 21,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Color(0xFF172014),
                            ),
                          )
                        : const Icon(Icons.play_arrow_rounded, size: 25),
                    label: Text(_startingRide ? 'Starting…' : 'Start ride'),
                  ),
                )
              else
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _togglePause,
                        icon: Icon(
                          _ridePaused
                              ? Icons.play_arrow_rounded
                              : Icons.pause_rounded,
                        ),
                        label: Text(_ridePaused ? 'Resume' : 'Pause'),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(54),
                          foregroundColor: const Color(0xFFB9F36A),
                          side: const BorderSide(color: Color(0xFF405449)),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _stopRide,
                        icon: const Icon(Icons.stop_rounded),
                        label: const Text('Stop ride'),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(54),
                          foregroundColor: const Color(0xFFFF8B80),
                          side: const BorderSide(color: Color(0xFF543A38)),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              const SizedBox(height: 17),
              const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.mic_off_rounded,
                    size: 17,
                    color: Color(0xFFB9F36A),
                  ),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'No microphone. No recording. No speech recognition.',
                      style: TextStyle(
                        color: Color(0xFF9BAAA3),
                        fontSize: 12,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class KeySetupForm extends StatefulWidget {
  const KeySetupForm({
    required this.onVerify,
    this.inDialog = false,
    super.key,
  });

  final Future<String?> Function(String key) onVerify;
  final bool inDialog;

  @override
  State<KeySetupForm> createState() => _KeySetupFormState();
}

class _KeySetupFormState extends State<KeySetupForm> {
  final _controller = TextEditingController();
  String? _error;
  bool _obscure = true;
  bool _working = false;

  Future<void> _submit() async {
    final key = _controller.text.trim();
    if (key.isEmpty) {
      setState(() => _error = 'Paste your Gemini API key to continue.');
      return;
    }
    setState(() {
      _working = true;
      _error = null;
    });
    final error = await widget.onVerify(key);
    if (!mounted) return;
    setState(() {
      _working = false;
      _error = error;
    });
    if (error == null && widget.inDialog) {
      Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (!widget.inDialog) ...[
        Container(
          width: 54,
          height: 54,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: const Color(0xFFB9F36A).withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(17),
          ),
          child: const Icon(
            Icons.pedal_bike_rounded,
            color: Color(0xFFB9F36A),
            size: 29,
          ),
        ),
        const SizedBox(height: 24),
        const Text(
          'Make every ride\ncount.',
          style: TextStyle(
            fontSize: 34,
            height: 1.08,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.7,
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          'RideLingo turns your ride into a hands-free translation practice. Add your Gemini API key once to get started.',
          style: TextStyle(color: Color(0xFF9BAAA3), fontSize: 15, height: 1.5),
        ),
        const SizedBox(height: 30),
      ] else ...[
        const Text(
          'Gemini API key',
          style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        const Text(
          'Verify a new key to replace the one stored on this device.',
          style: TextStyle(color: Color(0xFF9BAAA3), height: 1.45),
        ),
        const SizedBox(height: 20),
      ],
      TextField(
        controller: _controller,
        obscureText: _obscure,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(
          labelText: 'Gemini API key',
          hintText: 'Paste your key',
          suffixIcon: IconButton(
            tooltip: _obscure ? 'Show key' : 'Hide key',
            onPressed: () => setState(() => _obscure = !_obscure),
            icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
          ),
        ),
      ),
      if (_error != null) ...[
        const SizedBox(height: 12),
        Text(
          _error!,
          style: const TextStyle(color: Color(0xFFFF8B80), height: 1.35),
        ),
      ],
      const SizedBox(height: 16),
      SizedBox(
        height: 54,
        child: FilledButton(
          onPressed: _working ? null : _submit,
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFFB9F36A),
            foregroundColor: const Color(0xFF172014),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            textStyle: const TextStyle(fontWeight: FontWeight.w800),
          ),
          child: _working
              ? const SizedBox.square(
                  dimension: 21,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Color(0xFF172014),
                  ),
                )
              : Text(widget.inDialog ? 'Verify & replace' : 'Verify & save'),
        ),
      ),
      if (!widget.inDialog) ...[
        const SizedBox(height: 15),
        const Text(
          'Your key stays on this device and is used only to request fresh sentence pairs from Gemini.',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Color(0xFF718078),
            fontSize: 12,
            height: 1.45,
          ),
        ),
      ],
    ],
  );
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({
    required this.title,
    required this.child,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: const Color(0xFF141E1B),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: const Color(0xFF25332D)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            color: Color(0xFFB9F36A),
            letterSpacing: 1.2,
            fontWeight: FontWeight.w800,
            fontSize: 11,
          ),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 5),
          Text(
            subtitle!,
            style: const TextStyle(color: Color(0xFF87968E), fontSize: 12),
          ),
        ],
        const SizedBox(height: 13),
        child,
      ],
    ),
  );
}

class _LanguageDropdown extends StatelessWidget {
  const _LanguageDropdown({
    required this.label,
    required this.value,
    required this.options,
    required this.enabled,
    required this.onChanged,
  });

  final String label;
  final String value;
  final List<RideLanguage> options;
  final bool enabled;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 6),
        child: Text(
          label,
          style: const TextStyle(
            color: Color(0xFF87968E),
            fontSize: 10,
            letterSpacing: 1,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      DropdownButtonFormField<String>(
        value: value,
        isExpanded: true,
        onChanged: enabled
            ? (code) {
                if (code != null) onChanged(code);
              }
            : null,
        decoration: const InputDecoration(
          contentPadding: EdgeInsets.only(
            left: 12,
            right: 6,
            top: 4,
            bottom: 4,
          ),
        ),
        icon: const Icon(Icons.expand_more_rounded, size: 20),
        items: options
            .map(
              (language) => DropdownMenuItem(
                value: language.code,
                child: Text(
                  language.name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            )
            .toList(),
      ),
    ],
  );
}

class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({
    required this.values,
    required this.selected,
    this.enabled = true,
    required this.onSelected,
  });

  final List<String> values;
  final String selected;
  final bool enabled;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: values
        .map(
          (value) => ChoiceChip(
            label: Text(value),
            selected: value == selected,
            showCheckmark: false,
            onSelected: enabled ? (_) => onSelected(value) : null,
            labelStyle: TextStyle(
              color: value == selected
                  ? const Color(0xFF162014)
                  : const Color(0xFFD4DDD8),
              fontWeight: FontWeight.w700,
              fontSize: 13,
            ),
            selectedColor: const Color(0xFFB9F36A),
            backgroundColor: const Color(0xFF1A2622),
            side: BorderSide(
              color: value == selected
                  ? const Color(0xFFB9F36A)
                  : const Color(0xFF32433A),
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        )
        .toList(),
  );
}

class _RideStatus extends StatelessWidget {
  const _RideStatus({
    required this.status,
    required this.active,
    required this.saving,
  });

  final String status;
  final bool active;
  final bool saving;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 14),
    decoration: BoxDecoration(
      color: const Color(0xFF121A17),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: const Color(0xFF25332D)),
    ),
    child: Row(
      children: [
        Icon(
          active ? Icons.graphic_eq_rounded : Icons.headphones_rounded,
          color: const Color(0xFFB9F36A),
          size: 20,
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Text(
            status,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13, height: 1.35),
          ),
        ),
        if (saving)
          const Padding(
            padding: EdgeInsets.only(left: 8),
            child: SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
      ],
    ),
  );
}

class _VoiceWarning extends StatelessWidget {
  const _VoiceWarning({required this.message, required this.onOpenSettings});

  final String message;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: const Color(0xFF392B16),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: const Color(0xFF755728)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(
          Icons.record_voice_over_rounded,
          color: Color(0xFFFFD27A),
          size: 20,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(message, style: const TextStyle(height: 1.4, fontSize: 13)),
              TextButton(
                onPressed: onOpenSettings,
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFFFFD27A),
                  padding: const EdgeInsets.only(top: 8),
                ),
                child: const Text('Open Google TTS settings'),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _ErrorPanel extends StatelessWidget {
  const _ErrorPanel({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(28),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.error_outline, color: Color(0xFFFF8B80)),
        const SizedBox(height: 12),
        Text(message, textAlign: TextAlign.center),
        const SizedBox(height: 14),
        FilledButton(onPressed: onRetry, child: const Text('Retry')),
      ],
    ),
  );
}

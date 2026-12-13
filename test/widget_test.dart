import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ridelingo/ride_settings.dart';
import 'package:ridelingo/main.dart';
import 'package:ridelingo/sentence_library.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemorySentenceLibrary implements SentenceLibrary {
  final Map<String, List<SentencePair>> _banks = {};

  String _key(RideSettings settings) =>
      '${settings.sourceCode}:${settings.targetCode}:${settings.level}';

  @override
  Future<void> open() async {}

  @override
  Future<int> countFor(RideSettings settings) async =>
      _banks[_key(settings)]?.length ?? 0;

  @override
  Future<List<SentencePair>> readFor(RideSettings settings) async =>
      List<SentencePair>.of(_banks[_key(settings)] ?? const []);

  @override
  Future<List<String>> recentSourcesFor(
    RideSettings settings, {
    int limit = 20,
  }) async => (_banks[_key(settings)] ?? const [])
      .take(limit)
      .map((pair) => pair.source)
      .toList();

  @override
  Future<int> insertBatch(
    RideSettings settings,
    List<SentencePair> pairs,
  ) async {
    final bank = _banks.putIfAbsent(_key(settings), () => []);
    var inserted = 0;
    for (final pair in pairs) {
      if (bank.every((existing) => existing.source != pair.source)) {
        bank.add(pair);
        inserted++;
      }
    }
    return inserted;
  }

  @override
  Future<int> clearFor(RideSettings settings) async {
    final removed = _banks.remove(_key(settings))?.length ?? 0;
    return removed;
  }

  @override
  Future<void> close() async {}
}

void main() {
  testWidgets('first launch asks for a Gemini API key', (tester) async {
    SharedPreferences.setMockInitialValues({});

    await tester.pumpWidget(
      RideLingoApp(sentenceLibrary: _MemorySentenceLibrary()),
    );
    await tester.pumpAndSettle();

    expect(find.text('Make every ride\ncount.'), findsOneWidget);
    expect(find.text('Verify & save'), findsOneWidget);
    expect(find.textContaining('No microphone'), findsNothing);
  });

  testWidgets('saved API key opens the ride configuration', (tester) async {
    SharedPreferences.setMockInitialValues({'gemini_api_key': 'saved-key'});
    final library = _MemorySentenceLibrary();
    await library.insertBatch(const RideSettings(), const [
      SentencePair(source: 'Good morning', target: 'Guten Morgen'),
      SentencePair(
        source: 'Where is the station?',
        target: 'Wo ist der Bahnhof?',
      ),
    ]);

    await tester.pumpWidget(RideLingoApp(sentenceLibrary: library));
    await tester.pumpAndSettle();

    expect(find.text('A little language.\nA lot of road.'), findsOneWidget);
    expect(find.text('LANGUAGE PAIR'), findsOneWidget);
    expect(find.text('2 sentence pairs saved'), findsOneWidget);
    expect(find.text('Load 50 pairs'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Start ride'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Start ride'), findsOneWidget);
  });
}

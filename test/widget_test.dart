import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ridelingo/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('first launch asks for a Gemini API key', (tester) async {
    SharedPreferences.setMockInitialValues({});

    await tester.pumpWidget(const RideLingoApp());
    await tester.pumpAndSettle();

    expect(find.text('Make every ride\ncount.'), findsOneWidget);
    expect(find.text('Verify & save'), findsOneWidget);
    expect(find.textContaining('No microphone'), findsNothing);
  });

  testWidgets('saved API key opens the ride configuration', (tester) async {
    SharedPreferences.setMockInitialValues({'gemini_api_key': 'saved-key'});

    await tester.pumpWidget(const RideLingoApp());
    await tester.pumpAndSettle();

    expect(find.text('A little language.\nA lot of road.'), findsOneWidget);
    expect(find.text('LANGUAGE PAIR'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Start ride'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Start ride'), findsOneWidget);
  });
}

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:ridelingo/gemini_service.dart';
import 'package:ridelingo/ride_settings.dart';

class _ResponseClient extends http.BaseClient {
  _ResponseClient(this.response);

  final http.Response response;
  http.Request? request;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    this.request = request as http.Request;
    return http.StreamedResponse(
      Stream.value(utf8.encode(response.body)),
      response.statusCode,
      headers: response.headers,
    );
  }
}

void main() {
  test('parses a structured 50-pair Gemini response', () async {
    final pairs = List.generate(
      50,
      (index) => {'source': 'Source $index', 'target': 'Target $index'},
    );
    final client = _ResponseClient(http.Response(
      jsonEncode({
        'candidates': [
          {
            'content': {
              'parts': [
                {'text': jsonEncode({'pairs': pairs})}
              ]
            }
          }
        ]
      }),
      200,
    ));
    final service = GeminiService(client: client);

    final result = await service.generateBatch(
      key: 'test-key',
      settings: const RideSettings(),
      recentSources: ['recent sentence'],
    );

    expect(result, hasLength(50));
    expect(result.first.source, 'Source 0');
    expect(result.last.target, 'Target 49');
    expect(client.request!.url.path, contains('gemini-3.8-flash'));
    expect(client.request!.body, contains('recent sentence'));
    expect(client.request!.body, contains('exactly 50'));
    final requestBody = jsonDecode(client.request!.body) as Map<String, dynamic>;
    final generationConfig =
        requestBody['generationConfig'] as Map<String, dynamic>;
    expect(generationConfig['maxOutputTokens'], 8192);
    service.close();
  });

  test('rejects batches that do not contain exactly 50 pairs', () async {
    final client = _ResponseClient(http.Response(
      jsonEncode({
        'candidates': [
          {
            'content': {
              'parts': [
                {
                  'text': jsonEncode({
                    'pairs': [
                      {'source': 'Hello', 'target': 'Hallo'}
                    ]
                  })
                }
              ]
            }
          }
        ]
      }),
      200,
    ));
    final service = GeminiService(client: client);

    await expectLater(
      service.generateBatch(
        key: 'test-key',
        settings: const RideSettings(),
        recentSources: const [],
      ),
      throwsA(isA<GeminiException>()),
    );
    service.close();
  });

  test('explains when Gemini rejects an API key', () async {
    final client = _ResponseClient(http.Response(
      jsonEncode({
        'error': {'message': 'API key not valid. Please pass a valid API key.'}
      }),
      400,
    ));
    final service = GeminiService(client: client);

    await expectLater(
      service.verifyKey('invalid-key'),
      throwsA(
        isA<GeminiException>().having(
          (error) => error.message,
          'message',
          contains('API key was rejected'),
        ),
      ),
    );
    service.close();
  });
}

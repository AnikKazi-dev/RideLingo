import 'dart:convert';

import 'package:http/http.dart' as http;

import 'ride_settings.dart';

class GeminiException implements Exception {
  const GeminiException(this.message);

  final String message;

  @override
  String toString() => message;
}

class GeminiService {
  GeminiService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  static const _models = ['gemini-3.8-flash', 'gemini-3.5-flash-lite'];

  Future<void> verifyKey(String key) async {
    final response = await _request(
      key: key,
      prompt: 'Reply with the single word OK.',
      jsonResponse: false,
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw GeminiException(_errorMessage(response));
    }
  }

  Future<List<SentencePair>> generateBatch({
    required String key,
    required RideSettings settings,
    required List<String> recentSources,
  }) async {
    final recent = recentSources.isEmpty
        ? 'No sentences have been used yet.'
        : recentSources.map((sentence) => '- $sentence').join('\n');
    final prompt = '''
Create exactly 50 fresh, natural, spoken-style translation flashcards.
Source language: ${settings.source.name} (${settings.source.code}).
Target language: ${settings.target.name} (${settings.target.code}).
CEFR difficulty: ${settings.level}.
Difficulty guidance: ${_difficultyGuidance(settings.level)}
Avoid these recently used source sentences; do not repeat or closely paraphrase them:
$recent
Return only JSON with a top-level "pairs" array containing exactly 50 objects.
Each object must contain a "source" string and a "target" string. Do not stop
early, omit pairs, or add fields to the objects.
Use translations that sound natural when spoken aloud. Do not include transliteration,
pronunciation guides, markdown, explanations, or extra fields.
''';

    final response = await _request(
      key: key,
      prompt: prompt,
      jsonResponse: true,
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw GeminiException(_errorMessage(response));
    }

    try {
      final body = jsonDecode(response.body);
      if (body is! Map<String, dynamic>) {
        throw const FormatException('Gemini response must be an object.');
      }
      final candidates = body['candidates'];
      if (candidates is! List || candidates.isEmpty) {
        throw const FormatException('Gemini response did not contain candidates.');
      }
      final candidate = candidates.first;
      if (candidate is! Map || candidate['content'] is! Map) {
        throw const FormatException('Gemini response did not contain content.');
      }
      final content = candidate['content'] as Map;
      final parts = content['parts'];
      if (parts is! List) {
        throw const FormatException('Gemini response did not contain text parts.');
      }
      final text = parts
          .whereType<Map>()
          .map((part) => part['text'])
          .whereType<String>()
          .join()
          .trim();
      if (text.isEmpty) {
        throw const FormatException('Gemini response contained no sentence data.');
      }
      final decoded = jsonDecode(_withoutMarkdown(text));
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Gemini sentence data must be an object.');
      }
      final rawPairs = decoded['pairs'];
      if (rawPairs is! List) {
        throw const FormatException('Gemini response did not contain a pairs list.');
      }
      final pairs = rawPairs.map((item) {
        if (item is! Map) {
          throw const FormatException('Gemini returned an invalid sentence pair.');
        }
        final pair = item;
        final rawSource = pair['source'];
        final rawTarget = pair['target'];
        if (rawSource is! String || rawTarget is! String) {
          throw const FormatException('Gemini returned an invalid sentence pair.');
        }
        final source = rawSource.trim();
        final target = rawTarget.trim();
        if (source.isEmpty || target.isEmpty) {
          throw const FormatException('Gemini returned an empty sentence.');
        }
        return SentencePair(source: source, target: target);
      }).toList(growable: false);
      if (pairs.length != 50) {
        throw const FormatException('Gemini did not return exactly 50 pairs.');
      }
      return pairs;
    } on FormatException catch (error) {
      throw GeminiException('Could not read the generated sentence batch: $error');
    }
  }

  Future<http.Response> _request({
    required String key,
    required String prompt,
    required bool jsonResponse,
  }) async {
    Object? lastError;
    for (final model in _models) {
      try {
        final uri = Uri.https(
          'generativelanguage.googleapis.com',
          '/v1beta/models/$model:generateContent',
          {'key': key},
        );
        final generationConfig = <String, Object>{
          'temperature': 0.9,
          if (jsonResponse) ...{
            'responseMimeType': 'application/json',
            'maxOutputTokens': 8192,
          },
        };
        final response = await _client
            .post(
              uri,
              headers: const {'content-type': 'application/json'},
              body: jsonEncode({
                'contents': [
                  {
                    'parts': [
                      {'text': prompt}
                    ]
                  }
                ],
                'generationConfig': generationConfig,
              }),
            )
            .timeout(Duration(seconds: jsonResponse ? 90 : 30));
        if (response.statusCode == 404 || response.statusCode == 400) {
          lastError = GeminiException(_errorMessage(response));
          continue;
        }
        return response;
      } on http.ClientException catch (error) {
        lastError = error;
      } on Exception catch (error) {
        lastError = error;
      }
    }
    throw GeminiException(
      lastError is GeminiException
          ? lastError.message
          : 'Could not reach Gemini. Check your internet connection and try again.',
    );
  }

  String _errorMessage(http.Response response) {
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final error = body['error'] as Map<String, dynamic>?;
      final message = error?['message'] as String?;
      if (message != null && message.isNotEmpty) {
        final lowerMessage = message.toLowerCase();
        if (response.statusCode == 401 ||
            response.statusCode == 403 ||
            lowerMessage.contains('api key') ||
            lowerMessage.contains('api_key_invalid')) {
          return 'That API key was rejected. Check the key and try again.';
        }
        return 'Gemini error (${response.statusCode}): $message';
      }
    } on FormatException {
      // Use the status-based message below when the response is not JSON.
    } on TypeError {
      // Use the status-based message below when the response has another shape.
    }
    if (response.statusCode == 401 || response.statusCode == 403) {
      return 'That API key was rejected. Check the key and try again.';
    }
    return 'Gemini request failed (${response.statusCode}). Please try again.';
  }

  String _difficultyGuidance(String level) {
    switch (level) {
      case 'A1-A2':
        return 'Short everyday sentences with common words and simple grammar.';
      case 'B1-B2':
        return 'Compound sentences, connectors, past tenses, and conditionals.';
      case 'C1-C2':
        return 'Complex subordinate clauses, nuanced idioms, and abstract phrasing.';
      default:
        return 'Natural sentences suitable for language learners.';
    }
  }

  String _withoutMarkdown(String text) {
    final fenced = RegExp(r'^```(?:json)?\s*([\s\S]*?)\s*```$');
    return fenced.firstMatch(text)?.group(1) ?? text;
  }

  void close() => _client.close();
}

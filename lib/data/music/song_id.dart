// Harbor-inspired audio Song ID via Gemini Flash (mirrors src-tauri/src/song_id_gemini.rs).
// Reuses VyseTV's existing Gemini API key stored in AiTranslationSettings — no duplicate secrets.
// Only runs on explicit user action with a supplied audio clip (never passive mic recording).

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../models/translation/translation_models.dart';
import '../translation/translation_settings.dart';

@immutable
class SongIdResult {
  const SongIdResult({
    required this.title,
    required this.artist,
    this.album = '',
    this.confidence = '',
    this.modelUsed = '',
  });

  final String title;
  final String artist;
  final String album;
  final String confidence;
  final String modelUsed;

  String get display => artist.isEmpty ? title : '$artist — $title';
}

abstract final class SongIdService {
  static const fallbackModels = [
    'gemini-2.5-flash',
    'gemini-2.0-flash',
  ];

  /// Parses JSON text returned by Gemini (strips optional Markdown code fences).
  @visibleForTesting
  static SongIdResult? parseResponseText(String raw, {String modelUsed = ''}) {
    var clean = raw.trim();
    clean = clean.replaceFirst(RegExp(r'^```(?:json)?\s*', caseSensitive: false), '');
    clean = clean.replaceFirst(RegExp(r'\s*```$'), '').trim();
    try {
      final decoded = json.decode(clean);
      if (decoded is! Map) return null;
      final title = '${decoded['title'] ?? ''}'.trim();
      final artist = '${decoded['artist'] ?? ''}'.trim();
      if (title.isEmpty) return null;
      return SongIdResult(
        title: title,
        artist: artist,
        album: '${decoded['album'] ?? ''}'.trim(),
        confidence: '${decoded['confidence'] ?? ''}'.trim(),
        modelUsed: modelUsed,
      );
    } catch (_) {
      return null;
    }
  }

  /// Sends [audioBytes] (e.g. a short 5–12s MP3/AAC/OGG clip) to Gemini Flash to identify the song.
  /// Returns `null` when no Gemini API key is configured or no match could be identified.
  static Future<SongIdResult?> identifyAudio({
    required Uint8List audioBytes,
    String mimeType = 'audio/mpeg',
    http.Client? client,
  }) async {
    await AiTranslationSettings.reloadIfNeeded();
    final apiKey = AiTranslationSettings.apiKeyFor(TranslationProvider.gemini).trim();
    if (apiKey.isEmpty || audioBytes.isEmpty) return null;

    final httpClient = client ?? http.Client();
    final shouldClose = client == null;
    try {
      final b64 = base64.encode(audioBytes);
      final body = json.encode({
        'contents': [
          {
            'parts': [
              {
                'text': 'Identify the song in this audio clip. Return ONLY JSON with keys '
                    'title, artist, album, confidence ("high"|"medium"|"low"). '
                    'If unrecognizable, return {"title":"","artist":""}.',
              },
              {
                'inline_data': {'mime_type': mimeType, 'data': b64},
              },
            ],
          },
        ],
      });

      for (final model in fallbackModels) {
        final uri = Uri.parse(
          'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=$apiKey',
        );
        try {
          final resp = await httpClient
              .post(uri, headers: const {'Content-Type': 'application/json'}, body: body)
              .timeout(const Duration(seconds: 20));
          if (resp.statusCode != 200) continue;
          final root = json.decode(resp.body);
          if (root is! Map) continue;
          final candidates = root['candidates'];
          if (candidates is! List || candidates.isEmpty) continue;
          final content = (candidates.first as Map)['content'] as Map?;
          final parts = content?['parts'] as List?;
          if (parts == null || parts.isEmpty) continue;
          final text = '${(parts.first as Map)['text'] ?? ''}';
          final parsed = parseResponseText(text, modelUsed: model);
          if (parsed != null) return parsed;
        } catch (_) {}
      }
      return null;
    } finally {
      if (shouldClose) httpClient.close();
    }
  }
}

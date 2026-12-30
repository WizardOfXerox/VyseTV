// Harbor Phase 6 compatibility corpus checker (inspired by android-extension-compat/spec/repos.txt).
// Probes public CloudStream/extension repo indexes and reports HTTP reachability + JSON validity.
// Run manually: dart run tool/compat_corpus_check.dart

import 'dart:convert';
import 'dart:io';

const List<String> _defaultRepos = [
  'https://raw.githubusercontent.com/recloudstream/extensions/master/repo.json',
  'https://raw.githubusercontent.com/phisher98/cloudstream-extensions-phisher/master/repo.json',
  'https://raw.githubusercontent.com/hexated/cloudstream-extensions-hexated/master/repo.json',
];

Future<void> main(List<String> args) async {
  final targets = args.isNotEmpty ? args : _defaultRepos;
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  var failures = 0;

  for (final url in targets) {
    try {
      final req = await client.getUrl(Uri.parse(url));
      final resp = await req.close().timeout(const Duration(seconds: 12));
      final body = await resp.transform(utf8.decoder).join();
      if (resp.statusCode != 200) {
        stdout.writeln('FAIL  [${resp.statusCode}] $url');
        failures++;
        continue;
      }
      final parsed = json.decode(body);
      final pluginLists = (parsed is Map && parsed['pluginLists'] is List)
          ? (parsed['pluginLists'] as List).length
          : 0;
      stdout.writeln('OK    [${resp.statusCode}] pluginLists=$pluginLists $url');
    } catch (e) {
      stdout.writeln('ERROR $url -> $e');
      failures++;
    }
  }
  client.close(force: true);
  if (failures > 0) exitCode = 1;
}

// Which source is asked when, and what a link's check reads.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/stream_resolution_service.dart';

const _request = ResolveRequest(videoId: 'song');

LegResult _link(String name) => LegResult(url: 'https://$name/x', source: name);

void main() {
  late List<String> asked;

  setUp(() => asked = []);

  StreamSource source(
    String name, {
    Duration after = Duration.zero,
    bool lastResort = false,
    bool trusted = false,
    Future<LegResult?> Function()? answer,
  }) =>
      StreamSource(name, (_) {
        asked.add(name);
        return answer == null ? Future.value(_link(name)) : answer();
      }, after: after, lastResort: lastResort, trusted: trusted);

  StreamResolutionService service(List<StreamSource> sources,
          {UrlValidator? validate}) =>
      StreamResolutionService(
          sources: sources, validate: validate ?? (_, __) async => true);

  test('a quick first answer leaves the others unasked', () async {
    final s = service([
      source('vision'),
      source('vr', after: const Duration(milliseconds: 50)),
    ]);

    await s.resolve(_request);
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(asked, ['vision']);
  });

  test('a silent first source is hedged after a moment', () async {
    final silent = Completer<LegResult?>();
    final s = service([
      source('vision', answer: () => silent.future),
      source('vr', after: const Duration(milliseconds: 30)),
      source('saavn', after: const Duration(seconds: 30)),
    ]);

    final got = await s.resolve(_request).timeout(const Duration(seconds: 2));

    expect(got!.source, 'vr');
    expect(asked, ['vision', 'vr']);
  });

  test('a failed source does not make the next one wait out its delay',
      () async {
    final s = service([
      source('vision', answer: () async => null),
      source('vr', after: const Duration(seconds: 30), answer: () async => null),
      source('saavn', after: const Duration(seconds: 60)),
    ]);

    final got = await s.resolve(_request).timeout(const Duration(seconds: 2));

    expect(got!.source, 'saavn');
    expect(asked, ['vision', 'vr', 'saavn']);
  });

  test('the last resort is asked only when everything else has failed',
      () async {
    final slow = Completer<LegResult?>();
    final s = service([
      source('vision', answer: () async => null),
      source('vr',
          after: const Duration(milliseconds: 20), answer: () => slow.future),
      source('token', lastResort: true),
    ]);

    final got = s.resolve(_request);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(asked, ['vision', 'vr'], reason: 'vr has not answered yet');

    slow.complete(null);
    expect((await got)!.source, 'token');
  });

  test('a verdict on the song counts against no source', () async {
    var gone = true;
    final s = service([
      source('vision',
          answer: () async => gone
              ? throw const ResolveFailure('vision',
                  reason: 'ERROR', aboutTheSong: true)
              : _link('vision')),
      source('b', lastResort: true, answer: () async => null),
    ]);
    for (var i = 0; i < 5; i++) {
      await s.resolve(ResolveRequest(videoId: 'gone$i'));
    }
    gone = false;
    asked.clear();

    expect((await s.resolve(_request))!.source, 'vision');
    expect(asked, ['vision'], reason: 'it is not treated as broken');
  });

  test('a trusted link is handed over before its check, and waited for by '
      'whoever cannot use it unchecked', () async {
    final check = Completer<bool>();
    final s = service(
      [source('vision', trusted: true), source('vr', lastResort: true)],
      validate: (url, _) =>
          url.contains('vision') ? check.future : Future.value(true),
    );

    final played = await s.resolve(_request, checkBeside: true);
    expect(played!.source, 'vision');

    ResolvedStream? checked;
    unawaited(s.resolve(_request).then((r) => checked = r));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(checked, isNull, reason: 'the check has not answered');

    check.complete(false);
    expect(await played.confirmed, isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(checked!.source, 'vr');
  });

  test('a link that fails its check is dropped and its source skipped for that '
      'song', () async {
    final s = service(
      [
        source('vision', trusted: true),
        source('vr', after: const Duration(seconds: 30)),
      ],
      validate: (url, _) async => !url.contains('vision'),
    );

    final first = await s.resolve(_request, checkBeside: true);
    expect(await first!.confirmed, isFalse);
    expect(s.cachedUrlFor('song'), isNull);

    asked.clear();
    final second = await s
        .resolve(_request, checkBeside: true)
        .timeout(const Duration(seconds: 2));
    expect(second!.source, 'vr');
    expect(asked, ['vr']);

    s.forget('song');
    asked.clear();
    await s.resolve(_request, checkBeside: true);
    expect(asked, ['vision'], reason: 'tried afresh');
  });

  group('the check reads past the first MiB', () {
    test('a long song: a few KB from 1 MiB on', () {
      expect(
          StreamResolutionService.checkedRange('https://h/a?clen=4000000'),
          (1048576, 1052671));
      expect(StreamResolutionService.checkedRange('https://h/a'),
          (1048576, 1052671));
    });

    test('a short song: its end', () {
      expect(StreamResolutionService.checkedRange('https://h/a?clen=600000'),
          (595904, 599999));
      expect(StreamResolutionService.checkedRange('https://h/a?clen=100'),
          (0, 99));
    });

    /// A host that serves the start of a file and refuses the rest.
    Future<HttpServer> host(int total, {int refusedFrom = 1 << 62}) async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        final range = RegExp(r'bytes=(\d+)-(\d+)')
            .firstMatch(request.headers.value('range')!)!;
        final from = int.parse(range.group(1)!);
        if (from >= refusedFrom) {
          request.response.statusCode = 403;
        } else if (from >= total) {
          request.response.statusCode = 416;
        } else {
          request.response.statusCode = 206;
          request.response.add(List.filled(16, 0));
        }
        await request.response.close();
      });
      return server;
    }

    Future<ResolvedStream?> resolveAt(String url) => StreamResolutionService(
            legs: [(_) async => LegResult(url: url, source: 'x')])
        .resolve(_request);

    test('a link refused beyond the first MiB is not accepted', () async {
      final server = await host(4000000, refusedFrom: 1 << 20);

      expect(
          await resolveAt('http://127.0.0.1:${server.port}/a?clen=4000000'),
          isNull);
    });

    test('a short file of unknown length is not refused for being short',
        () async {
      final server = await host(5000);

      expect(await resolveAt('http://127.0.0.1:${server.port}/a'), isNotNull);
    });
  });
}

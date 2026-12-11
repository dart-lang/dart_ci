// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';

import 'package:current_results/src/buildbucket.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  group('BuildbucketClient.resolveLogUrl', () {
    test('resolves URL for build with randomized LogDog prefix nonce', () async {
      final mockClient = MockClient((request) async {
        expect(request.method, 'POST');
        expect(
          request.url.toString(),
          'https://cr-buildbucket.appspot.com/prpc/buildbucket.v2.Builds/GetBuild',
        );
        expect(request.headers['Content-Type'], startsWith('application/json'));
        expect(request.headers['Accept'], 'application/json');
        expect(jsonDecode(request.body), {
          'id': '8662726432916656897',
          'mask': {'fields': 'infra.logdog'},
        });
        return http.Response(
          ")]}'\n"
          '{"infra":{"logdog":{"hostname":"logs.chromium.org","project":"dart",'
          '"prefix":"buildbucket/cr-buildbucket/8662726432916656897/'
          '95257f963bfcc04c3acd6985cdd85eaa"}}}',
          200,
        );
      });

      final client = BuildbucketClient(client: mockClient);
      final url = await client.resolveLogUrl(
        8662726432916656897,
        'u/test_results/new_test_failures__logs_',
      );
      expect(
        url.toString(),
        'https://logs.chromium.org/logs/dart/buildbucket/cr-buildbucket/'
        '8662726432916656897/95257f963bfcc04c3acd6985cdd85eaa/+/'
        'u/test_results/new_test_failures__logs_',
      );
    });

    test('resolves URL for older build without nonce', () async {
      final mockClient = MockClient((_) async {
        return http.Response(
          ")]}'\n"
          '{"infra":{"logdog":{"hostname":"logs.chromium.org","project":"dart",'
          '"prefix":"buildbucket/cr-buildbucket/8663342308096466401"}}}',
          200,
        );
      });

      final client = BuildbucketClient(client: mockClient);
      final url = await client.resolveLogUrl(
        8663342308096466401,
        'u/find_ignored_flaky_test_failure_logs/raw_io.output_text',
      );
      expect(
        url.toString(),
        'https://logs.chromium.org/logs/dart/buildbucket/cr-buildbucket/'
        '8663342308096466401/+/'
        'u/find_ignored_flaky_test_failure_logs/raw_io.output_text',
      );
    });

    test('returns null on 404 or 403', () async {
      for (final statusCode in [404, 403]) {
        final mockClient = MockClient(
          (_) async => http.Response('not found', statusCode),
        );
        final client = BuildbucketClient(client: mockClient);
        final url = await client.resolveLogUrl(
          12345,
          'u/test_results/new_test_failures__logs_',
        );
        expect(url, isNull);
      }
    });

    test('returns null when prefix is missing (e.g. SCHEDULED build)', () async {
      final mockClient = MockClient((_) async {
        return http.Response(
          ")]}'\n"
          '{"infra":{"logdog":{"hostname":"logs.chromium.org","project":"dart"}}}',
          200,
        );
      });
      final client = BuildbucketClient(client: mockClient);
      expect(
        await client.resolveLogUrl(
          8662726432916656897,
          'u/test_results/new_test_failures__logs_',
        ),
        isNull,
      );
    });

    test('returns null for unexpected host or non-dart project', () async {
      final wrongProject = BuildbucketClient(
        client: MockClient((_) async {
          return http.Response(
            ")]}'\n"
            '{"infra":{"logdog":{"hostname":"logs.chromium.org",'
            '"project":"chromium","prefix":"buildbucket/cr-buildbucket/123"}}}',
            200,
          );
        }),
      );
      expect(
        await wrongProject.resolveLogUrl(
          123,
          'u/test_results/new_test_failures__logs_',
        ),
        isNull,
      );

      final wrongHost = BuildbucketClient(
        client: MockClient((_) async {
          return http.Response(
            ")]}'\n"
            '{"infra":{"logdog":{"hostname":"evil.example.com",'
            '"project":"dart","prefix":"buildbucket/cr-buildbucket/123"}}}',
            200,
          );
        }),
      );
      expect(
        await wrongHost.resolveLogUrl(
          123,
          'u/test_results/new_test_failures__logs_',
        ),
        isNull,
      );
    });

    test(
      'throws ArgumentError for non-positive ID or invalid logPath',
      () async {
        final client = BuildbucketClient(
          client: MockClient(
            (_) async => throw StateError('should not call HTTP'),
          ),
        );
        for (final id in [0, -1]) {
          expect(
            () => client.resolveLogUrl(
              id,
              'u/test_results/new_test_failures__logs_',
            ),
            throwsArgumentError,
          );
        }
        for (final path in [
          '',
          '/u/stdout',
          'u/stdout/',
          'u//stdout',
          'u/../secret',
          'u/bad\$path',
        ]) {
          expect(
            () => client.resolveLogUrl(8662726432916656897, path),
            throwsArgumentError,
            reason: 'Expected "$path" to be rejected',
          );
        }
      },
    );

    test(
      'throws on server error, invalid pRPC header, or bad prefix',
      () async {
        final serverError = BuildbucketClient(
          client: MockClient((_) async => http.Response('boom', 500)),
        );
        expect(
          () => serverError.resolveLogUrl(
            123,
            'u/test_results/new_test_failures__logs_',
          ),
          throwsException,
        );

        final badPrpc = BuildbucketClient(
          client: MockClient((_) async => http.Response('{"infra":{}}', 200)),
        );
        expect(
          () => badPrpc.resolveLogUrl(
            123,
            'u/test_results/new_test_failures__logs_',
          ),
          throwsException,
        );

        final badPrefix = BuildbucketClient(
          client: MockClient((_) async {
            return http.Response(
              ")]}'\n"
              '{"infra":{"logdog":{"hostname":"logs.chromium.org",'
              '"project":"dart","prefix":"buildbucket/../evil"}}}',
              200,
            );
          }),
        );
        expect(
          () => badPrefix.resolveLogUrl(
            123,
            'u/test_results/new_test_failures__logs_',
          ),
          throwsException,
        );
      },
    );
  });
}

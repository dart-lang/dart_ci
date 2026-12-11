// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

const _buildbucketPrpcPrefix = ")]}'";
const _allowedLogdogHost = 'logs.chromium.org';
const _allowedLogdogProject = 'dart';

final _logdogPathRegExp = RegExp(
  r'^[a-zA-Z0-9][a-zA-Z0-9:._-]*(?:/[a-zA-Z0-9][a-zA-Z0-9:._-]*)*$',
);

/// Client for resolving Buildbucket build LogDog URLs via the Buildbucket v2
/// pRPC API.
class BuildbucketClient {
  static final _getBuildUri = Uri.https(
    'cr-buildbucket.appspot.com',
    '/prpc/buildbucket.v2.Builds/GetBuild',
  );

  final http.Client _client;

  BuildbucketClient({http.Client? client}) : _client = client ?? http.Client();

  /// Resolves the LogDog viewer URL for [logPath] in Buildbucket build
  /// [buildbucketId].
  ///
  /// Preconditions:
  /// - [buildbucketId] must be positive.
  /// - [logPath] must be a valid slash-separated LogDog stream path (matching
  ///   `_logdogPathRegExp`).
  ///
  /// Returns `null` if the build or its LogDog prefix cannot be found (for
  /// example, if the build does not exist, has expired, has not started yet,
  /// or does not belong to the `dart` project).
  ///
  /// Throws an [ArgumentError] if preconditions are violated, or an
  /// [Exception] if Buildbucket returns an unexpected error.
  Future<Uri?> resolveLogUrl(int buildbucketId, String logPath) async {
    if (buildbucketId <= 0) {
      throw ArgumentError.value(
        buildbucketId,
        'buildbucketId',
        'must be positive',
      );
    }
    if (!_logdogPathRegExp.hasMatch(logPath)) {
      throw ArgumentError.value(
        logPath,
        'logPath',
        'contains illegal characters',
      );
    }

    final response = await _client
        .post(
          _getBuildUri,
          headers: const {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
          },
          body: jsonEncode({
            'id': '$buildbucketId',
            'mask': {'fields': 'infra.logdog'},
          }),
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode == HttpStatus.notFound ||
        response.statusCode == HttpStatus.forbidden) {
      return null;
    }
    if (response.statusCode != HttpStatus.ok) {
      throw Exception(
        'Buildbucket GetBuild failed with status ${response.statusCode}: '
        '${response.body}',
      );
    }

    final body = response.body;
    if (!body.startsWith(_buildbucketPrpcPrefix)) {
      throw Exception(
        'Got invalid pRPC response from Buildbucket for build $buildbucketId',
      );
    }
    if (jsonDecode(body.substring(_buildbucketPrpcPrefix.length)) case {
      'infra': {
        'logdog': {
          'hostname': _allowedLogdogHost,
          'project': _allowedLogdogProject,
          'prefix': final String prefix,
        },
      },
    } when prefix.isNotEmpty) {
      if (!_logdogPathRegExp.hasMatch(prefix)) {
        throw Exception(
          'Got invalid LogDog prefix "$prefix" for build $buildbucketId',
        );
      }
      return Uri.https(
        _allowedLogdogHost,
        '/logs/$_allowedLogdogProject/$prefix/+/$logPath',
      );
    }
    return null;
  }

  void close() => _client.close();
}

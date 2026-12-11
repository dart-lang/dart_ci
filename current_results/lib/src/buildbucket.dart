// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';
import 'dart:io';

import 'package:current_results/src/bucket.dart' show UserVisibleFailure;
import 'package:http/http.dart' as http;

const _buildbucketPrpcPrefix = ")]}'";
const _allowedLogdogHost = 'logs.chromium.org';
const _allowedLogdogProject = 'dart';

final _digitsRegExp = RegExp(r'^\d+$');
final _logdogSegmentRegExp = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9:._-]*$');

/// Validates [buildbucketId] and [logPath] for a Buildbucket LogDog redirect
/// request.
///
/// Preconditions:
/// - [buildbucketId] must be a non-empty string of digits.
/// - [logPath] must be a non-empty slash-separated LogDog stream path where
///   each segment starts with an alphanumeric character and contains only
///   alphanumeric characters, colons, dots, underscores, or dashes.
///
/// Throws [UserVisibleFailure] if either parameter is invalid.
void validateBuildbucketLogRequest({
  required String buildbucketId,
  required String logPath,
}) {
  if (!_digitsRegExp.hasMatch(buildbucketId)) {
    throw UserVisibleFailure(
      'Buildbucket ID $buildbucketId is not a valid number',
    );
  }
  if (logPath.isEmpty || logPath.startsWith('/') || logPath.endsWith('/')) {
    throw UserVisibleFailure('Invalid log path: $logPath');
  }
  for (final segment in logPath.split('/')) {
    if (!_logdogSegmentRegExp.hasMatch(segment)) {
      throw UserVisibleFailure('Log path $logPath contains illegal characters');
    }
  }
}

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
  /// Returns `null` if the build or its LogDog prefix cannot be found (for
  /// example, if the build does not exist, has expired, has not started yet,
  /// or does not belong to the `dart` project).
  ///
  /// Throws [UserVisibleFailure] if [buildbucketId] or [logPath] fail
  /// validation, or an [Exception] if Buildbucket returns an unexpected error.
  Future<Uri?> resolveLogUrl(String buildbucketId, String logPath) async {
    validateBuildbucketLogRequest(
      buildbucketId: buildbucketId,
      logPath: logPath,
    );

    final response = await _client
        .post(
          _getBuildUri,
          headers: const {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
          },
          body: jsonEncode({
            'id': buildbucketId,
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
    final data =
        jsonDecode(body.substring(_buildbucketPrpcPrefix.length))
            as Map<String, dynamic>;
    final infra = data['infra'];
    if (infra is! Map<String, dynamic>) return null;
    final logdog = infra['logdog'];
    if (logdog is! Map<String, dynamic>) return null;

    final hostname = logdog['hostname'];
    final project = logdog['project'];
    final prefix = logdog['prefix'];
    if (hostname is! String ||
        project is! String ||
        prefix is! String ||
        prefix.isEmpty) {
      return null;
    }
    if (hostname != _allowedLogdogHost || project != _allowedLogdogProject) {
      return null;
    }
    if (prefix.startsWith('/') ||
        prefix.endsWith('/') ||
        prefix.split('/').any((s) => !_logdogSegmentRegExp.hasMatch(s))) {
      throw Exception(
        'Got invalid LogDog prefix "$prefix" for build $buildbucketId',
      );
    }

    return Uri.https(hostname, '/logs/$project/$prefix/+/$logPath');
  }

  void close() => _client.close();
}

// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:builder/src/commits_cache.dart';
import 'package:builder/src/firestore.dart';
import 'package:googleapis/firestore/v1.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'test_data.dart';

class _RacingFirestoreServiceFake extends FirestoreServiceFake {
  final void Function()? onGetLastCommit;

  _RacingFirestoreServiceFake({this.onGetLastCommit});

  @override
  Future<Commit> getLastCommit() {
    onGetLastCommit?.call();
    return super.getLastCommit();
  }
}

class _QueryCapturingFirestoreService extends FirestoreService {
  StructuredQuery? lastQuery;
  final List<Document> responseDocuments;

  _QueryCapturingFirestoreService(this.responseDocuments)
    : super(FirestoreApi(HttpClientMock()), HttpClientMock());

  @override
  Future<List<Document>> runQuery(
    StructuredQuery query, {
    String? parent,
  }) async {
    lastQuery = query;
    return responseDocuments;
  }
}

const _emptyGitilesLog = ")]}'\n{\"log\": []}\n";

void main() {
  test('getCommit handles concurrent commit insertion', () async {
    late final _RacingFirestoreServiceFake firestore;
    firestore = _RacingFirestoreServiceFake(
      onGetLastCommit: () {
        // Simulate another builder writing landedCommitHash to Firestore
        // between the initial _fetchByHash miss and getLastCommit().
        firestore.commits[landedCommitHash] = Map<String, dynamic>.from(
          landedCommit,
        );
      },
    );
    firestore.commits.remove(landedCommitHash);

    final client = HttpClientMock()..addDefaultResponse(_emptyGitilesLog);
    final commitsCache = CommitsCache(firestore, client);

    final commit = await commitsCache.getCommit(landedCommitHash);
    expect(commit.hash, landedCommitHash);
    expect(commit.index, landedCommitIndex);
    expect(commit.toJson(), landedCommit);
  });

  test('getCommit throws when missing from Firestore and gitiles', () async {
    final firestore = FirestoreServiceFake();
    final client = HttpClientMock()..addDefaultResponse(_emptyGitilesLog);
    final commitsCache = CommitsCache(firestore, client);

    await expectLater(
      commitsCache.getCommit('nonexistent_commit_hash'),
      throwsA('Failed to fetch commit: getCommit(nonexistent_commit_hash)\n'),
    );
  });

  test('FirestoreService.getLastCommit queries with limit 1', () async {
    const documentsPrefix =
        'projects/dart-ci-staging/databases/(default)/documents';
    final document = Document()
      ..name = '$documentsPrefix/commits/$landedCommitHash'
      ..fields = taggedMap(Map<String, dynamic>.from(landedCommit));
    final firestore = _QueryCapturingFirestoreService([document]);

    final commit = await firestore.getLastCommit();

    expect(commit.hash, landedCommitHash);
    expect(commit.index, landedCommitIndex);
    final query = firestore.lastQuery;
    expect(query, isNotNull);
    expect(query!.from?.single.collectionId, 'commits');
    expect(query.orderBy?.single.field?.fieldPath, 'index');
    expect(query.orderBy?.single.direction, 'DESCENDING');
    expect(query.limit, 1);
  });
}

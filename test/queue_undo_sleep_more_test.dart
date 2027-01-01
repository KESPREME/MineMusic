import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/downloads/chunked_downloader.dart';
import 'package:music_streaming_app/services/downloads/download_failure.dart';
import 'package:music_streaming_app/widgets/glass_snackbar.dart';

void main() {
  test('a failed download says why', () {
    expect(downloadFailure('A', const DownloadHttpException(404), retries: false),
        'Could not download A: it is no longer there');
    expect(downloadFailure('A', const SocketException('x'), retries: true),
        'A is waiting for a better connection');
    expect(downloadFailure('A', Exception('x'), retries: false),
        contains('try again'));
  });

  testWidgets('the pill offers a way back, once', (tester) async {
    var undone = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showGlassSnackBar(context, 'Removed Song',
                duration: const Duration(seconds: 5),
                action: 'Undo',
                onAction: () => undone++),
            child: const Text('go'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.widgetWithText(TextButton, 'Undo')).height,
        greaterThanOrEqualTo(48));
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(undone, 1);
    expect(find.text('Removed Song'), findsNothing);
  });
}

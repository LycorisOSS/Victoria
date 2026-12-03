//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'package:daqiao_gui/services/daemon_client.dart';
import 'package:daqiao_gui/widgets/document_viewer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('UsbStorageState parses JSON payload', () {
    final usb = UsbStorageState.fromJson({
      'mounted': true,
      'device': '/dev/sda1',
      'mount_point': '/run/daqiao/usb',
      'doc_count': 3,
      'audio_count': 4,
    });
    expect(usb.mounted, isTrue);
    expect(usb.device, '/dev/sda1');
    expect(usb.docCount, 3);
    expect(usb.audioCount, 4);
  });

  test('DocumentContent parses pages from JSON', () {
    final content = DocumentContent.fromJson({
      'id': 1,
      'title': 'manual.pdf',
      'source_path': '/run/daqiao/usb/manual.pdf',
      'pages': [
        {'page': 1, 'text': 'First page'},
        {'page': 2, 'text': 'Second page'},
      ],
    });
    expect(content.id, 1);
    expect(content.title, 'manual.pdf');
    expect(content.pages.length, 2);
    expect(content.pages[1].text, 'Second page');
  });

  testWidgets('DocumentViewerSheet renders empty state', (tester) async {
    final daemon = DaemonService(simulate: true);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DocumentViewerSheet(daemonService: daemon),
        ),
      ),
    );
    expect(find.text('Documents'), findsOneWidget);
    expect(find.text('Import from USB'), findsOneWidget);
  });
}

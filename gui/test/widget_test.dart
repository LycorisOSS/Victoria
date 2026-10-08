//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daqiao_gui/models/assistant_state.dart';
import 'package:daqiao_gui/widgets/glowing_border.dart';

void main() {
  testWidgets('GlowingAssistantBorder renders child widget', (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: GlowingAssistantBorder(
            state: AssistantState.idle,
            child: Text('Test Assistant'),
          ),
        ),
      ),
    );

    expect(find.text('Test Assistant'), findsOneWidget);
  });
}

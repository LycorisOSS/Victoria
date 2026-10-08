//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

enum AssistantState {
  idle,
  listening,
  thinking,
  speaking,
}

class AssistantEvent {
  final AssistantState state;
  final String? query;
  final String? response;

  const AssistantEvent({
    required this.state,
    this.query,
    this.response,
  });
}

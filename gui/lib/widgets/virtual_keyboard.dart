//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'package:flutter/material.dart';

class VirtualKeyboard extends StatefulWidget {
  final TextEditingController controller;
  final VoidCallback onSubmit;
  final VoidCallback? onHide;

  const VirtualKeyboard({
    super.key,
    required this.controller,
    required this.onSubmit,
    this.onHide,
  });

  @override
  State<VirtualKeyboard> createState() => _VirtualKeyboardState();
}

class _VirtualKeyboardState extends State<VirtualKeyboard> {
  bool _shifted = false;
  bool _symbols = false;

  static const _alphaRows = [
    ['q', 'w', 'e', 'r', 't', 'y', 'u', 'i', 'o', 'p'],
    ['a', 's', 'd', 'f', 'g', 'h', 'j', 'k', 'l'],
    ['z', 'x', 'c', 'v', 'b', 'n', 'm'],
  ];

  static const _symbolRows = [
    ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0'],
    ['@', '#', '\$', '%', '&', '-', '+', '(', ')'],
    ['/', ':', ';', "'", '"', ',', '.', '?'],
  ];

  void _insert(String text) {
    final c = widget.controller;
    final val = c.value;
    final start =
        val.selection.start >= 0 ? val.selection.start : val.text.length;
    final end = val.selection.end >= 0 ? val.selection.end : val.text.length;
    final nextText = val.text.replaceRange(start, end, text);
    c.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: start + text.length),
    );
    if (_shifted && !_symbols) {
      setState(() => _shifted = false);
    }
  }

  void _backspace() {
    final c = widget.controller;
    final val = c.value;
    if (val.text.isEmpty) return;
    final start =
        val.selection.start >= 0 ? val.selection.start : val.text.length;
    final end = val.selection.end >= 0 ? val.selection.end : val.text.length;
    if (start != end) {
      c.value = TextEditingValue(
        text: val.text.replaceRange(start, end, ''),
        selection: TextSelection.collapsed(offset: start),
      );
      return;
    }
    if (start <= 0) return;
    c.value = TextEditingValue(
      text: val.text.replaceRange(start - 1, start, ''),
      selection: TextSelection.collapsed(offset: start - 1),
    );
  }

  Widget _keyCap({
    required Widget child,
    required VoidCallback onTap,
    int flex = 10,
    Color bg = const Color(0xFF232730),
    Color fg = const Color(0xFFECEFF4),
  }) {
    return Expanded(
      flex: flex,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2.5, vertical: 3),
        child: Material(
          color: bg,
          borderRadius: BorderRadius.circular(8),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: SizedBox(
              height: 36,
              child: Center(
                child: DefaultTextStyle(
                  style: TextStyle(
                    color: fg,
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                  ),
                  child: IconTheme(
                    data: IconThemeData(color: fg, size: 18),
                    child: child,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = _symbols ? _symbolRows : _alphaRows;
    return RepaintBoundary(
      child: Container(
        color: const Color(0xFF13161C),
        padding: const EdgeInsets.fromLTRB(6, 4, 6, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                for (final k in rows[0])
                  _keyCap(
                    child: Text(_shifted && !_symbols ? k.toUpperCase() : k),
                    onTap: () =>
                        _insert(_shifted && !_symbols ? k.toUpperCase() : k),
                  ),
              ],
            ),
            Row(
              children: [
                const Spacer(flex: 4),
                for (final k in rows[1])
                  _keyCap(
                    child: Text(_shifted && !_symbols ? k.toUpperCase() : k),
                    onTap: () =>
                        _insert(_shifted && !_symbols ? k.toUpperCase() : k),
                  ),
                const Spacer(flex: 4),
              ],
            ),
            Row(
              children: [
                _keyCap(
                  flex: 15,
                  bg: _shifted && !_symbols
                      ? const Color(0xFF4285F4)
                      : const Color(0xFF2C313D),
                  child: Icon(
                    _symbols ? Icons.tag_rounded : Icons.arrow_upward_rounded,
                  ),
                  onTap: () {
                    if (!_symbols) {
                      setState(() => _shifted = !_shifted);
                    } else {
                      _insert('!');
                    }
                  },
                ),
                for (final k in rows[2])
                  _keyCap(
                    child: Text(_shifted && !_symbols ? k.toUpperCase() : k),
                    onTap: () =>
                        _insert(_shifted && !_symbols ? k.toUpperCase() : k),
                  ),
                _keyCap(
                  flex: 15,
                  bg: const Color(0xFF2C313D),
                  child: const Icon(Icons.backspace_outlined),
                  onTap: _backspace,
                ),
              ],
            ),
            Row(
              children: [
                _keyCap(
                  flex: 16,
                  bg: const Color(0xFF2C313D),
                  child: Text(
                    _symbols ? 'ABC' : '123',
                    style: const TextStyle(fontSize: 13),
                  ),
                  onTap: () => setState(() {
                    _symbols = !_symbols;
                    _shifted = false;
                  }),
                ),
                if (widget.onHide != null)
                  _keyCap(
                    flex: 12,
                    bg: const Color(0xFF2C313D),
                    child: const Icon(Icons.keyboard_hide_rounded),
                    onTap: widget.onHide!,
                  ),
                _keyCap(
                  flex: 46,
                  child: const Text('Space', style: TextStyle(fontSize: 13)),
                  onTap: () => _insert(' '),
                ),
                _keyCap(
                  flex: 10,
                  child: const Text('.'),
                  onTap: () => _insert('.'),
                ),
                _keyCap(
                  flex: 18,
                  bg: const Color(0xFF4285F4),
                  fg: Colors.white,
                  child: const Icon(Icons.send_rounded),
                  onTap: widget.onSubmit,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

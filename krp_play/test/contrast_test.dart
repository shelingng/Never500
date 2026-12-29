// SCRUM-65: text colours meet WCAG AA contrast (4.5:1 for normal text,
// 3:1 for icons) on the backgrounds they are used on.
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

double contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (max(x, y) + 0.05) / (min(x, y) + 0.05);
}

const white = Color(0xFFFFFFFF);
const muted = Color(0xFF5F6E66);

void main() {
  // (text, background, where)
  final text = <(Color, Color, String)>[
    (muted, white, 'grey text on cards'),
    (muted, const Color(0xFFF5F8F6), 'grey text on soft boxes'),
    (muted, const Color(0xFFF4F6F4), 'grey text on the page'),
    (muted, const Color(0xFFF0F2F1), 'Past badge'),
    (const Color(0xFF2E7D32), const Color(0xFFE8F5E9), 'Upcoming badge'),
    (const Color(0xFF8A6100), const Color(0xFFFFF8E6), 'Pending payment badge'),
    (const Color(0xFFC62828), const Color(0xFFFDECEC), 'Cancelled badge'),
    (const Color(0xFF1D5B96), const Color(0xFFE7F0FA), 'Refunded badge'),
    (const Color(0xFFB13D35), const Color(0xFFFDECEC), 'red on pink'),
    (const Color(0xFFB13D35), white, 'red buttons and Log out'),
    (const Color(0xFF946000), white, 'refund waiting status'),
    (white, const Color(0xFF103B2B), 'button text'),
    (const Color(0xFFD2F865), const Color(0xFF103B2B), 'lime price on buttons'),
    (const Color(0xFFA6BBB1), const Color(0xFF173F32), 'sidebar labels'),
  ];
  for (final (fg, bg, where) in text) {
    test('$where is readable', () {
      expect(contrast(fg, bg), greaterThanOrEqualTo(4.5));
    });
  }

  test('unfinished refund step circle is visible', () {
    expect(contrast(const Color(0xFF7D8B84), white), greaterThanOrEqualTo(3));
  });
}

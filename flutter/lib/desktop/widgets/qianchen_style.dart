// Qianchen Desk: brand colours and font. The main window is in qianchen_stage.dart.
// Only depends on Flutter, so it can be rendered in a plain widget test without the Rust side.
import 'package:flutter/material.dart';

/// Latin text and digits use the bundled Manrope; Chinese falls back to the system UI font.
const String kQcFont = 'Manrope';
const List<String> kQcFontFallback = [
  'PingFang SC',
  'Microsoft YaHei UI',
  'Microsoft YaHei',
  'Noto Sans CJK SC',
  'Source Han Sans SC',
];

class QcPalette {
  final Color brand; // 千尘绿, same as the app icon
  final Color brandDeep;
  final Color page; // behind cards
  final Color card;
  final Color line;
  final Color ink;
  final Color muted;
  final Color online;
  final Color offline;
  final Color amber;

  const QcPalette._(this.brand, this.brandDeep, this.page, this.card, this.line,
      this.ink, this.muted, this.online, this.offline, this.amber);

  static const light = QcPalette._(
      Color(0xFF12806F),
      Color(0xFF0B5F52),
      Color(0xFFF2F5F4),
      Colors.white,
      Color(0xFFE1E8E5),
      Color(0xFF1D2522),
      Color(0xFF6A7672),
      Color(0xFF1FA463),
      Color(0xFFAAB3B0),
      Color(0xFFC0761A));
  static const dark = QcPalette._(
      Color(0xFF27A68F),
      Color(0xFF7FD3C2),
      Color(0xFF18191E),
      Color(0xFF22242A),
      Color(0xFF30333B),
      Color(0xFFE6E9E8),
      Color(0xFF9AA4A1),
      Color(0xFF34C17E),
      Color(0xFF5E6563),
      Color(0xFFE0A04A));

  static QcPalette of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? dark : light;
}

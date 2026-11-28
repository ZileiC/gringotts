/// The one money format of the analysis redesign (UI rework P0).
///
/// Always two decimals with thousands separators (`¥1,234.50`); a negative
/// amount uses U+2212 rather than a hyphen, so a signed figure never reads as
/// a bullet. Integer cents in, string out - no locale dependency, so widget
/// tests stay deterministic.
abstract final class MoneyFormat {
  /// Yuan sign.
  static const String symbol = '\u00a5';

  /// Unicode minus sign, used for every negative amount.
  static const String minus = '\u2212';

  /// Absolute amount in yuan, e.g. 123450 -> `¥1,234.50`.
  static String yuan(int cents) {
    final abs = cents.abs();
    final whole = abs ~/ 100;
    final fraction = (abs % 100).toString().padLeft(2, '0');
    final digits = whole.toString();
    final grouped = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) grouped.write(',');
      grouped.write(digits[i]);
    }
    return '$symbol$grouped.$fraction';
  }

  /// Signed amount in yuan; negatives carry [minus], e.g. `−¥320.00`.
  static String signed(int cents) =>
      cents < 0 ? '$minus${yuan(cents)}' : yuan(cents);

  /// One-decimal share, e.g. `83.9%`; a non-positive whole reports `0.0%`.
  static String percent(int part, int whole) =>
      whole <= 0 ? '0.0%' : '${(part * 100 / whole).toStringAsFixed(1)}%';
}

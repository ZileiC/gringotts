import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gringotts/ui/month_sheet.dart';
import 'package:gringotts/ui/tokens.dart';

/// T-13a part 4, kept for the stats page: the month calendar sheet on a
/// viewport shorter than its fixed content.
///
/// Fixed content = padding 8 + handle 4 + gap 16 + year row 48 + gap 16 +
/// 4x52dp rows with 3x6dp gaps (226) + padding 24 = 342dp. The sheet scrolls
/// instead of overflowing, keeping the 52dp cell (>= the 48dp touch minimum)
/// and every month reachable. The sheet is hosted directly here so the test
/// measures the component, not the page that happens to open it.
void main() {
  /// The sheet's height when nothing has to scroll (DESIGN_MAIN section 3.1).
  const sheetHeight = 342.0;

  final picked = ValueNotifier<DateTime?>(null);

  setUp(() => picked.value = null);

  Future<void> disposeTree(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  }

  Widget host() => MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                key: const Key('open_sheet'),
                onPressed: () => showMonthSheet(
                  context,
                  selected: DateTime.now(),
                  onSelected: (month) => picked.value = month,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );

  Future<void> openSheetAt(WidgetTester tester, Size logical) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = logical;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('open_sheet')));
    await tester.pumpAndSettle();
  }

  ScrollPosition sheetScroll(WidgetTester tester) => tester
      .state<ScrollableState>(find.descendant(
        of: find.byKey(const Key('home_month_sheet')),
        matching: find.byType(Scrollable),
      ))
      .position;

  const viewports = <String, Size>{
    '800x600 default test surface': Size(800, 600),
    '800x360 landscape phone': Size(800, 360),
    '640x300 short split view': Size(640, 300),
    '360x280 tiny window': Size(360, 280),
  };

  for (final entry in viewports.entries) {
    testWidgets('month sheet at ${entry.key}: no overflow, 48+ cells, '
        'scrolls exactly when it must', (tester) async {
      await openSheetAt(tester, entry.value);

      expect(tester.takeException(), isNull,
          reason: 'no RenderFlex overflow at ${entry.key}');
      expect(find.byKey(const Key('home_month_sheet')), findsOneWidget);

      final sheet = tester.getSize(find.byKey(const Key('home_month_sheet')));
      expect(sheet.height, lessThanOrEqualTo(entry.value.height),
          reason: 'the sheet never grows past the viewport');
      expect(sheet.height, lessThanOrEqualTo(sheetHeight));

      for (var month = 1; month <= 12; month++) {
        final cell = find.byKey(Key('month_sheet_cell_$month'));
        expect(cell, findsOneWidget, reason: 'month $month stays in the grid');
        expect(tester.getSize(cell).height, greaterThanOrEqualTo(48),
            reason: 'month $month keeps the 48dp touch minimum');
      }

      // Scrolling is needed for exactly the shortfall below the fixed content.
      final expectedScroll = (sheetHeight - entry.value.height).clamp(0, 9999);
      final position = sheetScroll(tester);
      expect(position.maxScrollExtent, closeTo(expectedScroll, 1.0),
          reason: '${entry.key}: the grid scrolls by the shortfall only');

      // Dismissal stays available at every size. A sheet shorter than the
      // viewport leaves the barrier tappable above it; when the viewport is at
      // or below the fixed content the sheet takes the whole height (no
      // barrier), so the grid itself must still work: pick the month that is
      // already displayed.
      final now = DateTime.now();
      if (sheet.height < entry.value.height) {
        await tester.tapAt(const Offset(10, 10)); // barrier above the sheet
        await tester.pumpAndSettle();
        expect(picked.value, isNull,
            reason: 'dismissing the sheet selects nothing');
      } else {
        final cell = find.byKey(Key('month_sheet_cell_${now.month}'));
        await tester.ensureVisible(cell);
        await tester.pumpAndSettle();
        await tester.tap(cell);
        await tester.pumpAndSettle();
        expect(picked.value, DateTime(now.year, now.month, 1),
            reason: 'the in-grid selection still closes the sheet');
      }
      expect(find.byKey(const Key('home_month_sheet')), findsNothing);
      expect(tester.takeException(), isNull);
      await disposeTree(tester);
    });
  }

  testWidgets('on a short viewport the last grid row is still reachable',
      (tester) async {
    await openSheetAt(tester, const Size(640, 300));
    final position = sheetScroll(tester);
    expect(position.maxScrollExtent, greaterThan(0));

    // Step back a year so the last row (Oct..Dec) is selectable, scroll it into
    // view and use it: the sheet must close on the chosen month.
    await tester.tap(find.byKey(const Key('month_sheet_year_prev')));
    await tester.pumpAndSettle();
    final lastRow = find.byKey(const Key('month_sheet_cell_12'));
    await tester.ensureVisible(lastRow);
    await tester.pumpAndSettle();
    final sheetRect = tester.getRect(find.byKey(const Key('home_month_sheet')));
    expect(sheetRect.contains(tester.getCenter(lastRow)), isTrue,
        reason: 'the scrolled-to cell is inside the visible sheet');
    await tester.tap(lastRow);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('home_month_sheet')), findsNothing);
    expect(picked.value, DateTime(DateTime.now().year - 1, 12, 1),
        reason: 'the scrolled month is the one that gets picked');
    expect(tester.takeException(), isNull);
    await disposeTree(tester);
  });
}

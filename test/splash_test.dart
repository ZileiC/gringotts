import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gringotts/ui/splash.dart';

/// UI rework P0: vault-door intro semantics - the overlay plays the cinematic
/// vault animation, then removes itself. The home page is mounted from the
/// first frame; no route is pushed.
void main() {
  Widget harness(WidgetTester tester, {required bool disableAnimations}) =>
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData.fromView(tester.view)
              .copyWith(disableAnimations: disableAnimations),
          child: const SplashGate(
            child: Scaffold(body: Center(child: Text('keyboard'))),
          ),
        ),
      );

  testWidgets(
    'vault intro overlay shows over the mounted home, then removes itself',
    (tester) async {
      await tester.pumpWidget(harness(tester, disableAnimations: false));
      await tester.pump();

      // The home page is mounted from the first frame.
      expect(find.text('keyboard'), findsOneWidget);

      // The vault intro overlay is present.
      expect(find.byKey(SplashGate.brandMomentKey), findsOneWidget);

      // Let the 1450ms Timer fire and the rebuild process.
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      expect(
        find.byKey(SplashGate.brandMomentKey),
        findsNothing,
        reason: 'the overlay removes itself when the intro ends',
      );
      expect(
        find.text('keyboard'),
        findsOneWidget,
        reason: 'the home page is untouched by the intro lifecycle',
      );
    },
  );

  testWidgets('reduce-motion skips the intro entirely', (tester) async {
    await tester.pumpWidget(harness(tester, disableAnimations: true));
    await tester.pump();

    expect(find.byKey(SplashGate.brandMomentKey), isNot(findsOneWidget));
    expect(find.text('keyboard'), findsOneWidget);
    expect(
      tester.binding.hasScheduledFrame,
      isFalse,
      reason: 'no intro animation runs under disableAnimations',
    );
  });

  testWidgets('intro runs once per app instance, not per route push', (
    tester,
  ) async {
    final navigatorKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        builder: (context, child) =>
            SplashGate(child: child ?? const SizedBox.shrink()),
        home: const Scaffold(body: Center(child: Text('page one'))),
      ),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.byKey(SplashGate.brandMomentKey), findsNothing);

    navigatorKey.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Center(child: Text('page two'))),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('page two'), findsOneWidget);
    expect(
      find.byKey(SplashGate.brandMomentKey),
      findsNothing,
      reason: 'the intro never replays on navigation',
    );
  });
}

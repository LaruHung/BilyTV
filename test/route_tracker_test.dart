import 'package:bili_tv_app/services/route_tracker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Stands in for HomeScreen: remembers the tracker's top route in initState.
class _Home extends StatefulWidget {
  const _Home();
  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> {
  Route<dynamic>? seenInInitState;
  int builds = 0;

  @override
  void initState() {
    super.initState();
    seenInInitState = RouteTracker.instance.top.value;
  }

  @override
  Widget build(BuildContext context) {
    builds++;
    return const Text('home');
  }
}

void main() {
  testWidgets('tracker follows the top route like the app uses it', (tester) async {
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: nav,
      navigatorObservers: [RouteTracker.instance],
      home: const Text('splash'),
    ));

    // Splash replaces itself with home, as splash_screen.dart does.
    nav.currentState!.pushReplacement(MaterialPageRoute<void>(builder: (_) => const _Home()));
    await tester.pumpAndSettle();
    final home = tester.state<_HomeState>(find.byType(_Home));
    final homeRoute = ModalRoute.of(home.context)!;
    // ModalRoute.of above subscribed the test's lookup; HomeScreen itself never does.

    expect(home.seenInInitState, same(homeRoute), reason: 'home captures its own route');
    expect(RouteTracker.instance.top.value, same(homeRoute));
    expect(homeRoute.isCurrent, isTrue);

    final changes = <Route<dynamic>?>[];
    void listener() => changes.add(RouteTracker.instance.top.value);
    RouteTracker.instance.top.addListener(listener);

    // Open a "player" page, then a dialog on top of it.
    nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Text('player')));
    await tester.pumpAndSettle();
    expect(homeRoute.isCurrent, isFalse);
    expect(RouteTracker.instance.top.value, isNot(same(homeRoute)));

    // Player replaced by the next episode: still not home.
    nav.currentState!.pushReplacement(MaterialPageRoute<void>(builder: (_) => const Text('next')));
    await tester.pumpAndSettle();
    expect(RouteTracker.instance.top.value, isNot(same(homeRoute)));
    expect(changes.where((r) => identical(r, homeRoute)), isEmpty);

    nav.currentState!.pop();
    await tester.pumpAndSettle();
    expect(RouteTracker.instance.top.value, same(homeRoute));
    expect(homeRoute.isCurrent, isTrue);
    expect(changes.last, same(homeRoute));

    RouteTracker.instance.top.removeListener(listener);
  });
}

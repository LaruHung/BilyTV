import 'package:flutter/widgets.dart';

/// Remembers which route is on top of the app's navigator.
///
/// Lets a screen ask "am I the top route?" and hear when that changes without
/// calling `ModalRoute.of(context)`, which would make the screen rebuild on
/// every route change.
class RouteTracker extends NavigatorObserver {
  RouteTracker._();
  static final RouteTracker instance = RouteTracker._();

  /// The top route. Listeners are called while the navigator is still
  /// updating, so do any UI work in a post-frame callback.
  final ValueNotifier<Route<dynamic>?> top = ValueNotifier<Route<dynamic>?>(null);

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    top.value = route;
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    top.value = previousRoute;
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (identical(top.value, oldRoute)) top.value = newRoute;
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (identical(top.value, route)) top.value = previousRoute;
  }
}

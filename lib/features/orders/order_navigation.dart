import 'package:flutter/widgets.dart';

/// Route name of the vendor's session menu page, where the order flow starts.
const orderMenuRouteName = '/vendor-session-menu';

/// Keeps routes up to (and including) the session menu page. Falls back to the
/// first route so the navigator is never emptied.
bool isOrderMenuRoute(Route<dynamic> route) =>
    route.settings.name == orderMenuRouteName || route.isFirst;

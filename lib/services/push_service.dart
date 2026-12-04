
import 'package:flutter/foundation.dart';

import 'push_service_stub.dart'
    if (dart.library.io) 'push_service_mobile.dart' as platform;

/// Notifications push multiplateformes.
class PushService {
  PushService._();

  static Future<void> init() async {
    if (kIsWeb) return;
    await platform.PushService.init();
  }

  static Future<void> unregister() async {
    if (kIsWeb) return;
    await platform.PushService.unregister();
  }
}

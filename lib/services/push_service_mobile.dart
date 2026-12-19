
import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;

import 'auth_service.dart';
import 'session_manager.dart';

class PushService {
  PushService._();

  static bool _started = false;
  static String? _token;

  static final FlutterLocalNotificationsPlugin _local =
      FlutterLocalNotificationsPlugin();

  static Future<void> init() async {
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      return;
    }

    if (!SessionManager().isAuthenticated) return;

    try {
      if (!_started) {
        await Firebase.initializeApp();

        const channel = AndroidNotificationChannel(
          'reem_default',
          'Notifications REEM',
          description:
              'J\'aime, abonnements, favoris, repartages et messages',
          importance: Importance.high,
          playSound: true,
        );

        await _local.initialize(
          settings: const InitializationSettings(
            android: AndroidInitializationSettings('@mipmap/ic_launcher'),
            iOS: DarwinInitializationSettings(),
          ),
        );

        await _local
            .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>()
            ?.createNotificationChannel(channel);

        final messaging = FirebaseMessaging.instance;

        await messaging.requestPermission(
          alert: true,
          badge: true,
          sound: true,
        );

        await messaging.setForegroundNotificationPresentationOptions(
          alert: true,
          badge: true,
          sound: true,
        );

        FirebaseMessaging.onMessage.listen((message) {
          final notification = message.notification;
          if (notification == null) return;

          // Évite de doubler les notifications iOS déjà présentées par iOS.
          if (defaultTargetPlatform == TargetPlatform.iOS) return;

          _local.show(
            id: message.hashCode,
            title: notification.title ?? 'REEM',
            body: notification.body ?? '',
            notificationDetails: const NotificationDetails(
              android: AndroidNotificationDetails(
                'reem_default',
                'Notifications REEM',
                importance: Importance.high,
                priority: Priority.high,
                playSound: true,
              ),
            ),
          );
        });

        messaging.onTokenRefresh.listen(_sendToken);

        _started = true;
      }

      final token = await FirebaseMessaging.instance.getToken();

      if (token != null) {
        await _sendToken(token);
      }
    } catch (e) {
      debugPrint('Notifications push non disponibles : $e');
    }
  }

  static Future<void> _sendToken(String token) async {
    _token = token;

    final auth = SessionManager().authToken;

    if (auth == null || auth.isEmpty) return;

    try {
      await http.post(
        Uri.parse('${AuthService.baseUrl}/devices'),
        headers: {
          'Authorization': 'Bearer $auth',
          'Accept': 'application/json',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'token': token,
          'platform':
              defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android',
        }),
      );
    } catch (e) {
      debugPrint('Erreur enregistrement token : $e');
    }
  }

  static Future<void> unregister() async {
    final token = _token;
    final auth = SessionManager().authToken;

    if (token == null || auth == null || auth.isEmpty) return;

    try {
      await http.delete(
        Uri.parse('${AuthService.baseUrl}/devices'),
        headers: {
          'Authorization': 'Bearer $auth',
          'Accept': 'application/json',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({'token': token}),
      );

      _token = null;
    } catch (e) {
      debugPrint('Erreur suppression token : $e');
    }
  }
}

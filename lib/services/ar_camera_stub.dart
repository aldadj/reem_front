import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

/// Android / iPhone : la même caméra AR que sur le web, affichée dans l'application.
Future<({Uint8List bytes, String name})?> openArCamera(BuildContext context, String effect) async {
  await [Permission.camera, Permission.microphone].request();
  if (!context.mounted) return null;
  return Navigator.of(context).push<({Uint8List bytes, String name})>(
    MaterialPageRoute(builder: (_) => _ArPage(effect)),
  );
}

class _ArPage extends StatefulWidget {
  const _ArPage(this.effect);
  final String effect;

  @override
  State<_ArPage> createState() => _ArPageState();
}

class _ArPageState extends State<_ArPage> {
  static final _url = Uri.parse('https://reem-front.pages.dev/camera.html');
  final _data = StringBuffer();
  late final WebViewController _controller;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    final params = defaultTargetPlatform == TargetPlatform.iOS
        ? WebKitWebViewControllerCreationParams(
            allowsInlineMediaPlayback: true,
            mediaTypesRequiringUserAction: const {},
          )
        : const PlatformWebViewControllerCreationParams();
    _controller = WebViewController.fromPlatformCreationParams(
      params,
      // Caméra et micro : accordés à notre page uniquement (navigation bloquée ailleurs)
      onPermissionRequest: (request) => request.grant(),
    )
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (r) => Uri.parse(r.url).host == _url.host ? NavigationDecision.navigate : NavigationDecision.prevent,
        onWebResourceError: (e) {
          if (e.isForMainFrame == true && mounted) setState(() => _failed = true);
        },
      ))
      ..addJavaScriptChannel('ReemApp', onMessageReceived: (m) => _receive(m.message));
    final platform = _controller.platform;
    if (platform is AndroidWebViewController) platform.setMediaPlaybackRequiresUserGesture(false);
    _controller.loadRequest(_url.replace(queryParameters: {'f': widget.effect}));
  }

  void _receive(String message) {
    if (!mounted) return;
    if (message.startsWith('part:')) {
      _data.write(message.substring(5));
    } else if (message.startsWith('done:')) {
      Navigator.of(context).pop((bytes: base64Decode(_data.toString()), name: message.substring(5)));
    } else {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        body: _failed
            ? Center(
                child: TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Connexion nécessaire pour les filtres AR. Retour', style: TextStyle(color: Colors.white)),
                ),
              )
            : SafeArea(child: WebViewWidget(controller: _controller)),
      );
}

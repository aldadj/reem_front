import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

@JS('reemCamera.open')
external JSPromise<_Shot?> _open(String effect);

extension type _Shot(JSObject _) implements JSObject {
  external JSUint8Array get bytes;
  external String get name;
}

/// Ouvre la caméra AR (web/reem_camera.js) ; null si on la ferme.
Future<({Uint8List bytes, String name})?> openArCamera(BuildContext context, String effect) async {
  final shot = await _open(effect).toDart;
  return shot == null ? null : (bytes: shot.bytes.toDart, name: shot.name);
}

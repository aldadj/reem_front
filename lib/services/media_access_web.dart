import 'dart:js_interop';

/// Navigateur : une seule demande « caméra + micro » à la place de deux fenêtres successives.
@JS('navigator')
external _Navigator get _navigator;

extension type _Navigator._(JSObject _) implements JSObject {
  external _MediaDevices get mediaDevices;
}

extension type _MediaDevices._(JSObject _) implements JSObject {
  external JSPromise<_MediaStream> getUserMedia(JSAny constraints);
}

extension type _MediaStream._(JSObject _) implements JSObject {
  external JSArray<_Track> getTracks();
}

extension type _Track._(JSObject _) implements JSObject {
  external void stop();
}

Future<bool> requestCameraAndMic() async {
  try {
    final constraints = {'video': true, 'audio': true}.jsify()!;
    final stream = await _navigator.mediaDevices.getUserMedia(constraints).toDart;
    // On libère aussitôt : l'autorisation reste accordée pour la suite de la visite
    for (final track in stream.getTracks().toDart) {
      track.stop();
    }
    return true;
  } catch (_) {
    return false;
  }
}

# reem_front

A new Flutter project.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Lab: Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Cookbook: Useful Flutter samples](https://docs.flutter.dev/cookbook)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.

## Google Sign-In Setup

To use Google Sign-In in this app:

1. Create an OAuth 2.0 Client ID in the Google Cloud Console:
   - Type: Web application
   - Authorized redirect URIs: leave blank for the Flutter plugin
2. Copy the client ID and replace `YOUR_WEB_CLIENT_ID.apps.googleusercontent.com`
   in `lib/services/google_sign_in_service.dart`.
3. For iOS, add the reversed client ID to
   `ios/Runner/Info.plist` under `CFBundleURLSchemes`.
4. For Android, create an **Android OAuth client** in the same Google Cloud
   project. Use the application ID `com.example.reem_front` and register the
   SHA-1 fingerprint for every signing certificate you distribute with:
   - Local debug builds: run `cd android; .\gradlew.bat signingReport` and copy
     the SHA1 listed under `Variant: debug`.
   - Builds installed from Google Play: copy the **App signing key
     certificate SHA-1** from Play Console > Release > Setup > App integrity.
   - Direct release APKs: use the SHA-1 of the release keystore that signs the
     APK. This project's current `release` build type uses the debug signing
     key unless that configuration is changed.

   Keep the Web OAuth client ID in `serverClientId` in
   `lib/services/google_sign_in_service.dart`; Android OAuth client IDs are
   registered by package and SHA-1 and are not used as `serverClientId`.
5. Add `GOOGLE_CLIENT_ID=...` to the Laravel backend `.env` file.

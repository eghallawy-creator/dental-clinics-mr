# Flutter demonstration — AR/RTL, desktop and mobile

This demo stores only synthetic patient names in local **UNENCRYPTED** SQLite, does not connect to the backend, and is NOT safe for real patients.

On a development computer with Flutter SDK:
1. cd apps/clinic_app
2. flutter create --platforms=windows,android,ios .
3. flutter pub get
4. flutter run -d windows (or choose an Android/iOS device)

Windows builds require the Windows toolchain. iOS builds require macOS/Xcode. Native project folders, signed builds, authentication, SQLCipher encryption and offline synchronization are NOT included yet.

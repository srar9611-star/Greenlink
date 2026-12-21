$ErrorActionPreference = 'Stop'
flutter create --platforms=android,windows .
flutter pub get
flutter analyze
flutter build windows --release

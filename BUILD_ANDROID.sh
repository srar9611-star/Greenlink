#!/usr/bin/env bash
set -euo pipefail
flutter create --platforms=android,windows .
flutter pub get
flutter analyze
flutter build apk --release

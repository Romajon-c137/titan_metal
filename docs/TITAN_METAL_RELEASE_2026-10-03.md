# Titan Metal — 1.0.6+8

The supplied metallic T logo is used unchanged as the Android launcher artwork. Legacy icons are generated at mdpi through xxxhdpi sizes; Android 8+ uses an adaptive icon with a dark background and padded foreground to keep the logo inside launcher masks. The original artwork is preserved in mobile/assets/branding/titan-metal.png.

Android application label, Flutter title, login screen and About section use Titan Metal. About version is updated to 1.0.6. Application ID and signing certificate are unchanged, preserving update compatibility and existing account data.

Signed phone APK: deliverables/Titan-Metal-1.0.6-arm64.apk. The customary deliverables/custom-messenger.apk alias points to the same file. Debug-signed optimized x64 APK is used only to update the existing emulators with install -r.

Validation: Android release compilation, APK label/version/icon metadata inspection, signing verification and existing login widget test passed.

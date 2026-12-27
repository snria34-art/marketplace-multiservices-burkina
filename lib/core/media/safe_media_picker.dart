import 'package:flutter/services.dart' show PlatformException;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../navigation/app_navigation.dart';

/// Message clair quand l'appareil photo ou la galerie refuse de s'ouvrir.
String mediaPickErrorMessage(String code) {
  switch (code) {
    case 'camera_access_denied':
      return 'Autorisez l’appareil photo dans les paramètres du téléphone.';
    case 'photo_access_denied':
      return 'Autorisez l’accès aux photos dans les paramètres du téléphone.';
    case 'no_available_camera':
      return 'Aucun appareil photo disponible sur ce téléphone.';
    default:
      return 'Impossible d’ouvrir l’appareil photo ou la galerie. Réessayez.';
  }
}

void _showPickError(PlatformException error) {
  final context = appNavigatorKey.currentContext;
  if (context == null) return;
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
    SnackBar(content: Text(mediaPickErrorMessage(error.code))),
  );
}

/// Comme `ImagePicker().pickImage`, mais un accès refusé affiche un message
/// au lieu d'échouer en silence (renvoie alors null).
Future<XFile?> pickImageSafely({
  required ImageSource source,
  double? maxWidth,
  double? maxHeight,
  int? imageQuality,
  CameraDevice preferredCameraDevice = CameraDevice.rear,
}) async {
  try {
    return await ImagePicker().pickImage(
      source: source,
      maxWidth: maxWidth,
      maxHeight: maxHeight,
      imageQuality: imageQuality,
      preferredCameraDevice: preferredCameraDevice,
    );
  } on PlatformException catch (error) {
    _showPickError(error);
    return null;
  }
}

/// Comme `ImagePicker().pickMultiImage` (liste vide si l'accès est refusé).
Future<List<XFile>> pickMultiImageSafely({
  double? maxWidth,
  double? maxHeight,
  int? imageQuality,
  int? limit,
}) async {
  try {
    return await ImagePicker().pickMultiImage(
      maxWidth: maxWidth,
      maxHeight: maxHeight,
      imageQuality: imageQuality,
      limit: limit,
    );
  } on PlatformException catch (error) {
    _showPickError(error);
    return const <XFile>[];
  }
}

/// Comme `ImagePicker().pickVideo` (null si l'accès est refusé).
Future<XFile?> pickVideoSafely({
  required ImageSource source,
  Duration? maxDuration,
  CameraDevice preferredCameraDevice = CameraDevice.rear,
}) async {
  try {
    return await ImagePicker().pickVideo(
      source: source,
      maxDuration: maxDuration,
      preferredCameraDevice: preferredCameraDevice,
    );
  } on PlatformException catch (error) {
    _showPickError(error);
    return null;
  }
}

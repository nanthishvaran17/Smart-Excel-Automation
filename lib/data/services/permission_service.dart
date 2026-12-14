import 'dart:io';

import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

enum AppPermissionStatus {
  granted,
  denied,
  permanentlyDenied,
}

class PermissionService {
  Future<AppPermissionStatus> _requestSingle(Permission permission) async {
    try {
      var status = await permission.status;
      if (status.isGranted || status.isLimited) {
        return AppPermissionStatus.granted;
      }
      status = await permission.request();
      if (status.isGranted || status.isLimited) {
        return AppPermissionStatus.granted;
      }
      if (status.isPermanentlyDenied) {
        return AppPermissionStatus.permanentlyDenied;
      }
      return AppPermissionStatus.denied;
    } on MissingPluginException {
      return AppPermissionStatus.denied;
    } on PlatformException {
      return AppPermissionStatus.denied;
    }
  }

  Future<AppPermissionStatus> ensureCameraPermission() =>
      _requestSingle(Permission.camera);

  Future<AppPermissionStatus> ensureMicrophonePermission() =>
      _requestSingle(Permission.microphone);

  Future<AppPermissionStatus> ensureStoragePermission() async {
    try {
      // On Android 13+, media picking uses READ_MEDIA_IMAGES (Permission.photos),
      // while SAF document picking works without broad storage permission.
      if (Platform.isAndroid) {
        final photos = await Permission.photos.status;
        if (photos.isGranted || photos.isLimited) {
          return AppPermissionStatus.granted;
        }
        final reqPhotos = await Permission.photos.request();
        if (reqPhotos.isGranted || reqPhotos.isLimited) {
          return AppPermissionStatus.granted;
        }
        final storage = await Permission.storage.request();
        if (storage.isGranted || storage.isLimited) {
          return AppPermissionStatus.granted;
        }
        if (reqPhotos.isPermanentlyDenied && storage.isPermanentlyDenied) {
          return AppPermissionStatus.permanentlyDenied;
        }
        return AppPermissionStatus.denied;
      }
      return await _requestSingle(Permission.storage);
    } on MissingPluginException {
      return AppPermissionStatus.denied;
    } on PlatformException {
      return AppPermissionStatus.denied;
    }
  }

  Future<bool> openSystemSettings() => openAppSettings();
}

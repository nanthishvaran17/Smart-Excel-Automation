import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

enum AppPermissionStatus {
  granted,
  denied,
  permanentlyDenied,
}

class PermissionService {
  Future<AppPermissionStatus> ensureCameraPermission() async {
    try {
      var status = await Permission.camera.status;
      if (status.isGranted) return AppPermissionStatus.granted;
      status = await Permission.camera.request();
      if (status.isGranted) return AppPermissionStatus.granted;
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

  Future<AppPermissionStatus> ensureStoragePermission() async {
    try {
      var status = await Permission.storage.status;
      if (status.isGranted) return AppPermissionStatus.granted;
      status = await Permission.storage.request();
      if (status.isGranted || status.isLimited) {
        return AppPermissionStatus.granted;
      }
      // On Android 13+, scoped storage / file_picker works without legacy WRITE_EXTERNAL_STORAGE
      return AppPermissionStatus.granted;
    } on MissingPluginException {
      return AppPermissionStatus.granted;
    } on PlatformException {
      return AppPermissionStatus.granted;
    }
  }

  Future<bool> openSystemSettings() => openAppSettings();
}

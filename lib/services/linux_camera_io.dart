import 'package:camera_linux/camera_linux.dart';

class LinuxCameraHandle {
  final CameraLinux _inner = CameraLinux();

  Future<void> initializeCamera() => _inner.initializeCamera();

  Future<String> captureImage() => _inner.captureImage();

  void stopCamera() => _inner.stopCamera();
}

import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:camera/camera.dart';
import 'package:signature/signature.dart';
import 'package:path_provider/path_provider.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:membership_tracker/services/linux_camera.dart';
class ConsentScreen extends StatefulWidget {
  final String documentText;
  final String signeeName;
  final bool enableCamera;

  const ConsentScreen({
    super.key,
    required this.documentText,
    required this.signeeName,
    this.enableCamera = true,
  });

  @override
  State<ConsentScreen> createState() => _ConsentScreenState();
}

class _ConsentScreenState extends State<ConsentScreen> {
  CameraController? _cameraController;
  final SignatureController _signatureController = SignatureController(
    penStrokeWidth: 3,
    penColor: Colors.black,
    exportBackgroundColor: Colors.white,
  );
  bool _isSaving = false;
  LinuxCameraHandle? _linuxCamera;
  Timer? _linuxPreviewTimer;
  Uint8List? _linuxPreviewFrame;

  late quill.QuillController _quillController;

  @override
  void initState() {
    super.initState();
    try {
      final decoded = jsonDecode(widget.documentText);
      _quillController = quill.QuillController(
        document: quill.Document.fromJson(decoded),
        selection: const TextSelection.collapsed(offset: 0),
        readOnly: true,
      );
    } catch (_) {
      final doc = quill.Document()..insert(0, widget.documentText);
      _quillController = quill.QuillController(
        document: doc,
        selection: const TextSelection.collapsed(offset: 0),
        readOnly: true,
      );
    }
    _initCamera();
  }

  Future<void> _initCamera() async {
    if (kIsWeb || !widget.enableCamera) {
      return;
    }
    try {
      if (Platform.isLinux) {
        _linuxCamera = LinuxCameraHandle();
        await _linuxCamera!.initializeCamera();
        _linuxPreviewTimer = Timer.periodic(const Duration(milliseconds: 100), (timer) async {
          if (!mounted) return;
          try {
            final base64Image = await _linuxCamera!.captureImage();
            if (base64Image.isNotEmpty && mounted) {
              setState(() {
                _linuxPreviewFrame = base64Decode(base64Image);
              });
            }
          } catch (e) {
            debugPrint("Linux camera preview error: $e");
          }
        });
        if (mounted) setState(() {});
      } else {
        final cameras = await availableCameras();
        final frontCamera = cameras.firstWhere(
          (c) => c.lensDirection == CameraLensDirection.front,
          orElse: () => cameras.first,
        );
        _cameraController = CameraController(
          frontCamera,
          ResolutionPreset.medium,
          enableAudio: false,
        );
        await _cameraController!.initialize();
        if (mounted) setState(() {});
      }
    } catch (e) {
      debugPrint("Camera init failed: $e");
    }
  }

  @override
  void dispose() {
    _cameraController?.dispose();
    _linuxPreviewTimer?.cancel();
    if (_linuxCamera != null) {
      _linuxCamera!.stopCamera();
    }
    _signatureController.dispose();
    super.dispose();
  }

  Future<void> _acceptAndSign() async {
    if (_signatureController.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Please provide a signature")),
      );
      return;
    }

    setState(() => _isSaving = true);

    try {
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      Uint8List? photoBytes;
      String? photoPath;

      if (!kIsWeb && widget.enableCamera) {
        final tempDir = await getApplicationDocumentsDirectory();
        if (Platform.isLinux && _linuxCamera != null) {
          final base64Image = await _linuxCamera!.captureImage();
          if (base64Image.isNotEmpty) {
            photoBytes = base64Decode(base64Image);
            final savedPhoto = File('${tempDir.path}/photo_$timestamp.jpg');
            await savedPhoto.writeAsBytes(photoBytes);
            photoPath = savedPhoto.path;
          }
        } else if (_cameraController != null && _cameraController!.value.isInitialized) {
          final xFile = await _cameraController!.takePicture();
          final sourceFile = File(xFile.path);
          photoBytes = await sourceFile.readAsBytes();
          final savedPhoto = File('${tempDir.path}/photo_$timestamp.jpg');
          await savedPhoto.writeAsBytes(photoBytes);
          photoPath = savedPhoto.path;
        }
      }

      // 2. Save signature
      final sigBytes = await _signatureController.toPngBytes();
      if (sigBytes == null || sigBytes.isEmpty) {
        throw StateError('Failed to capture signature image.');
      }

      String signaturePath = 'media://pending/signature';
      if (!kIsWeb) {
        final tempDir = await getApplicationDocumentsDirectory();
        final savedSig = File('${tempDir.path}/sig_$timestamp.png');
        await savedSig.writeAsBytes(sigBytes);
        signaturePath = savedSig.path;
      }

      if (mounted) {
        Navigator.pop(context, {
          "signaturePath": signaturePath,
          "photoPath": photoPath,
          "signatureBytes": sigBytes,
          "photoBytes": photoBytes,
          "date": DateTime.now(),
          "docText": widget.documentText,
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Error saving: $e")),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("Sign Consent")),
      body: SafeArea(
        child: Column(
          children: [
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(16),
              child: quill.QuillEditor.basic(
                controller: _quillController,
                config: const quill.QuillEditorConfig(
                  expands: true,
                  padding: EdgeInsets.zero,
                  showCursor: false,
                ),
              ),
            ),
          ),
          Container(
            color: Colors.grey.shade200,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(12.0),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.signeeName,
                            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
                          ),
                          const Text(
                            "Sign Below:",
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Colors.blueAccent),
                          ),
                        ],
                      ),
                      if (!kIsWeb && !Platform.isLinux && _cameraController != null && _cameraController!.value.isInitialized)
                        Row(
                          children: [
                            const Text("Capturing face... ", style: TextStyle(fontSize: 10, color: Colors.grey)),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: SizedBox(
                                width: 40,
                                height: 40,
                                child: CameraPreview(_cameraController!),
                              ),
                            ),
                          ],
                        )
                      else if (!kIsWeb && Platform.isLinux && _linuxCamera != null)
                        Row(
                          children: [
                            const Text("Capturing face... ", style: TextStyle(fontSize: 10, color: Colors.grey)),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: SizedBox(
                                width: 40,
                                height: 40,
                                child: _linuxPreviewFrame != null 
                                  ? Image.memory(_linuxPreviewFrame!, fit: BoxFit.cover, gaplessPlayback: true)
                                  : const Center(child: CircularProgressIndicator(strokeWidth: 2)),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
                Signature(
                  controller: _signatureController,
                  height: 150,
                  backgroundColor: Colors.white,
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      TextButton.icon(
                        icon: const Icon(Icons.clear, color: Colors.red),
                        label: const Text("Clear Signature", style: TextStyle(color: Colors.red)),
                        onPressed: () => _signatureController.clear(),
                      ),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.green,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                        ),
                        icon: const Icon(Icons.check),
                        label: _isSaving 
                          ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white))
                          : const Text("Save & Continue", style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                        onPressed: _isSaving ? null : _acceptAndSign,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ],
      ),
      ),
    );
  }
}

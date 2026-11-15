import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:membership_tracker/services/auth_service.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum MemberMediaKind { signature, photo }

class MediaException implements Exception {
  final String message;
  final int? statusCode;

  MediaException(this.message, {this.statusCode});

  @override
  String toString() => message;
}

class MediaService {
  static const String pendingUploadsPrefsKey = 'pending_media_uploads_v1';

  final AuthService authService;
  final http.Client _client;
  final Future<Directory> Function() _directoryProvider;
  final Map<String, Uint8List> _memoryCache = {};
  final Set<String> _pendingUploads = {};
  bool _pendingUploadsLoaded = false;

  MediaService({
    required this.authService,
    http.Client? client,
    Future<Directory> Function()? directoryProvider,
  }) : _client = client ?? http.Client(),
       _directoryProvider = directoryProvider ?? getApplicationDocumentsDirectory;

  static String canonicalMediaRef(String memberId, MemberMediaKind kind) =>
      'media://$memberId/${kind.name}';

  static String mimeTypeForKind(MemberMediaKind kind) =>
      kind == MemberMediaKind.photo ? 'image/jpeg' : 'image/png';

  static String extensionForKind(MemberMediaKind kind) =>
      kind == MemberMediaKind.photo ? 'jpg' : 'png';

  String _cacheKey(String memberId, MemberMediaKind kind) =>
      '$memberId:${kind.name}';

  Future<void> _ensurePendingUploadsLoaded() async {
    if (_pendingUploadsLoaded) return;
    _pendingUploadsLoaded = true;
    if (authService.isWeb) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(pendingUploadsPrefsKey) ?? const [];
      _pendingUploads.addAll(saved);
    } catch (_) {}
  }

  Future<void> _persistPendingUploads() async {
    if (authService.isWeb) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        pendingUploadsPrefsKey,
        _pendingUploads.toList()..sort(),
      );
    } catch (_) {}
  }

  Future<void> _markPendingUpload(String key) async {
    await _ensurePendingUploadsLoaded();
    if (_pendingUploads.add(key)) {
      await _persistPendingUploads();
    }
  }

  Future<void> _clearPendingUpload(String key) async {
    await _ensurePendingUploadsLoaded();
    if (_pendingUploads.remove(key)) {
      await _persistPendingUploads();
    }
  }

  bool get _canAccessRemote =>
      authService.hasServerUrl &&
      authService.isUnlocked &&
      !authService.isStandaloneMode &&
      (authService.bearerToken?.isNotEmpty ?? false);

  Uri _mediaUri(String memberId, MemberMediaKind kind) {
    final baseUri = authService.buildEndpointUri('media.php');
    return baseUri.replace(
      queryParameters: {
        ...baseUri.queryParameters,
        'member_id': memberId,
        'kind': kind.name,
      },
    );
  }

  Future<File> _canonicalCacheFile(
    String memberId,
    MemberMediaKind kind,
  ) async {
    final dir = await _directoryProvider();
    final mediaDir = Directory('${dir.path}/member_media');
    if (!mediaDir.existsSync()) {
      await mediaDir.create(recursive: true);
    }
    final safeId = memberId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return File(
      '${mediaDir.path}/${safeId}_${kind.name}.${extensionForKind(kind)}',
    );
  }

  Future<String> saveMemberMedia({
    required String memberId,
    required MemberMediaKind kind,
    required Uint8List bytes,
    String? existingLocalPath,
  }) async {
    _memoryCache[_cacheKey(memberId, kind)] = bytes;

    String resolvedPath = canonicalMediaRef(memberId, kind);

    if (!authService.isWeb) {
      final canonicalFile = await _canonicalCacheFile(memberId, kind);
      await canonicalFile.writeAsBytes(bytes, flush: true);
      resolvedPath = canonicalFile.path;

      if (existingLocalPath != null &&
          existingLocalPath.isNotEmpty &&
          !existingLocalPath.startsWith('media://') &&
          existingLocalPath != canonicalFile.path) {
        final explicitFile = File(existingLocalPath);
        await explicitFile.parent.create(recursive: true);
        await explicitFile.writeAsBytes(bytes, flush: true);
        resolvedPath = explicitFile.path;
      }
    }

    if (_canAccessRemote) {
      try {
        await uploadMemberMedia(memberId: memberId, kind: kind, bytes: bytes);
        await _clearPendingUpload(_cacheKey(memberId, kind));
      } catch (e) {
        if (authService.isWeb) {
          rethrow;
        }
        await _markPendingUpload(_cacheKey(memberId, kind));
        debugPrint('Deferred media upload for $memberId/${kind.name}: $e');
      }
    } else if (!authService.isWeb && !authService.isStandaloneMode) {
      await _markPendingUpload(_cacheKey(memberId, kind));
    }

    return resolvedPath;
  }

  Future<void> uploadMemberMedia({
    required String memberId,
    required MemberMediaKind kind,
    required Uint8List bytes,
  }) async {
    final token = authService.bearerToken;
    if (!_canAccessRemote || token == null || token.isEmpty) {
      return;
    }
    final response = await _client.post(
      _mediaUri(memberId, kind),
      headers: {
        'Authorization': 'Bearer $token',
        'Content-Type': mimeTypeForKind(kind),
      },
      body: bytes,
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw MediaException(
        'Failed to upload ${kind.name} (HTTP ${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }
  }

  Future<Uint8List?> loadMemberMedia({
    required String memberId,
    required MemberMediaKind kind,
    String? localPathHint,
  }) async {
    final key = _cacheKey(memberId, kind);
    final inMemory = _memoryCache[key];
    if (inMemory != null) {
      return inMemory;
    }

    if (!authService.isWeb) {
      if (localPathHint != null &&
          localPathHint.isNotEmpty &&
          !localPathHint.startsWith('media://')) {
        try {
          final hintFile = File(localPathHint);
          if (hintFile.existsSync()) {
            final bytes = await hintFile.readAsBytes();
            _memoryCache[key] = bytes;
            return bytes;
          }
        } catch (_) {}
      }

      try {
        final canonicalFile = await _canonicalCacheFile(memberId, kind);
        if (canonicalFile.existsSync()) {
          final bytes = await canonicalFile.readAsBytes();
          _memoryCache[key] = bytes;
          return bytes;
        }
      } catch (_) {}
    }

    if (!_canAccessRemote) {
      return null;
    }

    final token = authService.bearerToken;
    if (token == null || token.isEmpty) {
      return null;
    }

    try {
      final response = await _client.get(
        _mediaUri(memberId, kind),
        headers: {'Authorization': 'Bearer $token'},
      );
      if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
        return null;
      }
      final bytes = response.bodyBytes;
      _memoryCache[key] = bytes;
      if (!authService.isWeb) {
        try {
          final canonicalFile = await _canonicalCacheFile(memberId, kind);
          await canonicalFile.writeAsBytes(bytes, flush: true);
        } catch (_) {}
      }
      return bytes;
    } catch (_) {
      return null;
    }
  }

  Future<void> flushPendingUploads() async {
    if (!_canAccessRemote) return;
    await _ensurePendingUploadsLoaded();
    if (_pendingUploads.isEmpty) return;
    for (final key in _pendingUploads.toList()) {
      final sep = key.lastIndexOf(':');
      if (sep <= 0) continue;
      final memberId = key.substring(0, sep);
      final kindName = key.substring(sep + 1);
      final kind = kindName == 'photo'
          ? MemberMediaKind.photo
          : MemberMediaKind.signature;
      final bytes = await loadMemberMedia(memberId: memberId, kind: kind);
      if (bytes != null) {
        try {
          await uploadMemberMedia(memberId: memberId, kind: kind, bytes: bytes);
          await _clearPendingUpload(key);
        } catch (_) {}
      }
    }
  }

  Future<void> uploadLocalFileIfPresent({
    required String memberId,
    required MemberMediaKind kind,
    required String? localPath,
  }) async {
    if (authService.isWeb || !_canAccessRemote) return;
    if (localPath == null || localPath.isEmpty || localPath.startsWith('media://')) {
      return;
    }
    try {
      final file = File(localPath);
      if (file.existsSync()) {
        final bytes = await file.readAsBytes();
        await uploadMemberMedia(memberId: memberId, kind: kind, bytes: bytes);
      }
    } catch (_) {}
  }
}

class MemberMediaImage extends StatefulWidget {
  final MediaService mediaService;
  final String memberId;
  final MemberMediaKind kind;
  final String? localPathHint;
  final Uint8List? preloadedBytes;
  final BoxFit fit;
  final double? height;
  final Widget fallback;

  const MemberMediaImage({
    super.key,
    required this.mediaService,
    required this.memberId,
    required this.kind,
    this.localPathHint,
    this.preloadedBytes,
    this.fit = BoxFit.contain,
    this.height,
    this.fallback = const Text('Image not found'),
  });

  @override
  State<MemberMediaImage> createState() => _MemberMediaImageState();
}

class _MemberMediaImageState extends State<MemberMediaImage> {
  Future<Uint8List?>? _loadFuture;

  @override
  void initState() {
    super.initState();
    _initLoad();
  }

  @override
  void didUpdateWidget(covariant MemberMediaImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.memberId != widget.memberId ||
        oldWidget.kind != widget.kind ||
        oldWidget.localPathHint != widget.localPathHint ||
        oldWidget.preloadedBytes != widget.preloadedBytes) {
      _initLoad();
    }
  }

  void _initLoad() {
    if (widget.preloadedBytes != null) {
      _loadFuture = Future.value(widget.preloadedBytes);
    } else if (widget.memberId.isEmpty &&
        (widget.localPathHint == null || widget.localPathHint!.isEmpty)) {
      _loadFuture = Future.value(null);
    } else {
      _loadFuture = widget.mediaService.loadMemberMedia(
        memberId: widget.memberId,
        kind: widget.kind,
        localPathHint: widget.localPathHint,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List?>(
      future: _loadFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting &&
            widget.preloadedBytes == null) {
          return SizedBox(
            height: widget.height ?? 48,
            child: const Center(child: CircularProgressIndicator(strokeWidth: 2)),
          );
        }
        final bytes = snapshot.data;
        if (bytes == null || bytes.isEmpty) {
          return widget.fallback;
        }
        return Image.memory(
          bytes,
          fit: widget.fit,
          height: widget.height,
          errorBuilder: (_, _, _) => widget.fallback,
        );
      },
    );
  }
}

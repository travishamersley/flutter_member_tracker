import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:local_auth/local_auth.dart';
import 'package:membership_tracker/services/supabase_auth_backend.dart';
import 'package:membership_tracker/services/supabase_config.dart';
import 'package:membership_tracker/services/web_browser.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

typedef BiometricAuthenticator = Future<bool> Function();
typedef WebUrlNavigator = void Function(String url);
typedef WebFragmentClearer = void Function();

class OidcProviderInfo {
  final String id;
  final String label;

  const OidcProviderInfo({required this.id, required this.label});

  factory OidcProviderInfo.fromJson(Map<String, dynamic> json) {
    return OidcProviderInfo(
      id: json['id']?.toString() ?? '',
      label: json['label']?.toString() ?? json['id']?.toString() ?? '',
    );
  }
}

class Role {
  static const Role admin = Role('Admin');
  static const Role member = Role('Member');

  final String name;

  const Role(this.name);

  factory Role.fromJson(dynamic json) {
    if (json is Role) return json;
    if (json is String) return Role(json);
    if (json is Map) return Role(json['name']?.toString() ?? '');
    return Role(json?.toString() ?? '');
  }

  String toJson() => name;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is Role && other.name == name);

  @override
  int get hashCode => name.hashCode;

  @override
  String toString() => name;
}

class UserAccount {
  final String id;
  final String username;
  final String? email;
  final String displayName;
  final List<Role> roles;
  final List<String> linkedMemberIds;

  const UserAccount({
    required this.id,
    required this.username,
    this.email,
    required this.displayName,
    required this.roles,
    this.linkedMemberIds = const [],
  });

  factory UserAccount.standaloneAdmin() => const UserAccount(
    id: 'local_standalone_admin',
    username: 'local_admin',
    displayName: 'Local Admin',
    roles: [Role.admin],
  );

  bool hasRole(Object role) {
    final targetName = role is Role ? role.name : role.toString();
    return roles.any((r) => r.name == targetName);
  }

  bool get isAdmin => hasRole(Role.admin);
  bool get isMember => hasRole(Role.member);

  factory UserAccount.fromJson(Map<String, dynamic> json) {
    final rawRoles = json['roles'];
    final parsedRoles = <Role>[];
    if (rawRoles is List) {
      for (final item in rawRoles) {
        final role = Role.fromJson(item);
        if (role.name.isNotEmpty) {
          parsedRoles.add(role);
        }
      }
    }

    final rawLinked = json['linkedMemberIds'];
    final parsedLinked = <String>[];
    if (rawLinked is List) {
      for (final item in rawLinked) {
        if (item != null) {
          parsedLinked.add(item.toString());
        }
      }
    }

    return UserAccount(
      id: (json['id'] ?? '').toString(),
      username: (json['username'] ?? '').toString(),
      email: json['email']?.toString(),
      displayName:
          (json['displayName'] ??
                  json['display_name'] ??
                  json['username'] ??
                  '')
              .toString(),
      roles: parsedRoles,
      linkedMemberIds: parsedLinked,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'username': username,
    'email': email,
    'displayName': displayName,
    'roles': roles.map((r) => r.toJson()).toList(),
    'linkedMemberIds': linkedMemberIds,
  };
}

class AuthException implements Exception {
  final String message;
  final int? statusCode;

  const AuthException(this.message, {this.statusCode});

  @override
  String toString() => message;
}

class AuthService extends ChangeNotifier {
  static const String serverUrlPrefsKey = 'auth_server_url';
  static const String bearerTokenPrefsKey = 'auth_bearer_token';
  static const String cachedUserPrefsKey = 'auth_cached_user';
  static const String cachedClubsPrefsKey = 'auth_cached_clubs';
  static const String activeClubIdPrefsKey = 'auth_active_club_id';

  final bool _isWeb;
  final Uri _webBaseUri;
  final http.Client _httpClient;
  final BiometricAuthenticator _biometricAuthenticator;
  final WebUrlNavigator _webUrlNavigator;
  final WebFragmentClearer _webFragmentClearer;
  final AuthBackend? _authBackend;
  StreamSubscription<AuthStateChange>? _sessionSubscription;
  int _sessionEpoch = 0;

  String _serverUrl = '';
  String? _bearerToken;
  UserAccount? _currentUser;
  bool _isUnlocked = false;
  bool _isStandaloneMode = false;
  bool _requiresMfaVerification = false;
  bool _mfaFactorsLoadFailed = false;
  String? _loadedFactorsForUserId;
  List<VerifiedTotpFactor> _verifiedTotpFactors = const [];
  List<ClubMembership> _clubMemberships = const [];
  String? _activeClubId;
  bool _clubMembershipsLoaded = false;
  bool _clubMembershipsLoadFailed = false;
  bool _isLoadingClubMemberships = false;
  String? _loadedMembershipsForUserId;
  ClubViewMode _activeViewMode = ClubViewMode.adminDashboard;
  String? _preferredClubSlug;
  String? _pendingJoinCode;
  String? lastError;

  AuthService({
    bool? isWeb,
    Uri? webBaseUri,
    http.Client? httpClient,
    BiometricAuthenticator? biometricAuthenticator,
    LocalAuthentication? localAuth,
    WebUrlNavigator? onNavigateWebUrl,
    WebFragmentClearer? onClearWebFragment,
    AuthBackend? authBackend,
    SupabaseConfig supabaseConfig = const SupabaseConfig(),
  }) : _isWeb = isWeb ?? kIsWeb,
       _webBaseUri = webBaseUri ?? Uri.base,
       _httpClient = httpClient ?? http.Client(),
       _webUrlNavigator = onNavigateWebUrl ?? defaultWebNavigateToUrl,
       _webFragmentClearer = onClearWebFragment ?? defaultClearWebUrlFragment,
       _authBackend = authBackend ?? _resolveDefaultBackend(supabaseConfig),
       _biometricAuthenticator =
           biometricAuthenticator ??
           (() => _defaultBiometricAuthenticate(
                 localAuth ?? LocalAuthentication(),
               )) {
    final clubParam = _webBaseUri.queryParameters['club']?.trim();
    if (clubParam != null && clubParam.isNotEmpty) {
      _preferredClubSlug = clubParam;
    }
    final joinParam = _webBaseUri.queryParameters['join']?.trim();
    if (joinParam != null && joinParam.isNotEmpty) {
      _pendingJoinCode = joinParam;
    }
  }

  static AuthBackend? _resolveDefaultBackend(SupabaseConfig config) {
    if (!config.isConfigured) return null;
    try {
      return SupabaseAuthBackend(sb.Supabase.instance.client);
    } catch (_) {
      return null;
    }
  }

  static Future<bool> _defaultBiometricAuthenticate(
    LocalAuthentication auth,
  ) async {
    try {
      final canCheckBiometrics = await auth.canCheckBiometrics;
      final canAuthenticate =
          canCheckBiometrics || await auth.isDeviceSupported();
      if (!canAuthenticate) {
        return true;
      }
      return await auth.authenticate(
        localizedReason: 'Please unlock Dojo Manager to access student data',
        options: const AuthenticationOptions(
          biometricOnly: false,
          useErrorDialogs: true,
          stickyAuth: true,
        ),
      );
    } on MissingPluginException {
      return true;
    } catch (e) {
      debugPrint('Auth Error: $e');
      return false;
    }
  }

  bool get isWeb => _isWeb;
  bool get isSupabaseConfigured => _authBackend != null;
  String get serverUrl => _serverUrl;
  bool get hasServerUrl => _serverUrl.trim().isNotEmpty;
  String? get bearerToken => _bearerToken;
  UserAccount? get currentUser => _currentUser;
  bool get isUnlocked => _isUnlocked;
  bool get isStandaloneMode => _isStandaloneMode;
  bool get requiresMfaVerification => _requiresMfaVerification;
  bool get mfaFactorsLoadFailed => _mfaFactorsLoadFailed;
  bool get requiresMfaEnrollment =>
      _requiresMfaVerification &&
      !_mfaFactorsLoadFailed &&
      _verifiedTotpFactors.isEmpty;
  List<VerifiedTotpFactor> get verifiedTotpFactors =>
      List.unmodifiable(_verifiedTotpFactors);
  List<ClubMembership> get clubMemberships =>
      List.unmodifiable(_clubMemberships);
  ClubMembership? get activeClub {
    if (_clubMemberships.isEmpty) return null;
    if (_activeClubId != null) {
      for (final club in _clubMemberships) {
        if (club.clubId == _activeClubId) return club;
      }
    }
    return _clubMemberships.first;
  }

  String? get activeClubId => activeClub?.clubId;
  bool get clubMembershipsLoaded => _clubMembershipsLoaded;
  bool get clubMembershipsLoadFailed => _clubMembershipsLoadFailed;
  bool get isLoadingClubMemberships => _isLoadingClubMemberships;
  bool get hasNoClubs =>
      isSupabaseConfigured &&
      !_isStandaloneMode &&
      _clubMembershipsLoaded &&
      _clubMemberships.isEmpty;
  bool get hasMultipleClubs => _clubMemberships.length > 1;
  bool get canSwitchViewMode => activeClub?.hasDualRoles == true;
  ClubViewMode get activeViewMode {
    final club = activeClub;
    if (club == null) {
      return (_currentUser?.isAdmin ?? false)
          ? ClubViewMode.adminDashboard
          : ClubViewMode.memberPortal;
    }
    if (club.hasDualRoles) {
      return _activeViewMode;
    }
    return club.isAdmin
        ? ClubViewMode.adminDashboard
        : ClubViewMode.memberPortal;
  }

  bool get isViewingAdminDashboard {
    if (!isSupabaseConfigured || _isStandaloneMode) {
      return _currentUser?.isAdmin ?? false;
    }
    final club = activeClub;
    if (club == null) {
      return _currentUser?.isAdmin ?? false;
    }
    return activeViewMode == ClubViewMode.adminDashboard;
  }

  String get userIdentifierForOnboarding {
    final user = _currentUser;
    if (user == null) return '';
    final email = user.email?.trim() ?? '';
    if (email.isNotEmpty) return email;
    return user.username.trim();
  }

  @override
  void dispose() {
    _sessionSubscription?.cancel();
    super.dispose();
  }

  static String _normalizeServerUrl(String raw) {
    var trimmed = raw.trim();
    while (trimmed.endsWith('/') && trimmed.length > 1) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  static Uri? _normalizeWebDirectoryUri(Uri baseUri) {
    if (baseUri.scheme != 'http' && baseUri.scheme != 'https') {
      return null;
    }
    var dirPath = baseUri.path;
    if (dirPath.isEmpty) {
      dirPath = '/';
    } else if (!dirPath.endsWith('/')) {
      final lastSegment = dirPath.split('/').last;
      if (lastSegment.contains('.')) {
        final idx = dirPath.lastIndexOf('/');
        dirPath = idx >= 0 ? dirPath.substring(0, idx + 1) : '/';
      } else {
        dirPath = '$dirPath/';
      }
    }
    return Uri(
      scheme: baseUri.scheme,
      userInfo: baseUri.userInfo.isEmpty ? null : baseUri.userInfo,
      host: baseUri.host,
      port: baseUri.hasPort ? baseUri.port : null,
      path: dirPath,
    );
  }

  static String defaultWebServerUrlForBase(Uri baseUri) {
    final dirUri = _normalizeWebDirectoryUri(baseUri);
    if (dirUri != null) {
      return dirUri.replace(path: '${dirUri.path}api').toString();
    }
    return 'api';
  }

  Uri get webBaseUri => _webBaseUri;

  Future<void> init() async {
    String? storedUrl;
    String? storedToken;
    String? storedUserRaw;
    String? storedClubsRaw;
    String? storedActiveClubId;
    try {
      final prefs = await SharedPreferences.getInstance();
      storedUrl = prefs.getString(serverUrlPrefsKey);
      storedToken = prefs.getString(bearerTokenPrefsKey);
      storedUserRaw = prefs.getString(cachedUserPrefsKey);
      storedClubsRaw = prefs.getString(cachedClubsPrefsKey);
      storedActiveClubId = prefs.getString(activeClubIdPrefsKey);
    } catch (_) {
      // SharedPreferences may not be initialized in pure unit tests without a mock; safe to ignore
    }

    if (_authBackend != null) {
      // On native, restore any cached UserAccount and Clubs first (staying locked behind
      // biometrics) so Roles and offline access survive cold starts and offline launches.
      if (!_isWeb &&
          storedToken != null &&
          storedToken.isNotEmpty &&
          storedUserRaw != null &&
          storedUserRaw.isNotEmpty) {
        _restoreCachedSession(storedToken, storedUserRaw);
        _restoreCachedClubs(storedClubsRaw, storedActiveClubId);
      }

      _sessionSubscription ??= _authBackend.onAuthStateChanged.listen((change) {
        _handleAuthStateChange(change);
      });

      final activeSession = _authBackend.currentSession;
      if (activeSession != null) {
        await _applyBackendSession(
          activeSession,
          unlockOnNative: false,
          fetchMfaFactors: true,
        );
        return;
      }

      notifyListeners();
      return;
    }

    if (_isWeb) {
      if (_serverUrl.isEmpty) {
        _serverUrl = defaultWebServerUrlForBase(_webBaseUri);
      }
    } else if (storedUrl != null && storedUrl.isNotEmpty) {
      _serverUrl = _normalizeServerUrl(storedUrl);
    } else {
      _serverUrl = '';
    }

    if (storedToken != null &&
        storedToken.isNotEmpty &&
        storedUserRaw != null &&
        storedUserRaw.isNotEmpty) {
      _restoreCachedSession(storedToken, storedUserRaw);
    }

    if (_isWeb) {
      await consumeWebOidcFragmentIfPresent();
    }

    notifyListeners();
  }

  void _restoreCachedSession(String storedToken, String storedUserRaw) {
    try {
      final decoded = jsonDecode(storedUserRaw);
      if (decoded is Map) {
        _bearerToken = storedToken;
        _currentUser = UserAccount.fromJson(
          Map<String, dynamic>.from(decoded),
        );
        _isStandaloneMode = false;
        // On Flutter Web, a valid cached session is immediately active;
        // on native devices, access is gated behind device biometrics / OS PIN
        // unless already unlocked in this process.
        _isUnlocked = _isUnlocked || _isWeb;
      }
    } catch (_) {}
  }

  void _restoreCachedClubs(String? storedClubsRaw, String? storedActiveClubId) {
    if (storedClubsRaw == null || storedClubsRaw.isEmpty) return;
    try {
      final decoded = jsonDecode(storedClubsRaw);
      if (decoded is List) {
        final parsed = <ClubMembership>[];
        for (final item in decoded) {
          if (item is Map) {
            parsed.add(
              ClubMembership.fromJson(Map<String, dynamic>.from(item)),
            );
          }
        }
        _clubMemberships = parsed;
        if (storedActiveClubId != null &&
            parsed.any((c) => c.clubId == storedActiveClubId)) {
          _activeClubId = storedActiveClubId;
        } else if (parsed.isNotEmpty) {
          _activeClubId = parsed.first.clubId;
        }
        if (parsed.isNotEmpty) {
          _clubMembershipsLoaded = true;
          _syncUserWithActiveClub();
        }
      }
    } catch (_) {}
  }

  void _syncUserWithActiveClub({UserAccount? baseUser}) {
    final source = baseUser ?? _currentUser;
    if (source == null) return;
    final club = activeClub;
    if (club == null) {
      _currentUser = UserAccount(
        id: source.id,
        username: source.username,
        email: source.email,
        displayName: source.displayName,
        roles: const [],
        linkedMemberIds: const [],
      );
      _activeViewMode = ClubViewMode.memberPortal;
      return;
    }

    _currentUser = UserAccount(
      id: source.id,
      username: source.username,
      email: source.email,
      displayName: source.displayName,
      roles: club.roles,
      linkedMemberIds: club.linkedMemberIds,
    );
    if (!club.hasDualRoles) {
      _activeViewMode = club.isAdmin
          ? ClubViewMode.adminDashboard
          : ClubViewMode.memberPortal;
    }
  }

  Future<void> _persistClubCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        cachedClubsPrefsKey,
        jsonEncode(_clubMemberships.map((c) => c.toJson()).toList()),
      );
      if (_activeClubId != null) {
        await prefs.setString(activeClubIdPrefsKey, _activeClubId!);
      } else {
        await prefs.remove(activeClubIdPrefsKey);
      }
      if (_currentUser != null) {
        await prefs.setString(
          cachedUserPrefsKey,
          jsonEncode(_currentUser!.toJson()),
        );
      }
    } catch (_) {}
  }

  UserAccount _userAccountFromSession(AuthSessionSnapshot session) {
    final existing = _currentUser;
    final preserveExistingRoles = existing != null && existing.id == session.userId;
    final email = session.email?.trim();
    final username = (email != null && email.isNotEmpty) ? email : session.userId;
    return UserAccount(
      id: session.userId,
      username: username,
      email: email,
      displayName: session.displayName.isNotEmpty ? session.displayName : username,
      roles: preserveExistingRoles ? existing.roles : const [Role.member],
      linkedMemberIds: preserveExistingRoles ? existing.linkedMemberIds : const [],
    );
  }

  Future<void> _handleAuthStateChange(AuthStateChange change) async {
    switch (change.event) {
      case AuthStateEventType.initialSession:
        if (change.session == null) {
          // On native offline launch, preserve the cached UserAccount for biometric unlock.
          return;
        }
        await _applyBackendSession(
          change.session,
          unlockOnNative: false,
          fetchMfaFactors: true,
        );
      case AuthStateEventType.signedOut:
        await _clearSignedOutSession(clearPrefs: true);
      case AuthStateEventType.signedIn:
      case AuthStateEventType.mfaChallengeVerified:
        await _applyBackendSession(
          change.session,
          unlockOnNative: true,
          fetchMfaFactors: true,
        );
      case AuthStateEventType.tokenRefreshed:
      case AuthStateEventType.userUpdated:
        await _applyBackendSession(
          change.session,
          unlockOnNative: false,
          fetchMfaFactors: false,
        );
    }
  }

  void _resetClubState({bool clearUrlIntent = false}) {
    _clubMemberships = const [];
    _activeClubId = null;
    _clubMembershipsLoaded = false;
    _clubMembershipsLoadFailed = false;
    _isLoadingClubMemberships = false;
    _loadedMembershipsForUserId = null;
    _activeViewMode = ClubViewMode.adminDashboard;
    if (clearUrlIntent) {
      _preferredClubSlug = null;
      _pendingJoinCode = null;
    }
  }

  Future<void> _activateClubMembership(
    ClubMembership club, {
    required ClubViewMode viewMode,
  }) async {
    _clubMemberships = [
      ..._clubMemberships.where((c) => c.clubId != club.clubId),
      club,
    ];
    _activeClubId = club.clubId;
    _clubMembershipsLoaded = true;
    _clubMembershipsLoadFailed = false;
    _loadedMembershipsForUserId = _currentUser?.id;
    _activeViewMode = viewMode;
    _syncUserWithActiveClub();
    await _persistClubCache();
    notifyListeners();
  }

  Future<void> _clearSignedOutSession({required bool clearPrefs}) async {
    _sessionEpoch++;
    _requiresMfaVerification = false;
    _mfaFactorsLoadFailed = false;
    _loadedFactorsForUserId = null;
    _verifiedTotpFactors = const [];
    _resetClubState(clearUrlIntent: clearPrefs);
    if (!_isStandaloneMode) {
      _bearerToken = null;
      _currentUser = null;
      _isUnlocked = false;
    }
    if (clearPrefs) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(bearerTokenPrefsKey);
        await prefs.remove(cachedUserPrefsKey);
        await prefs.remove(cachedClubsPrefsKey);
        await prefs.remove(activeClubIdPrefsKey);
      } catch (_) {}
    }
    notifyListeners();
  }

  Future<UserAccount?> _applyBackendSession(
    AuthSessionSnapshot? session, {
    required bool unlockOnNative,
    required bool fetchMfaFactors,
  }) async {
    final epoch = ++_sessionEpoch;
    if (session == null) {
      await _clearSignedOutSession(clearPrefs: false);
      return null;
    }

    final account = _userAccountFromSession(session);
    _currentUser = account;
    _isStandaloneMode = false;

    if (session.requiresTotpMfa) {
      _requiresMfaVerification = true;
      _bearerToken = null;
      _isUnlocked = false;
      final shouldFetch =
          fetchMfaFactors || _loadedFactorsForUserId != session.userId;
      if (shouldFetch && _authBackend != null) {
        try {
          final factors = await _authBackend.listVerifiedTotpFactors();
          if (epoch != _sessionEpoch) return _currentUser;
          _verifiedTotpFactors = factors;
          _mfaFactorsLoadFailed = false;
          _loadedFactorsForUserId = session.userId;
        } catch (e) {
          if (epoch != _sessionEpoch) return _currentUser;
          _mfaFactorsLoadFailed = true;
          lastError = 'Unable to load MFA status: $e';
        }
      }
      notifyListeners();
      return account;
    }

    _requiresMfaVerification = false;
    _mfaFactorsLoadFailed = false;
    _bearerToken = session.accessToken;
    if (_isWeb || unlockOnNative) {
      _isUnlocked = true;
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(bearerTokenPrefsKey, session.accessToken);
      await prefs.setString(cachedUserPrefsKey, jsonEncode(account.toJson()));
    } catch (_) {}

    notifyListeners();

    if (_isUnlocked &&
        (_loadedMembershipsForUserId != session.userId || !_clubMembershipsLoaded)) {
      await refreshClubMemberships(runEmailAutoLink: true);
      if (epoch != _sessionEpoch) return _currentUser;
    }

    return _currentUser;
  }

  Future<void> refreshClubMemberships({bool runEmailAutoLink = true}) async {
    final backend = _authBackend;
    if (backend == null ||
        _requiresMfaVerification ||
        _isStandaloneMode ||
        _currentUser == null) {
      return;
    }

    final epoch = _sessionEpoch;
    _isLoadingClubMemberships = true;
    _clubMembershipsLoadFailed = false;
    lastError = null;
    notifyListeners();

    try {
      if (runEmailAutoLink) {
        try {
          await backend.linkMyMembersByEmail();
        } catch (e) {
          // Non-fatal: still load existing club memberships
          lastError = e.toString();
        }
        if (epoch != _sessionEpoch) return;
      }

      final pendingCode = _pendingJoinCode;
      if (pendingCode != null && pendingCode.isNotEmpty) {
        _pendingJoinCode = null;
        try {
          final joined = await backend.joinClubByCode(pendingCode);
          if (epoch != _sessionEpoch) return;
          _activeClubId = joined.clubId;
        } catch (e) {
          lastError = e.toString();
        }
      }

      final result = await backend.getMyClubMemberships();
      if (epoch != _sessionEpoch) return;

      final previousClubId = _activeClubId;
      _clubMemberships = result.clubs;
      _loadedMembershipsForUserId = _currentUser?.id;
      _clubMembershipsLoaded = true;

      if (_preferredClubSlug != null && _preferredClubSlug!.isNotEmpty) {
        final targetSlug = _preferredClubSlug!.toLowerCase();
        for (final club in _clubMemberships) {
          if (club.clubSlug.toLowerCase() == targetSlug) {
            _activeClubId = club.clubId;
            _preferredClubSlug = null;
            break;
          }
        }
      }

      if (_activeClubId == null ||
          !_clubMemberships.any((c) => c.clubId == _activeClubId)) {
        _activeClubId =
            _clubMemberships.isNotEmpty ? _clubMemberships.first.clubId : null;
      }

      if (_activeClubId != previousClubId) {
        final nextClub = activeClub;
        _activeViewMode = (nextClub != null && nextClub.isAdmin)
            ? ClubViewMode.adminDashboard
            : ClubViewMode.memberPortal;
      }

      final mergedUser = UserAccount(
        id: result.user.id.isNotEmpty ? result.user.id : _currentUser!.id,
        username: result.user.username.isNotEmpty
            ? result.user.username
            : _currentUser!.username,
        email: (result.user.email != null && result.user.email!.isNotEmpty)
            ? result.user.email
            : _currentUser!.email,
        displayName: result.user.displayName.isNotEmpty
            ? result.user.displayName
            : _currentUser!.displayName,
        roles: const [],
        linkedMemberIds: const [],
      );
      _syncUserWithActiveClub(baseUser: mergedUser);
      _clubMembershipsLoadFailed = false;
      await _persistClubCache();
    } catch (e) {
      if (epoch != _sessionEpoch) return;
      if (_clubMemberships.isEmpty) {
        _clubMembershipsLoadFailed = true;
      }
      lastError = e.toString();
    } finally {
      if (epoch == _sessionEpoch) {
        _isLoadingClubMemberships = false;
        notifyListeners();
      }
    }
  }

  Future<ClubMembership> createClub({
    required String name,
    String? slug,
  }) async {
    return _runBackendAuthAction((backend) async {
      final created = await backend.createClub(name: name, slug: slug);
      await _activateClubMembership(
        created,
        viewMode: ClubViewMode.adminDashboard,
      );
      return created;
    });
  }

  Future<ClubMembership> joinClubByCode(String joinCode) async {
    return _runBackendAuthAction((backend) async {
      final joined = await backend.joinClubByCode(joinCode);
      await _activateClubMembership(
        joined,
        viewMode: joined.isAdmin
            ? ClubViewMode.adminDashboard
            : ClubViewMode.memberPortal,
      );
      return joined;
    });
  }

  Future<void> selectClub(String clubId) async {
    if (!_clubMemberships.any((c) => c.clubId == clubId)) return;
    if (_activeClubId == clubId) return;
    _activeClubId = clubId;
    final selected = activeClub;
    _activeViewMode = (selected != null && selected.isAdmin)
        ? ClubViewMode.adminDashboard
        : ClubViewMode.memberPortal;
    _syncUserWithActiveClub();
    await _persistClubCache();
    notifyListeners();
  }

  void setActiveViewMode(ClubViewMode mode) {
    if (!canSwitchViewMode) return;
    if (_activeViewMode == mode) return;
    _activeViewMode = mode;
    notifyListeners();
  }

  Future<void> refreshMfaStatus() async {
    final backend = _authBackend;
    final session = backend?.currentSession;
    if (backend == null || session == null) return;
    _loadedFactorsForUserId = null;
    lastError = null;
    await _applyBackendSession(
      session,
      unlockOnNative: false,
      fetchMfaFactors: true,
    );
  }

  String _supabaseOAuthRedirectUrl() {
    if (!_isWeb) {
      return 'dojo://login-callback';
    }
    final baseDir = _normalizeWebDirectoryUri(_webBaseUri);
    if (baseDir == null) return '/dojo/';
    final preservedParams = <String, String>{};
    if (_preferredClubSlug != null && _preferredClubSlug!.isNotEmpty) {
      preservedParams['club'] = _preferredClubSlug!;
    }
    if (_pendingJoinCode != null && _pendingJoinCode!.isNotEmpty) {
      preservedParams['join'] = _pendingJoinCode!;
    }
    if (preservedParams.isEmpty) {
      return baseDir.toString();
    }
    return baseDir.replace(queryParameters: preservedParams).toString();
  }

  Future<T> _runBackendAuthAction<T>(
    Future<T> Function(AuthBackend backend) action,
  ) async {
    final backend = _authBackend;
    if (backend == null) {
      throw const AuthException('Supabase Auth is not configured.');
    }
    lastError = null;
    try {
      return await action(backend);
    } on AuthException catch (e) {
      lastError = e.message;
      notifyListeners();
      rethrow;
    } catch (e) {
      lastError = e.toString();
      notifyListeners();
      throw AuthException(e.toString());
    }
  }

  Future<UserAccount> signInWithEmailPassword({
    required String email,
    required String password,
  }) async {
    if (_authBackend == null) {
      return login(username: email, password: password);
    }
    return _runBackendAuthAction((backend) async {
      final session = await backend.signInWithPassword(
        email: email.trim(),
        password: password,
      );
      final account = await _applyBackendSession(
        session,
        unlockOnNative: true,
        fetchMfaFactors: true,
      );
      return account!;
    });
  }

  Future<AuthSignUpResult> signUpWithEmailPassword({
    required String email,
    required String password,
    String? displayName,
  }) => _runBackendAuthAction((backend) async {
    final result = await backend.signUp(
      email: email.trim(),
      password: password,
      displayName: displayName,
    );
    if (result.session != null) {
      await _applyBackendSession(
        result.session,
        unlockOnNative: true,
        fetchMfaFactors: true,
      );
    }
    return result;
  });

  Future<void> signInWithOidcProvider(OidcProviderId provider) =>
      _runBackendAuthAction((backend) async {
        await backend.signInWithOAuth(
          provider: provider,
          redirectTo: _supabaseOAuthRedirectUrl(),
        );
      });

  Future<TotpEnrollmentData> enrollTotpMfa({
    String friendlyName = 'Dojo Manager Authenticator',
  }) => _runBackendAuthAction(
    (backend) => backend.enrollTotp(friendlyName: friendlyName),
  );

  Future<void> verifyTotpMfa({
    required String factorId,
    required String code,
  }) => _runBackendAuthAction((backend) async {
    final promoted = await backend.verifyTotp(
      factorId: factorId,
      code: code.trim(),
    );
    await _applyBackendSession(
      promoted,
      unlockOnNative: true,
      fetchMfaFactors: false,
    );
  });

  Future<bool> unlockStandaloneLocalAdmin() async {
    if (_isWeb) return false;
    final authenticated = await _biometricAuthenticator();
    if (authenticated) {
      await enterStandaloneAdminMode();
    }
    return authenticated;
  }

  Future<bool> unlockWithBiometrics() async {
    if (_requiresMfaVerification) {
      return false;
    }
    if (_currentUser == null && (!_isWeb && !hasServerUrl && !isSupabaseConfigured)) {
      return unlockStandaloneLocalAdmin();
    }

    if (_currentUser == null) {
      return false;
    }

    final authenticated = await _biometricAuthenticator();
    if (authenticated) {
      _isUnlocked = true;
      notifyListeners();
      if (_authBackend != null &&
          !_isStandaloneMode &&
          _authBackend.currentSession != null &&
          (_loadedMembershipsForUserId != _currentUser?.id ||
              !_clubMembershipsLoaded)) {
        await refreshClubMemberships(runEmailAutoLink: true);
      }
    }
    return authenticated;
  }

  Future<void> enterStandaloneAdminMode() async {
    _currentUser = UserAccount.standaloneAdmin();
    _bearerToken = null;
    _isStandaloneMode = true;
    _requiresMfaVerification = false;
    _verifiedTotpFactors = const [];
    _resetClubState(clearUrlIntent: false);
    _isUnlocked = true;
    notifyListeners();
  }

  void lock() {
    _isUnlocked = false;
    if (_isStandaloneMode) {
      _currentUser = null;
      _isStandaloneMode = false;
    }
    notifyListeners();
  }

  Future<void> logout() async {
    if (_authBackend != null) {
      await _authBackend.signOut();
    } else {
      final tokenToRevoke = _bearerToken;
      if (tokenToRevoke != null && tokenToRevoke.isNotEmpty && hasServerUrl) {
        try {
          final uri = buildEndpointUri('auth.php');
          await _httpClient.post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $tokenToRevoke',
            },
            body: jsonEncode({'action': 'logout'}),
          );
        } catch (_) {}
      }
    }

    _bearerToken = null;
    _currentUser = null;
    _isUnlocked = false;
    _isStandaloneMode = false;
    _requiresMfaVerification = false;
    _verifiedTotpFactors = const [];
    _resetClubState(clearUrlIntent: true);
    lastError = null;

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(bearerTokenPrefsKey);
      await prefs.remove(cachedUserPrefsKey);
      await prefs.remove(cachedClubsPrefsKey);
      await prefs.remove(activeClubIdPrefsKey);
    } catch (_) {}

    notifyListeners();
  }

  Future<void> setServerUrl(String url) async {
    _serverUrl = _normalizeServerUrl(url);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(serverUrlPrefsKey, _serverUrl);
    } catch (_) {}
    notifyListeners();
  }

  Uri buildEndpointUri(String endpoint) {
    final base = _serverUrl.isNotEmpty
        ? _serverUrl
        : (_isWeb ? defaultWebServerUrlForBase(_webBaseUri) : '');
    if (base.isEmpty) {
      throw const AuthException('Server URL is not configured.');
    }
    final cleanEndpoint =
        endpoint.startsWith('/') ? endpoint.substring(1) : endpoint;
    return Uri.parse('$base/$cleanEndpoint');
  }

  Future<UserAccount> login({
    required String username,
    required String password,
    String? serverUrl,
  }) async {
    lastError = null;
    if (serverUrl != null) {
      await setServerUrl(serverUrl);
    }
    if (!hasServerUrl) {
      lastError = 'Server URL is required to sign in.';
      notifyListeners();
      throw const AuthException('Server URL is required to sign in.');
    }

    final uri = buildEndpointUri('auth.php');
    http.Response response;
    try {
      response = await _httpClient.post(
        uri,
        headers: const {'Content-Type': 'application/json'},
        body: jsonEncode({
          'username': username.trim(),
          'password': password,
        }),
      );
    } catch (e) {
      lastError = 'Unable to reach server: $e';
      notifyListeners();
      throw AuthException('Unable to reach server: $e');
    }

    return _decodeAuthResponseAndPersist(response);
  }

  Future<UserAccount> _decodeAuthResponseAndPersist(http.Response response) async {
    Map<String, dynamic> decoded = {};
    try {
      final raw = jsonDecode(response.body);
      if (raw is Map<String, dynamic>) {
        decoded = raw;
      } else if (raw is Map) {
        decoded = Map<String, dynamic>.from(raw);
      }
    } catch (_) {}

    if (response.statusCode != 200) {
      final errorMsg =
          decoded['error']?.toString() ??
          'Authentication failed (HTTP ${response.statusCode}).';
      lastError = errorMsg;
      notifyListeners();
      throw AuthException(errorMsg, statusCode: response.statusCode);
    }

    final token = decoded['token']?.toString() ?? '';
    final userMap = decoded['user'];
    if (token.isEmpty || userMap is! Map) {
      const msg = 'Invalid authentication response from server.';
      lastError = msg;
      notifyListeners();
      throw const AuthException(msg);
    }

    final account = UserAccount.fromJson(Map<String, dynamic>.from(userMap));
    _bearerToken = token;
    _currentUser = account;
    _isUnlocked = true;
    _isStandaloneMode = false;

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(bearerTokenPrefsKey, token);
      await prefs.setString(cachedUserPrefsKey, jsonEncode(account.toJson()));
    } catch (_) {}

    notifyListeners();
    return account;
  }

  Future<List<OidcProviderInfo>> fetchOidcProviders({String? serverUrl}) async {
    if (serverUrl != null) {
      await setServerUrl(serverUrl);
    }
    if (!hasServerUrl) {
      return [];
    }
    final baseUri = buildEndpointUri('oidc.php');
    final uri = baseUri.replace(
      queryParameters: {...baseUri.queryParameters, 'action': 'providers'},
    );
    try {
      final response = await _httpClient.get(uri);
      if (response.statusCode != 200) {
        return [];
      }
      final decoded = jsonDecode(response.body);
      if (decoded is! Map || decoded['providers'] is! List) {
        return [];
      }
      return (decoded['providers'] as List)
          .whereType<Map>()
          .map((p) => OidcProviderInfo.fromJson(Map<String, dynamic>.from(p)))
          .where((p) => p.id.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> startWebOidcRedirect(String providerId) async {
    final oidcEndpoint = buildEndpointUri('oidc.php');
    final callbackUri = oidcEndpoint.replace(
      queryParameters: {
        ...oidcEndpoint.queryParameters,
        'action': 'callback',
        'provider': providerId,
      },
    );
    final returnTo =
        (_webBaseUri.scheme == 'http' || _webBaseUri.scheme == 'https')
        ? _webBaseUri.replace(query: null, fragment: null).toString()
        : null;
    final authUri = await buildOidcAuthorizeUrl(
      provider: providerId,
      redirectUri: callbackUri.toString(),
      returnTo: returnTo,
    );
    _webUrlNavigator(authUri.toString());
  }

  Future<UserAccount?> consumeWebOidcFragmentIfPresent() async {
    if (!_isWeb) return null;
    var fragment = _webBaseUri.fragment.trim();
    if (fragment.isEmpty) return null;
    if (fragment.startsWith('?')) {
      fragment = fragment.substring(1);
    }
    if (!fragment.contains('oidc_ticket=') &&
        !fragment.contains('oidc_error=')) {
      return null;
    }

    final params = Uri.splitQueryString(fragment);
    final oidcError = params['oidc_error']?.trim() ?? '';
    if (oidcError.isNotEmpty) {
      lastError = oidcError;
      _webFragmentClearer();
      notifyListeners();
      return null;
    }

    final ticket = params['oidc_ticket']?.trim() ?? '';
    if (ticket.isEmpty) {
      return null;
    }

    try {
      return await completeOidcTicketLogin(ticket: ticket);
    } catch (_) {
      return null;
    } finally {
      _webFragmentClearer();
    }
  }

  Future<UserAccount> completeOidcTicketLogin({
    required String ticket,
  }) async {
    lastError = null;
    if (!hasServerUrl) {
      const msg = 'Server URL is required for OIDC sign in.';
      lastError = msg;
      notifyListeners();
      throw const AuthException(msg);
    }

    final uri = buildEndpointUri('oidc.php');
    http.Response response;
    try {
      response = await _httpClient.post(
        uri,
        headers: const {'Content-Type': 'application/json'},
        body: jsonEncode({
          'action': 'exchange_ticket',
          'ticket': ticket,
        }),
      );
    } catch (e) {
      lastError = 'Unable to reach server: $e';
      notifyListeners();
      throw AuthException('Unable to reach server: $e');
    }

    return _decodeAuthResponseAndPersist(response);
  }

  Future<Uri> buildOidcAuthorizeUrl({
    required String provider,
    required String redirectUri,
    String? returnTo,
  }) async {
    final baseUri = buildEndpointUri('oidc.php');
    final uri = baseUri.replace(
      queryParameters: {
        ...baseUri.queryParameters,
        'action': 'authorize',
        'provider': provider,
        'redirect_uri': redirectUri,
        if (returnTo != null && returnTo.isNotEmpty) 'return_to': returnTo,
      },
    );
    final response = await _httpClient.get(uri);
    if (response.statusCode != 200) {
      throw AuthException(
        'Failed to start OIDC flow (HTTP ${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }
    final decoded = jsonDecode(response.body);
    final urlStr = (decoded is Map ? decoded['authorizeUrl']?.toString() : null) ?? '';
    if (urlStr.isEmpty) {
      throw const AuthException('Server returned an empty OIDC authorizeUrl.');
    }
    return Uri.parse(urlStr);
  }

  Future<UserAccount> completeOidcLogin({
    required String provider,
    String? idToken,
    String? code,
    String? redirectUri,
    String? state,
    String? serverUrl,
  }) async {
    lastError = null;
    if (serverUrl != null) {
      await setServerUrl(serverUrl);
    }
    if (!hasServerUrl) {
      lastError = 'Server URL is required for OIDC sign in.';
      notifyListeners();
      throw const AuthException('Server URL is required for OIDC sign in.');
    }

    final uri = buildEndpointUri('oidc.php');
    http.Response response;
    try {
      response = await _httpClient.post(
        uri,
        headers: const {'Content-Type': 'application/json'},
        body: jsonEncode({
          'provider': provider,
          if (idToken != null && idToken.isNotEmpty) 'id_token': idToken,
          if (code != null && code.isNotEmpty) 'code': code,
          if (redirectUri != null && redirectUri.isNotEmpty)
            'redirect_uri': redirectUri,
          if (state != null && state.isNotEmpty) 'state': state,
        }),
      );
    } catch (e) {
      lastError = 'Unable to reach server: $e';
      notifyListeners();
      throw AuthException('Unable to reach server: $e');
    }

    return _decodeAuthResponseAndPersist(response);
  }

  Future<UserAccount?> refreshCurrentUser() async {
    final token = _bearerToken;
    if (!hasServerUrl || token == null || token.isEmpty) {
      return _currentUser;
    }
    try {
      final uri = buildEndpointUri('auth.php');
      final response = await _httpClient.get(
        uri,
        headers: {'Authorization': 'Bearer $token'},
      );
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['user'] is Map) {
          final account = UserAccount.fromJson(
            Map<String, dynamic>.from(decoded['user'] as Map),
          );
          _currentUser = account;
          try {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString(
              cachedUserPrefsKey,
              jsonEncode(account.toJson()),
            );
          } catch (_) {}
          notifyListeners();
          return account;
        }
      }
    } catch (_) {}
    return _currentUser;
  }

  Future<void> addLinkedMemberId(String memberId) async {
    final user = _currentUser;
    if (user == null || memberId.isEmpty) return;
    if (user.linkedMemberIds.contains(memberId)) return;
    final updated = UserAccount(
      id: user.id,
      username: user.username,
      email: user.email,
      displayName: user.displayName,
      roles: user.roles,
      linkedMemberIds: [...user.linkedMemberIds, memberId],
    );
    _currentUser = updated;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(cachedUserPrefsKey, jsonEncode(updated.toJson()));
    } catch (_) {}
    notifyListeners();
  }

  Map<String, dynamic> _decodeJsonMapResponse(
    http.Response response,
    String fallbackError,
  ) {
    Map<String, dynamic> decoded = {};
    try {
      final raw = jsonDecode(response.body);
      if (raw is Map) {
        decoded = Map<String, dynamic>.from(raw);
      }
    } catch (_) {}

    if (response.statusCode != 200) {
      throw AuthException(
        decoded['error']?.toString() ??
            '$fallbackError (HTTP ${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }
    return decoded;
  }

  String _requireActiveClubId() {
    final clubId = activeClubId;
    if (clubId == null || clubId.isEmpty) {
      throw const AuthException('An active Club is required.');
    }
    return clubId;
  }

  Future<UserDirectoryResult> fetchUserDirectory() async {
    if (_authBackend != null) {
      final clubId = _requireActiveClubId();
      return _runBackendAuthAction((backend) => backend.listClubUsers(clubId));
    }

    final token = _bearerToken;
    if (!hasServerUrl || token == null || token.isEmpty) {
      throw const AuthException('Admin server session required.');
    }
    final uri = buildEndpointUri('users.php');
    final response = await _httpClient.get(
      uri,
      headers: {'Authorization': 'Bearer $token'},
    );
    final decoded = _decodeJsonMapResponse(
      response,
      'Failed to load user accounts',
    );

    final users = (decoded['users'] as List? ?? [])
        .whereType<Map>()
        .map((u) => UserAccount.fromJson(Map<String, dynamic>.from(u)))
        .toList();
    final roles = (decoded['roles'] as List? ?? ['Admin', 'Member'])
        .map((r) => Role.fromJson(r))
        .where((r) => r.name.isNotEmpty)
        .toList();

    return UserDirectoryResult(users: users, availableRoles: roles);
  }

  Future<UserAccount> addUserToClubByIdentifier({
    required String identifier,
    List<String> roles = const ['Member'],
    List<String> linkedMemberIds = const [],
  }) async {
    final clubId = _requireActiveClubId();
    return _runBackendAuthAction(
      (backend) => backend.addUserToClubByIdentifier(
        clubId: clubId,
        identifier: identifier,
        roles: roles,
        linkedMemberIds: linkedMemberIds,
      ),
    );
  }

  Future<String> rotateActiveClubJoinCode() async {
    final clubId = _requireActiveClubId();
    return _runBackendAuthAction((backend) async {
      final newCode = await backend.rotateClubJoinCode(clubId);
      _clubMemberships = _clubMemberships
          .map((c) => c.clubId == clubId ? c.copyWith(joinCode: newCode) : c)
          .toList();
      await _persistClubCache();
      notifyListeners();
      return newCode;
    });
  }

  String? buildActiveClubInviteLink() {
    final code = activeClub?.joinCode?.trim();
    if (code == null || code.isEmpty) return null;
    final dirUri = _normalizeWebDirectoryUri(_webBaseUri);
    if (dirUri == null) return null;
    return dirUri.replace(queryParameters: {'join': code}).toString();
  }

  Future<UserAccount> updateUserAccess({
    required String userId,
    required List<String> roles,
    required List<String> linkedMemberIds,
  }) async {
    if (_authBackend != null) {
      final clubId = _requireActiveClubId();
      final updated = await _runBackendAuthAction(
        (backend) => backend.updateClubUserAccess(
          clubId: clubId,
          userId: userId,
          roles: roles,
          linkedMemberIds: linkedMemberIds,
        ),
      );
      if (_currentUser?.id == updated.id) {
        _clubMemberships = _clubMemberships
            .map(
              (c) => c.clubId == clubId
                  ? c.copyWith(
                      roles: updated.roles,
                      linkedMemberIds: updated.linkedMemberIds,
                    )
                  : c,
            )
            .toList();
        _syncUserWithActiveClub();
        await _persistClubCache();
        notifyListeners();
      }
      return updated;
    }

    final token = _bearerToken;
    if (!hasServerUrl || token == null || token.isEmpty) {
      throw const AuthException('Admin server session required.');
    }
    final uri = buildEndpointUri('users.php');
    final response = await _httpClient.post(
      uri,
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: jsonEncode({
        'userId': userId,
        'roles': roles,
        'linkedMemberIds': linkedMemberIds,
      }),
    );

    final decoded = _decodeJsonMapResponse(
      response,
      'Failed to update user access',
    );
    if (decoded['user'] is! Map) {
      throw AuthException(
        'Failed to update user access (HTTP ${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }

    final updated = UserAccount.fromJson(
      Map<String, dynamic>.from(decoded['user'] as Map),
    );
    if (_currentUser?.id == updated.id) {
      _currentUser = updated;
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(cachedUserPrefsKey, jsonEncode(updated.toJson()));
      } catch (_) {}
      notifyListeners();
    }
    return updated;
  }
}

class UserDirectoryResult {
  final List<UserAccount> users;
  final List<Role> availableRoles;

  const UserDirectoryResult({
    required this.users,
    required this.availableRoles,
  });
}

import 'package:membership_tracker/services/auth_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

enum OidcProviderId {
  google('google', 'Google'),
  apple('apple', 'Apple'),
  facebook('facebook', 'Facebook');

  final String id;
  final String label;

  const OidcProviderId(this.id, this.label);

  static OidcProviderId? fromId(String raw) {
    final normalized = raw.trim().toLowerCase();
    for (final value in OidcProviderId.values) {
      if (value.id == normalized) return value;
    }
    return null;
  }
}

enum MfaAssuranceLevel { aal1, aal2 }

enum AuthStateEventType {
  initialSession,
  signedIn,
  signedOut,
  tokenRefreshed,
  userUpdated,
  mfaChallengeVerified,
}

class AuthStateChange {
  final AuthStateEventType event;
  final AuthSessionSnapshot? session;

  const AuthStateChange({
    required this.event,
    required this.session,
  });
}

class AuthSessionSnapshot {
  final String accessToken;
  final String userId;
  final String? email;
  final String displayName;
  final String provider;
  final List<String> amrMethods;
  final MfaAssuranceLevel assuranceLevel;

  const AuthSessionSnapshot({
    required this.accessToken,
    required this.userId,
    required this.email,
    required this.displayName,
    required this.provider,
    required this.amrMethods,
    required this.assuranceLevel,
  });

  /// Mirrors Postgres `public.auth_satisfies_mfa()`:
  /// - `aal2` always satisfies MFA.
  /// - Otherwise, active session AMR must prove an OAuth/SSO sign-in without password/OTP/magiclink,
  ///   or (if AMR is absent) primary provider must be non-email.
  bool get satisfiesMfa {
    if (assuranceLevel == MfaAssuranceLevel.aal2) {
      return true;
    }
    if (amrMethods.isNotEmpty) {
      final hasOAuth = amrMethods.any(
        (m) => m == 'oauth' || m == 'sso/saml',
      );
      final hasEmailMethod = amrMethods.any(
        (m) => m == 'password' || m == 'otp' || m == 'magiclink',
      );
      return hasOAuth && !hasEmailMethod;
    }
    final normalizedProvider = provider.trim().toLowerCase();
    return normalizedProvider.isNotEmpty && normalizedProvider != 'email';
  }

  bool get requiresTotpMfa => !satisfiesMfa;
}

class AuthSignUpResult {
  final AuthSessionSnapshot? session;
  final bool requiresEmailConfirmation;

  const AuthSignUpResult({
    required this.session,
    required this.requiresEmailConfirmation,
  });
}

class VerifiedTotpFactor {
  final String id;
  final String friendlyName;

  const VerifiedTotpFactor({
    required this.id,
    required this.friendlyName,
  });
}

class TotpEnrollmentData {
  final String factorId;
  final String secret;
  final String uri;
  final String qrCodeSvg;

  const TotpEnrollmentData({
    required this.factorId,
    required this.secret,
    required this.uri,
    required this.qrCodeSvg,
  });
}

abstract interface class AuthBackend {
  AuthSessionSnapshot? get currentSession;

  Stream<AuthStateChange> get onAuthStateChanged;

  Future<AuthSessionSnapshot> signInWithPassword({
    required String email,
    required String password,
  });

  Future<AuthSignUpResult> signUp({
    required String email,
    required String password,
    String? displayName,
  });

  Future<void> signInWithOAuth({
    required OidcProviderId provider,
    required String redirectTo,
  });

  Future<void> signOut();

  Future<List<VerifiedTotpFactor>> listVerifiedTotpFactors();

  Future<TotpEnrollmentData> enrollTotp({String? friendlyName});

  Future<AuthSessionSnapshot> verifyTotp({
    required String factorId,
    required String code,
  });
}

class SupabaseAuthBackend implements AuthBackend {
  final sb.SupabaseClient _client;

  SupabaseAuthBackend(this._client);

  static sb.OAuthProvider _toSupabaseProvider(OidcProviderId provider) {
    switch (provider) {
      case OidcProviderId.google:
        return sb.OAuthProvider.google;
      case OidcProviderId.apple:
        return sb.OAuthProvider.apple;
      case OidcProviderId.facebook:
        return sb.OAuthProvider.facebook;
    }
  }

  static AuthStateEventType _mapEvent(sb.AuthChangeEvent event) {
    switch (event) {
      case sb.AuthChangeEvent.initialSession:
        return AuthStateEventType.initialSession;
      case sb.AuthChangeEvent.signedIn:
        return AuthStateEventType.signedIn;
      case sb.AuthChangeEvent.signedOut:
        return AuthStateEventType.signedOut;
      case sb.AuthChangeEvent.tokenRefreshed:
        return AuthStateEventType.tokenRefreshed;
      case sb.AuthChangeEvent.mfaChallengeVerified:
        return AuthStateEventType.mfaChallengeVerified;
      default:
        return AuthStateEventType.userUpdated;
    }
  }

  Future<T> _guardAuth<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on sb.AuthException catch (e) {
      throw AuthException(
        e.message,
        statusCode: int.tryParse(e.statusCode ?? ''),
      );
    }
  }

  AuthSessionSnapshot? _snapshotFromSession(sb.Session? session) {
    if (session == null) return null;
    final user = session.user;
    final aalInfo = _client.auth.mfa.getAuthenticatorAssuranceLevel();
    final currentLevel =
        aalInfo.currentLevel == sb.AuthenticatorAssuranceLevels.aal2
        ? MfaAssuranceLevel.aal2
        : MfaAssuranceLevel.aal1;
    final amr = aalInfo.currentAuthenticationMethods
        .map((e) => e.method.code)
        .toList();
    final provider = user.appMetadata['provider']?.toString() ?? 'email';
    final displayName =
        user.userMetadata?['full_name']?.toString() ??
        user.userMetadata?['name']?.toString() ??
        user.email ??
        '';
    return AuthSessionSnapshot(
      accessToken: session.accessToken,
      userId: user.id,
      email: user.email,
      displayName: displayName.trim(),
      provider: provider,
      amrMethods: amr,
      assuranceLevel: currentLevel,
    );
  }

  @override
  AuthSessionSnapshot? get currentSession =>
      _snapshotFromSession(_client.auth.currentSession);

  @override
  Stream<AuthStateChange> get onAuthStateChanged => _client
      .auth
      .onAuthStateChange
      .map(
        (state) => AuthStateChange(
          event: _mapEvent(state.event),
          session: _snapshotFromSession(state.session),
        ),
      );

  @override
  Future<AuthSessionSnapshot> signInWithPassword({
    required String email,
    required String password,
  }) => _guardAuth(() async {
    final response = await _client.auth.signInWithPassword(
      email: email.trim(),
      password: password,
    );
    final snapshot = _snapshotFromSession(response.session);
    if (snapshot == null) {
      throw const AuthException('Sign in did not return an active session.');
    }
    return snapshot;
  });

  @override
  Future<AuthSignUpResult> signUp({
    required String email,
    required String password,
    String? displayName,
  }) => _guardAuth(() async {
    final cleanName = displayName?.trim() ?? '';
    final response = await _client.auth.signUp(
      email: email.trim(),
      password: password,
      data: cleanName.isNotEmpty ? {'full_name': cleanName} : null,
    );
    final snapshot = _snapshotFromSession(response.session);
    return AuthSignUpResult(
      session: snapshot,
      requiresEmailConfirmation: snapshot == null,
    );
  });

  @override
  Future<void> signInWithOAuth({
    required OidcProviderId provider,
    required String redirectTo,
  }) => _guardAuth(() async {
    await _client.auth.signInWithOAuth(
      _toSupabaseProvider(provider),
      redirectTo: redirectTo,
    );
  });

  @override
  Future<void> signOut() async {
    try {
      await _client.auth.signOut();
    } catch (_) {}
  }

  @override
  Future<List<VerifiedTotpFactor>> listVerifiedTotpFactors() =>
      _guardAuth(() async {
        // Prefer factors already attached to the current user to avoid
        // triggering refreshSession() -> tokenRefreshed loops inside gotrue.
        final cachedFactors = _client.auth.currentUser?.factors;
        if (cachedFactors != null) {
          return cachedFactors
              .where(
                (f) =>
                    f.factorType == sb.FactorType.totp &&
                    f.status == sb.FactorStatus.verified,
              )
              .map(
                (f) => VerifiedTotpFactor(
                  id: f.id,
                  friendlyName: f.friendlyName ?? 'Authenticator App',
                ),
              )
              .toList();
        }
        final res = await _client.auth.mfa.listFactors();
        return res.totp
            .map(
              (f) => VerifiedTotpFactor(
                id: f.id,
                friendlyName: f.friendlyName ?? 'Authenticator App',
              ),
            )
            .toList();
      });

  @override
  Future<TotpEnrollmentData> enrollTotp({String? friendlyName}) =>
      _guardAuth(() async {
        final label = (friendlyName != null && friendlyName.trim().isNotEmpty)
            ? friendlyName.trim()
            : 'Dojo Manager Authenticator';
        final existingFactors = _client.auth.currentUser?.factors ?? const [];
        for (final f in existingFactors) {
          if (f.factorType == sb.FactorType.totp &&
              f.status == sb.FactorStatus.unverified &&
              (f.friendlyName == label || f.friendlyName == null)) {
            try {
              await _client.auth.mfa.unenroll(f.id);
            } catch (_) {}
          }
        }

        final res = await _client.auth.mfa.enroll(
          factorType: sb.FactorType.totp,
          friendlyName: label,
          issuer: 'Dojo Manager',
        );
        final totp = res.totp;
        if (totp == null) {
          throw const AuthException(
            'Supabase did not return TOTP setup details.',
          );
        }
        return TotpEnrollmentData(
          factorId: res.id,
          secret: totp.secret,
          uri: totp.uri,
          qrCodeSvg: totp.qrCode,
        );
      });

  @override
  Future<AuthSessionSnapshot> verifyTotp({
    required String factorId,
    required String code,
  }) => _guardAuth(() async {
    await _client.auth.mfa.challengeAndVerify(
      factorId: factorId,
      code: code.trim(),
    );
    final snapshot = _snapshotFromSession(_client.auth.currentSession);
    if (snapshot == null) {
      throw const AuthException(
        'MFA verification completed without an active session.',
      );
    }
    return snapshot;
  });
}

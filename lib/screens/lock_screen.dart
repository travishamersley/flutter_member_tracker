import 'package:flutter/material.dart';
import 'package:membership_tracker/controllers/club_controller.dart';
import 'package:membership_tracker/screens/dashboard_screen.dart';
import 'package:membership_tracker/screens/login_screen.dart';
import 'package:membership_tracker/screens/member_portal_screen.dart';
import 'package:membership_tracker/screens/mfa_verification_screen.dart';
import 'package:membership_tracker/services/auth_service.dart';

class LockScreen extends StatefulWidget {
  final ClubController controller;
  final AuthService? authService;

  const LockScreen({
    super.key,
    required this.controller,
    this.authService,
  });

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  bool _showLoginScreen = false;

  AuthService get _authService =>
      widget.authService ?? widget.controller.authService;

  @override
  void initState() {
    super.initState();
    _checkStatusAndAuthenticate();
  }

  Future<void> _checkStatusAndAuthenticate() async {
    if (_authService.isUnlocked || _authService.requiresMfaVerification) return;

    // On native devices, automatically prompt biometrics when:
    // 1. A cached UserAccount exists (offline biometric unlock), or
    // 2. Neither Supabase nor a legacy server URL is configured (standalone local Admin mode).
    if (!_authService.isWeb &&
        (_authService.currentUser != null ||
            (!_authService.isSupabaseConfigured && !_authService.hasServerUrl))) {
      await _authenticate();
    }
  }

  Future<void> _authenticate() async {
    await _authService.unlockWithBiometrics();
    if (_authService.isUnlocked) {
      widget.controller.syncWithServer();
    }
    if (mounted) {
      setState(() {});
    }
  }

  void _handleSignedIn() {
    widget.controller.syncWithServer();
    if (mounted) {
      setState(() => _showLoginScreen = false);
    }
  }

  Future<void> _handleUseStandaloneMode() async {
    if (!_authService.isSupabaseConfigured) {
      await _authService.setServerUrl('');
    }
    await _authService.unlockStandaloneLocalAdmin();
    if (mounted) {
      setState(() => _showLoginScreen = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _authService,
      builder: (context, _) {
        if (_authService.requiresMfaVerification) {
          return MfaVerificationScreen(authService: _authService);
        }

        final unlockedUser = _authService.currentUser;
        if (_authService.isUnlocked && unlockedUser != null && !_showLoginScreen) {
          if (unlockedUser.isAdmin) {
            return DashboardScreen(controller: widget.controller);
          }
          return MemberPortalScreen(controller: widget.controller);
        }

        if (_showLoginScreen && !_authService.isUnlocked) {
          return LoginScreen(
            authService: _authService,
            onSignedIn: _handleSignedIn,
            onUseStandaloneMode: !_authService.isWeb
                ? _handleUseStandaloneMode
                : null,
          );
        }

        if (_authService.isUnlocked && unlockedUser != null) {
          if (unlockedUser.isAdmin) {
            return DashboardScreen(controller: widget.controller);
          }
          return MemberPortalScreen(controller: widget.controller);
        }

        if (_authService.currentUser == null &&
            (_authService.isSupabaseConfigured || _authService.hasServerUrl)) {
          return LoginScreen(
            authService: _authService,
            onSignedIn: _handleSignedIn,
            onUseStandaloneMode: !_authService.isWeb
                ? _handleUseStandaloneMode
                : null,
          );
        }

        final cachedUser = _authService.currentUser;

        return Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24.0),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(
                    Icons.lock_outline,
                    size: 80,
                    color: Colors.blueGrey,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Dojo Manager Locked',
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  if (cachedUser != null)
                    Text(
                      'Signed in as ${cachedUser.displayName.isNotEmpty ? cachedUser.displayName : cachedUser.username} (${cachedUser.roles.map((r) => r.name).join(', ')})',
                      textAlign: TextAlign.center,
                    )
                  else
                    const Text('Unlock to access member records'),
                  const SizedBox(height: 32),
                  ElevatedButton.icon(
                    key: const Key('lock_screen_unlock_button'),
                    onPressed: _authenticate,
                    icon: const Icon(Icons.fingerprint),
                    label: const Text('Unlock'),
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 12,
                      ),
                      textStyle: const TextStyle(fontSize: 18),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextButton.icon(
                    key: const Key('lock_screen_configure_server_button'),
                    onPressed: () {
                      setState(() => _showLoginScreen = true);
                    },
                    icon: const Icon(Icons.cloud_outlined),
                    label: Text(
                      cachedUser != null
                          ? 'Switch User Account / Server Settings'
                          : 'Configure Server & Sign In',
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

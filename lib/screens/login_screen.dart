import 'dart:async';
import 'package:flutter/material.dart';
import 'package:membership_tracker/services/auth_service.dart';
import 'package:url_launcher/url_launcher.dart';

typedef OidcSignInHandler = Future<void> Function(OidcProviderInfo provider);

class LoginScreen extends StatefulWidget {
  final AuthService authService;
  final VoidCallback? onSignedIn;
  final VoidCallback? onUseStandaloneMode;
  final OidcSignInHandler? oidcSignInHandler;

  const LoginScreen({
    super.key,
    required this.authService,
    this.onSignedIn,
    this.onUseStandaloneMode,
    this.oidcSignInHandler,
  });

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  late final TextEditingController _serverUrlController;
  final TextEditingController _usernameController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();

  bool _isSubmitting = false;
  String? _errorMessage;
  List<OidcProviderInfo> _oidcProviders = [];
  Timer? _oidcDebounceTimer;

  @override
  void initState() {
    super.initState();
    final initialUrl = widget.authService.serverUrl.isNotEmpty
        ? widget.authService.serverUrl
        : (widget.authService.isWeb
              ? AuthService.defaultWebServerUrlForBase(
                  widget.authService.webBaseUri,
                )
              : '');
    _serverUrlController = TextEditingController(text: initialUrl);
    _serverUrlController.addListener(_onServerUrlChanged);
    if (initialUrl.isNotEmpty) {
      _loadOidcProviders();
    }
  }

  void _onServerUrlChanged() {
    _oidcDebounceTimer?.cancel();
    _oidcDebounceTimer = Timer(
      const Duration(milliseconds: 300),
      _loadOidcProviders,
    );
  }

  Future<void> _loadOidcProviders() async {
    final url = _serverUrlController.text.trim();
    if (url.isEmpty) {
      if (mounted && _oidcProviders.isNotEmpty) {
        setState(() => _oidcProviders = []);
      }
      return;
    }
    final providers = await widget.authService.fetchOidcProviders(
      serverUrl: url,
    );
    if (mounted) {
      setState(() => _oidcProviders = providers);
    }
  }

  @override
  void dispose() {
    _oidcDebounceTimer?.cancel();
    _serverUrlController.removeListener(_onServerUrlChanged);
    _serverUrlController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _handleOidcSignIn(OidcProviderInfo provider) async {
    if (_isSubmitting) return;
    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      await widget.authService.setServerUrl(_serverUrlController.text);
      if (widget.oidcSignInHandler != null) {
        await widget.oidcSignInHandler!(provider);
        if (mounted) {
          widget.onSignedIn?.call();
        }
        return;
      }

      const redirectUri = 'dojo://oidc-callback';
      final authUri = await widget.authService.buildOidcAuthorizeUrl(
        provider: provider.id,
        redirectUri: redirectUri,
      );
      await launchUrl(authUri, mode: LaunchMode.externalApplication);

      if (!mounted) return;
      final codeOrUrlCtrl = TextEditingController();
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Complete ${provider.label} Sign In'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Finish signing in using your browser, then paste the callback URL or authorization code:',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: codeOrUrlCtrl,
                decoration: const InputDecoration(
                  labelText: 'Callback URL or Authorization Code',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Continue'),
            ),
          ],
        ),
      );
      final rawInput = codeOrUrlCtrl.text.trim();
      codeOrUrlCtrl.dispose();
      if (confirmed != true || rawInput.isEmpty) {
        return;
      }

      String? code;
      String? state;
      final maybeUri = Uri.tryParse(rawInput);
      if (maybeUri != null && maybeUri.queryParameters.containsKey('code')) {
        code = maybeUri.queryParameters['code'];
        state = maybeUri.queryParameters['state'];
      } else {
        code = rawInput;
      }

      await widget.authService.completeOidcLogin(
        provider: provider.id,
        code: code,
        redirectUri: redirectUri,
        state: state,
      );
      if (mounted) {
        widget.onSignedIn?.call();
      }
    } on AuthException catch (e) {
      if (mounted) {
        setState(() => _errorMessage = e.message);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _errorMessage = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  Future<void> _submitLogin() async {
    if (_isSubmitting) return;
    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      await widget.authService.login(
        username: _usernameController.text,
        password: _passwordController.text,
        serverUrl: _serverUrlController.text,
      );
      if (mounted) {
        widget.onSignedIn?.call();
      }
    } on AuthException catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.toString();
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Sign In & Server Settings'),
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16.0),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(
                  Icons.security,
                  size: 48,
                  color: Colors.blueAccent,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Dojo Manager Sign In',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Configure your club server URL and sign in with your User Account.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                if (_errorMessage != null) ...[
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.red.shade100,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      _errorMessage!,
                      style: TextStyle(color: Colors.red.shade900),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                TextField(
                  key: const Key('login_server_url_field'),
                  controller: _serverUrlController,
                  decoration: InputDecoration(
                    labelText: 'Server URL',
                    hintText: 'https://your-club.example.com/api',
                    prefixIcon: const Icon(Icons.cloud_outlined),
                    suffixIcon: IconButton(
                      key: const Key('login_refresh_providers_button'),
                      tooltip: 'Load SSO providers',
                      icon: const Icon(Icons.refresh),
                      onPressed: _loadOidcProviders,
                    ),
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                  keyboardType: TextInputType.url,
                  onSubmitted: (_) => _loadOidcProviders(),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('login_username_field'),
                  controller: _usernameController,
                  decoration: const InputDecoration(
                    labelText: 'Username or Email',
                    prefixIcon: Icon(Icons.person_outline),
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('login_password_field'),
                  controller: _passwordController,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Password',
                    prefixIcon: Icon(Icons.lock_outline),
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onSubmitted: (_) => _submitLogin(),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  height: 44,
                  child: ElevatedButton.icon(
                    key: const Key('login_submit_button'),
                    onPressed: _isSubmitting ? null : _submitLogin,
                    icon: _isSubmitting
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.login),
                    label: const Text('Sign In'),
                  ),
                ),
                if (_oidcProviders.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  const Row(
                    children: [
                      Expanded(child: Divider()),
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: 12),
                        child: Text('Or continue with'),
                      ),
                      Expanded(child: Divider()),
                    ],
                  ),
                  const SizedBox(height: 12),
                  for (final provider in _oidcProviders) ...[
                    OutlinedButton.icon(
                      key: Key('login_oidc_button_${provider.id}'),
                      onPressed: _isSubmitting
                          ? null
                          : () => _handleOidcSignIn(provider),
                      icon: const Icon(Icons.verified_user_outlined),
                      label: Text('Continue with ${provider.label}'),
                    ),
                    const SizedBox(height: 8),
                  ],
                ],
                if (!widget.authService.isWeb &&
                    widget.onUseStandaloneMode != null) ...[
                  const SizedBox(height: 8),
                  TextButton.icon(
                    key: const Key('login_standalone_mode_button'),
                    onPressed: _isSubmitting
                        ? null
                        : widget.onUseStandaloneMode,
                    icon: const Icon(Icons.offline_bolt_outlined),
                    label: const Text('Use Standalone Local Admin Mode'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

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
  bool _isLoadingProviders = false;
  bool _staffFormExpanded = false;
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
    if (!widget.authService.isWeb) {
      _serverUrlController.addListener(_onServerUrlChanged);
    }
    if (initialUrl.isNotEmpty || widget.authService.isWeb) {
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
    final isWeb = widget.authService.isWeb;
    final url = _serverUrlController.text.trim();
    if (!isWeb && url.isEmpty) {
      if (mounted && _oidcProviders.isNotEmpty) {
        setState(() => _oidcProviders = []);
      }
      return;
    }
    if (mounted) {
      setState(() => _isLoadingProviders = true);
    }
    final providers = await widget.authService.fetchOidcProviders(
      serverUrl: isWeb ? null : url,
    );
    if (mounted) {
      setState(() {
        _oidcProviders = providers;
        _isLoadingProviders = false;
      });
    }
  }

  @override
  void dispose() {
    _oidcDebounceTimer?.cancel();
    if (!widget.authService.isWeb) {
      _serverUrlController.removeListener(_onServerUrlChanged);
    }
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
      if (!widget.authService.isWeb) {
        await widget.authService.setServerUrl(_serverUrlController.text);
      }
      if (widget.oidcSignInHandler != null) {
        await widget.oidcSignInHandler!(provider);
        if (mounted) {
          widget.onSignedIn?.call();
        }
        return;
      }

      if (widget.authService.isWeb) {
        final oidcEndpoint = widget.authService.buildEndpointUri('oidc.php');
        final callbackUri = oidcEndpoint.replace(
          queryParameters: {
            ...oidcEndpoint.queryParameters,
            'action': 'callback',
            'provider': provider.id,
          },
        );
        final webBase = widget.authService.webBaseUri;
        final returnTo = (webBase.scheme == 'http' || webBase.scheme == 'https')
            ? webBase.replace(query: null, fragment: null).toString()
            : null;
        final authUri = await widget.authService.buildOidcAuthorizeUrl(
          provider: provider.id,
          redirectUri: callbackUri.toString(),
          returnTo: returnTo,
        );
        widget.authService.navigateWebToUrl(authUri.toString());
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
        serverUrl: widget.authService.isWeb ? null : _serverUrlController.text,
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

  List<Widget> _buildPasswordSignInFields() {
    return [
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
    ];
  }

  Widget _buildErrorBanner() {
    final displayedError = _errorMessage ?? widget.authService.lastError;
    if (displayedError == null || displayedError.isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.red.shade100,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          displayedError,
          style: TextStyle(color: Colors.red.shade900),
        ),
      ),
    );
  }

  Widget _buildOidcActionButton(OidcProviderInfo provider, {bool primary = false}) {
    if (primary) {
      return SizedBox(
        height: 46,
        child: ElevatedButton.icon(
          key: Key('login_oidc_button_${provider.id}'),
          onPressed: _isSubmitting ? null : () => _handleOidcSignIn(provider),
          icon: const Icon(Icons.verified_user_outlined),
          label: Text('Continue with ${provider.label}'),
        ),
      );
    }
    return OutlinedButton.icon(
      key: Key('login_oidc_button_${provider.id}'),
      onPressed: _isSubmitting ? null : () => _handleOidcSignIn(provider),
      icon: const Icon(Icons.verified_user_outlined),
      label: Text('Continue with ${provider.label}'),
    );
  }

  List<Widget> _buildWebLandingBody() {
    final showStaffForm = _staffFormExpanded || _oidcProviders.isEmpty;
    return [
      Card(
        elevation: 2,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: const [
              Icon(
                Icons.sports_martial_arts,
                size: 52,
                color: Colors.blueAccent,
              ),
              SizedBox(height: 12),
              Text(
                'Dojo Manager — Yoseikan Budo',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
              ),
              SizedBox(height: 8),
              Text(
                'Online Member Portal & Club Administration. Sign in to view '
                'belt gradings, class attendance, family balances, and consent waivers.',
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 16),
      _buildErrorBanner(),
      if (_isLoadingProviders)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 20),
          child: Center(child: CircularProgressIndicator()),
        )
      else ...[
        if (_oidcProviders.isNotEmpty) ...[
          for (final provider in _oidcProviders) ...[
            _buildOidcActionButton(provider, primary: true),
            const SizedBox(height: 10),
          ],
          const SizedBox(height: 8),
          TextButton.icon(
            key: const Key('login_staff_toggle_button'),
            onPressed: () {
              setState(() => _staffFormExpanded = !_staffFormExpanded);
            },
            icon: Icon(
              _staffFormExpanded ? Icons.expand_less : Icons.admin_panel_settings_outlined,
            ),
            label: Text(
              _staffFormExpanded
                  ? 'Hide Admin / Staff Sign In'
                  : 'Admin / Staff Password Sign In',
            ),
          ),
        ] else ...[
          const Text(
            'Sign in with your Admin or Staff credentials:',
            textAlign: TextAlign.center,
            style: TextStyle(fontWeight: FontWeight.w500),
          ),
        ],
        if (showStaffForm) ...[
          const SizedBox(height: 12),
          ..._buildPasswordSignInFields(),
        ],
      ],
    ];
  }

  List<Widget> _buildNativeLoginBody() {
    return [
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
      _buildErrorBanner(),
      TextField(
        key: const Key('login_server_url_field'),
        controller: _serverUrlController,
        decoration: InputDecoration(
          labelText: 'Server URL',
          hintText: 'https://your-club.example.com/dojo/api',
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
      ..._buildPasswordSignInFields(),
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
          _buildOidcActionButton(provider),
          const SizedBox(height: 8),
        ],
      ],
      if (widget.onUseStandaloneMode != null) ...[
        const SizedBox(height: 8),
        TextButton.icon(
          key: const Key('login_standalone_mode_button'),
          onPressed: _isSubmitting ? null : widget.onUseStandaloneMode,
          icon: const Icon(Icons.offline_bolt_outlined),
          label: const Text('Use Standalone Local Admin Mode'),
        ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final isWeb = widget.authService.isWeb;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          isWeb
              ? 'Yoseikan Budo — Member Portal'
              : 'Sign In & Server Settings',
        ),
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16.0),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: isWeb ? 460 : 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: isWeb ? _buildWebLandingBody() : _buildNativeLoginBody(),
            ),
          ),
        ),
      ),
    );
  }
}

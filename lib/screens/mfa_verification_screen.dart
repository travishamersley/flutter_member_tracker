import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:membership_tracker/services/auth_service.dart';
import 'package:membership_tracker/services/supabase_auth_backend.dart';

class MfaVerificationScreen extends StatefulWidget {
  final AuthService authService;

  const MfaVerificationScreen({
    super.key,
    required this.authService,
  });

  @override
  State<MfaVerificationScreen> createState() => _MfaVerificationScreenState();
}

class _MfaVerificationScreenState extends State<MfaVerificationScreen> {
  final TextEditingController _codeController = TextEditingController();
  TotpEnrollmentData? _enrollment;
  bool _isLoadingSetup = false;
  bool _isSubmitting = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    if (widget.authService.requiresMfaEnrollment) {
      _beginEnrollment();
    }
  }

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _beginEnrollment() async {
    setState(() {
      _isLoadingSetup = true;
      _errorMessage = null;
    });
    try {
      final data = await widget.authService.enrollTotpMfa();
      if (mounted) {
        setState(() {
          _enrollment = data;
          _isLoadingSetup = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.toString();
          _isLoadingSetup = false;
        });
      }
    }
  }

  Future<void> _verifyCode() async {
    if (_isSubmitting) return;
    final code = _codeController.text.replaceAll(RegExp(r'\s+'), '');
    if (code.length < 6) {
      setState(() => _errorMessage = 'Enter the 6-digit code from your authenticator app.');
      return;
    }

    final factorId = _enrollment?.factorId ??
        (widget.authService.verifiedTotpFactors.isNotEmpty
            ? widget.authService.verifiedTotpFactors.first.id
            : '');
    if (factorId.isEmpty) {
      setState(() => _errorMessage = 'No authenticator factor available. Please retry setup.');
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      await widget.authService.verifyTotpMfa(
        factorId: factorId,
        code: code,
      );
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

  Future<void> _retryMfaSetup() async {
    setState(() {
      _isLoadingSetup = true;
      _errorMessage = null;
    });
    if (widget.authService.mfaFactorsLoadFailed) {
      await widget.authService.refreshMfaStatus();
      if (!mounted) return;
      if (widget.authService.mfaFactorsLoadFailed) {
        setState(() {
          _isLoadingSetup = false;
          _errorMessage =
              widget.authService.lastError ?? 'Unable to load MFA status.';
        });
        return;
      }
      if (!widget.authService.requiresMfaEnrollment) {
        setState(() => _isLoadingSetup = false);
        return;
      }
    }
    await _beginEnrollment();
  }

  @override
  Widget build(BuildContext context) {
    final loadFailed = widget.authService.mfaFactorsLoadFailed;
    final enrolling = widget.authService.requiresMfaEnrollment;
    final displayedError = _errorMessage ?? widget.authService.lastError;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          enrolling
              ? 'Set Up Authenticator MFA'
              : 'Two-Factor Verification',
        ),
        actions: [
          TextButton.icon(
            key: const Key('mfa_sign_out_button'),
            onPressed: _isSubmitting ? null : () => widget.authService.logout(),
            icon: const Icon(Icons.logout),
            label: const Text('Sign Out'),
          ),
        ],
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Icon(
                      Icons.phonelink_lock,
                      size: 48,
                      color: Colors.blueAccent,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      enrolling
                          ? 'Authenticator App Required'
                          : 'Enter Authenticator Code',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      enrolling
                          ? 'Email & Password accounts require a TOTP authenticator app '
                              '(such as Google Authenticator, 1Password, or Authy). '
                              'Scan the QR code or enter the setup key below.'
                          : 'Enter the 6-digit code from your authenticator app to unlock your session.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    if (displayedError != null && displayedError.isNotEmpty) ...[
                      Container(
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
                      const SizedBox(height: 12),
                    ],
                    if (_isLoadingSetup)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 24),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else if (loadFailed || (enrolling && _enrollment == null))
                      ElevatedButton.icon(
                        key: const Key('mfa_retry_button'),
                        onPressed: _retryMfaSetup,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Retry MFA Setup'),
                      )
                    else ...[
                      if (enrolling && _enrollment != null) ...[
                        if (_enrollment!.qrCodeSvg.trim().startsWith('<svg'))
                          Center(
                            child: Container(
                              padding: const EdgeInsets.all(12),
                              color: Colors.white,
                              child: SvgPicture.string(
                                _enrollment!.qrCodeSvg,
                                width: 180,
                                height: 180,
                              ),
                            ),
                          ),
                        const SizedBox(height: 12),
                        const Text(
                          'Manual Setup Key:',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Expanded(
                              child: SelectableText(
                                _enrollment!.secret,
                                key: const Key('mfa_setup_secret_text'),
                                style: const TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 15,
                                ),
                              ),
                            ),
                            IconButton(
                              key: const Key('mfa_copy_secret_button'),
                              tooltip: 'Copy setup key',
                              icon: const Icon(Icons.copy),
                              onPressed: () {
                                Clipboard.setData(
                                  ClipboardData(text: _enrollment!.secret),
                                );
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('Setup key copied.'),
                                  ),
                                );
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                      ],
                      TextField(
                        key: const Key('mfa_code_field'),
                        controller: _codeController,
                        keyboardType: TextInputType.number,
                        maxLength: 6,
                        decoration: const InputDecoration(
                          labelText: '6-Digit Verification Code',
                          hintText: '123456',
                          prefixIcon: Icon(Icons.pin_outlined),
                          border: OutlineInputBorder(),
                          counterText: '',
                        ),
                        onSubmitted: (_) => _verifyCode(),
                      ),
                      const SizedBox(height: 16),
                      SizedBox(
                        height: 46,
                        child: ElevatedButton.icon(
                          key: const Key('mfa_verify_button'),
                          onPressed: _isSubmitting ? null : _verifyCode,
                          icon: _isSubmitting
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.verified_user),
                          label: Text(
                            enrolling
                                ? 'Verify & Enable Authenticator'
                                : 'Verify Code',
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:membership_tracker/services/auth_service.dart';

class NoClubScreen extends StatefulWidget {
  final AuthService authService;
  final VoidCallback? onClubReady;

  const NoClubScreen({
    super.key,
    required this.authService,
    this.onClubReady,
  });

  @override
  State<NoClubScreen> createState() => _NoClubScreenState();
}

class _NoClubScreenState extends State<NoClubScreen> {
  final TextEditingController _joinCodeController = TextEditingController();
  final TextEditingController _clubNameController = TextEditingController();
  bool _isSubmittingJoin = false;
  bool _isSubmittingCreate = false;
  String? _errorMessage;

  @override
  void dispose() {
    _joinCodeController.dispose();
    _clubNameController.dispose();
    super.dispose();
  }

  Future<void> _copyIdentifier(String identifier) async {
    if (identifier.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: identifier));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Copied "$identifier" to clipboard.')),
      );
    }
  }

  Future<void> _refreshAccess() async {
    setState(() => _errorMessage = null);
    await widget.authService.refreshClubMemberships(runEmailAutoLink: true);
    if (!mounted) return;
    if (widget.authService.activeClub != null) {
      widget.onClubReady?.call();
    } else if (widget.authService.lastError != null) {
      setState(() => _errorMessage = widget.authService.lastError);
    }
  }

  Future<void> _runClubAction({
    required String value,
    required String emptyMessage,
    required ValueChanged<bool> setSubmitting,
    required Future<void> Function(String trimmed) action,
  }) async {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      setState(() => _errorMessage = emptyMessage);
      return;
    }

    setState(() {
      setSubmitting(true);
      _errorMessage = null;
    });
    try {
      await action(trimmed);
      if (mounted) {
        widget.onClubReady?.call();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _errorMessage = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() => setSubmitting(false));
      }
    }
  }

  Future<void> _joinClub() => _runClubAction(
    value: _joinCodeController.text,
    emptyMessage: 'Please enter a Club join code.',
    setSubmitting: (v) => _isSubmittingJoin = v,
    action: (code) => widget.authService.joinClubByCode(code),
  );

  Future<void> _createClub() => _runClubAction(
    value: _clubNameController.text,
    emptyMessage: 'Please enter a name for your new Club.',
    setSubmitting: (v) => _isSubmittingCreate = v,
    action: (name) => widget.authService.createClub(name: name),
  );

  Widget _buildBusyIcon(bool busy, IconData icon) {
    if (busy) {
      return const SizedBox(
        width: 16,
        height: 16,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    }
    return Icon(icon, size: 18);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.authService,
      builder: (context, _) {
        final identifier = widget.authService.userIdentifierForOnboarding;
        final isRefreshing = widget.authService.isLoadingClubMemberships;
        final isBusy =
            isRefreshing || _isSubmittingJoin || _isSubmittingCreate;

        return Scaffold(
          appBar: AppBar(
            title: const Text('Club Access'),
            actions: [
              TextButton.icon(
                key: const Key('no_club_sign_out_button'),
                onPressed: isBusy ? null : () => widget.authService.logout(),
                icon: const Icon(Icons.logout),
                label: const Text('Sign Out'),
              ),
            ],
          ),
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Icon(
                        Icons.sports_martial_arts,
                        size: 56,
                        color: Colors.amber,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'No Club Access Yet',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 16),
                      if (_errorMessage != null) ...[
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.red.shade50,
                            border: Border.all(color: Colors.red.shade300),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            _errorMessage!,
                            style: TextStyle(color: Colors.red.shade900),
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                'Ask your Club to add you using "$identifier" so you can get access.',
                                key: const Key('no_club_instruction_text'),
                                style: Theme.of(context).textTheme.bodyLarge,
                              ),
                              const SizedBox(height: 12),
                              if (identifier.isNotEmpty)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .surfaceContainerHighest,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: SelectableText(
                                    identifier,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 16,
                                    ),
                                  ),
                                ),
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 12,
                                runSpacing: 8,
                                children: [
                                  OutlinedButton.icon(
                                    key: const Key(
                                      'no_club_copy_identifier_button',
                                    ),
                                    onPressed: identifier.isEmpty
                                        ? null
                                        : () => _copyIdentifier(identifier),
                                    icon: const Icon(Icons.copy, size: 18),
                                    label: const Text('Copy'),
                                  ),
                                  FilledButton.icon(
                                    key: const Key(
                                      'no_club_refresh_access_button',
                                    ),
                                    onPressed: isBusy ? null : _refreshAccess,
                                    icon: _buildBusyIcon(
                                      isRefreshing,
                                      Icons.refresh,
                                    ),
                                    label: const Text('Refresh Access'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                'Join with a Club Code',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const SizedBox(height: 8),
                              TextField(
                                key: const Key('no_club_join_code_field'),
                                controller: _joinCodeController,
                                textCapitalization:
                                    TextCapitalization.characters,
                                decoration: const InputDecoration(
                                  labelText: 'Club Join Code',
                                  hintText: 'e.g. ABCD1234',
                                  border: OutlineInputBorder(),
                                ),
                                onSubmitted: (_) => _joinClub(),
                              ),
                              const SizedBox(height: 12),
                              FilledButton.icon(
                                key: const Key('no_club_join_submit_button'),
                                onPressed: isBusy ? null : _joinClub,
                                icon: _buildBusyIcon(
                                  _isSubmittingJoin,
                                  Icons.group_add,
                                ),
                                label: const Text('Join Club'),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                'Create a New Club',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const SizedBox(height: 8),
                              TextField(
                                key: const Key('no_club_create_name_field'),
                                controller: _clubNameController,
                                decoration: const InputDecoration(
                                  labelText: 'Club Name',
                                  hintText: 'e.g. Yoseikan Budo Dojo',
                                  border: OutlineInputBorder(),
                                ),
                                onSubmitted: (_) => _createClub(),
                              ),
                              const SizedBox(height: 12),
                              OutlinedButton.icon(
                                key: const Key('no_club_create_submit_button'),
                                onPressed: isBusy ? null : _createClub,
                                icon: _buildBusyIcon(
                                  _isSubmittingCreate,
                                  Icons.add_business,
                                ),
                                label: const Text('Create Club'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

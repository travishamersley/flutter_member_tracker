import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:membership_tracker/controllers/club_controller.dart';
import 'package:membership_tracker/services/auth_service.dart';

class UserAccountsScreen extends StatefulWidget {
  final ClubController controller;

  const UserAccountsScreen({super.key, required this.controller});

  @override
  State<UserAccountsScreen> createState() => _UserAccountsScreenState();
}

class _UserAccountsScreenState extends State<UserAccountsScreen> {
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _addIdentifierController = TextEditingController();
  String _searchQuery = '';
  bool _isLoading = true;
  bool _isRotatingCode = false;
  String? _errorMessage;
  List<UserAccount> _users = [];
  List<Role> _availableRoles = const [Role.admin, Role.member];

  AuthService get _authService => widget.controller.authService;

  @override
  void initState() {
    super.initState();
    _loadUsers();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _addIdentifierController.dispose();
    super.dispose();
  }

  Future<void> _loadUsers() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    try {
      final result = await _authService.fetchUserDirectory();
      if (!mounted) return;
      setState(() {
        _users = result.users;
        _availableRoles = result.availableRoles.isNotEmpty
            ? result.availableRoles
            : const [Role.admin, Role.member];
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.toString();
        _isLoading = false;
      });
    }
  }

  String _memberName(String memberId) {
    for (final m in widget.controller.members) {
      if (m.id == memberId) {
        return '${m.firstName} ${m.lastName}'.trim();
      }
    }
    return memberId;
  }

  Future<void> _copyToClipboard(String value, String label) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$label copied to clipboard.')),
      );
    }
  }

  Future<void> _rotateJoinCode() async {
    setState(() => _isRotatingCode = true);
    try {
      final newCode = await _authService.rotateActiveClubJoinCode();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Club join code rotated to $newCode.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to rotate join code: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _isRotatingCode = false);
      }
    }
  }

  void _upsertUserInList(UserAccount updated) {
    final idx = _users.indexWhere((u) => u.id == updated.id);
    if (idx != -1) {
      _users[idx] = updated;
    } else {
      _users = [..._users, updated];
    }
  }

  List<Widget> _buildRolesAndMembersSelector({
    required Set<String> selectedRoles,
    required Set<String> selectedMembers,
    required bool isSaving,
    required StateSetter setDialogState,
  }) {
    final allMembers = widget.controller.members;
    final familyGroups = allMembers
        .map((m) => m.familyGroupId?.trim() ?? '')
        .where((fg) => fg.isNotEmpty)
        .toSet()
        .toList()
      ..sort();

    return [
      const Text(
        'Assigned Roles',
        style: TextStyle(fontWeight: FontWeight.bold),
      ),
      ..._availableRoles.map(
        (role) => CheckboxListTile(
          key: Key('role_checkbox_${role.name}'),
          dense: true,
          title: Text(role.name),
          value: selectedRoles.contains(role.name),
          onChanged: isSaving
              ? null
              : (checked) {
                  setDialogState(() {
                    if (checked == true) {
                      selectedRoles.add(role.name);
                    } else {
                      selectedRoles.remove(role.name);
                    }
                  });
                },
        ),
      ),
      const Divider(height: 20),
      const Text(
        'Linked Club Members',
        style: TextStyle(fontWeight: FontWeight.bold),
      ),
      if (familyGroups.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 6),
          child: Wrap(
            spacing: 6,
            runSpacing: 4,
            children: familyGroups
                .map(
                  (fg) => ActionChip(
                    key: Key('link_family_group_$fg'),
                    avatar: const Icon(Icons.group_add, size: 16),
                    label: Text('Link Family Group: $fg'),
                    onPressed: isSaving
                        ? null
                        : () {
                            setDialogState(() {
                              for (final m in allMembers) {
                                if (m.familyGroupId == fg) {
                                  selectedMembers.add(m.id);
                                }
                              }
                            });
                          },
                  ),
                )
                .toList(),
          ),
        ),
      if (allMembers.isEmpty)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Text('No club members available.'),
        )
      else
        ...allMembers.map(
          (member) => CheckboxListTile(
            key: Key('member_checkbox_${member.id}'),
            dense: true,
            title: Text('${member.firstName} ${member.lastName}'),
            subtitle: Text(member.email),
            value: selectedMembers.contains(member.id),
            onChanged: isSaving
                ? null
                : (checked) {
                    setDialogState(() {
                      if (checked == true) {
                        selectedMembers.add(member.id);
                      } else {
                        selectedMembers.remove(member.id);
                      }
                    });
                  },
          ),
        ),
    ];
  }

  Future<void> _showAddUserDialog() async {
    _addIdentifierController.clear();
    final selectedRoles = <String>{Role.member.name};
    final selectedMembers = <String>{};
    bool isSaving = false;
    String? dialogError;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          return AlertDialog(
            title: const Text('Add User Account to Club'),
            content: SizedBox(
              width: 420,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (dialogError != null) ...[
                      Text(
                        dialogError!,
                        style: const TextStyle(color: Colors.red),
                      ),
                      const SizedBox(height: 8),
                    ],
                    TextField(
                      key: const Key('add_user_identifier_field'),
                      controller: _addIdentifierController,
                      enabled: !isSaving,
                      decoration: const InputDecoration(
                        labelText: 'Exact Email or Username',
                        hintText: 'e.g. parent@example.com',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 16),
                    ..._buildRolesAndMembersSelector(
                      selectedRoles: selectedRoles,
                      selectedMembers: selectedMembers,
                      isSaving: isSaving,
                      setDialogState: setDialogState,
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSaving ? null : () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                key: const Key('add_user_submit_button'),
                onPressed: isSaving
                    ? null
                    : () async {
                        final identifier = _addIdentifierController.text.trim();
                        if (identifier.isEmpty) {
                          setDialogState(
                            () => dialogError = 'Enter an email or username.',
                          );
                          return;
                        }
                        if (selectedRoles.isEmpty) {
                          setDialogState(
                            () => dialogError = 'Select at least one role.',
                          );
                          return;
                        }
                        setDialogState(() {
                          isSaving = true;
                          dialogError = null;
                        });
                        try {
                          final added = await _authService
                              .addUserToClubByIdentifier(
                                identifier: identifier,
                                roles: selectedRoles.toList(),
                                linkedMemberIds: selectedMembers.toList(),
                              );
                          if (!mounted) return;
                          setState(() => _upsertUserInList(added));
                          if (ctx.mounted) {
                            Navigator.pop(ctx);
                          }
                        } catch (e) {
                          setDialogState(() {
                            dialogError = e.toString();
                            isSaving = false;
                          });
                        }
                      },
                child: const Text('Add User'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _showEditDialog(UserAccount user) async {
    final selectedRoles = user.roles.map((r) => r.name).toSet();
    final selectedMembers = user.linkedMemberIds.toSet();
    bool isSaving = false;
    String? dialogError;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          return AlertDialog(
            title: Text(
              'Access: ${user.displayName.isNotEmpty ? user.displayName : user.username}',
            ),
            content: SizedBox(
              width: 400,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (dialogError != null) ...[
                      Text(
                        dialogError!,
                        style: const TextStyle(color: Colors.red),
                      ),
                      const SizedBox(height: 8),
                    ],
                    ..._buildRolesAndMembersSelector(
                      selectedRoles: selectedRoles,
                      selectedMembers: selectedMembers,
                      isSaving: isSaving,
                      setDialogState: setDialogState,
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSaving ? null : () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                key: const Key('save_user_access_button'),
                onPressed: isSaving
                    ? null
                    : () async {
                        if (selectedRoles.isEmpty) {
                          setDialogState(
                            () => dialogError = 'Select at least one role.',
                          );
                          return;
                        }
                        final adminCount = _users.where((u) => u.isAdmin).length;
                        if (user.isAdmin &&
                            !selectedRoles.contains(Role.admin.name) &&
                            adminCount <= 1) {
                          setDialogState(
                            () => dialogError =
                                'Cannot remove the last remaining Admin from this Club.',
                          );
                          return;
                        }
                        setDialogState(() {
                          isSaving = true;
                          dialogError = null;
                        });
                        try {
                          final updated = await _authService.updateUserAccess(
                            userId: user.id,
                            roles: selectedRoles.toList(),
                            linkedMemberIds: selectedMembers.toList(),
                          );
                          if (!mounted) return;
                          setState(() => _upsertUserInList(updated));
                          if (ctx.mounted) {
                            Navigator.pop(ctx);
                          }
                        } catch (e) {
                          setDialogState(() {
                            dialogError = e.toString();
                            isSaving = false;
                          });
                        }
                      },
                child: const Text('Save'),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildClubInviteCard() {
    final activeClub = _authService.activeClub;
    final joinCode = activeClub?.joinCode?.trim();
    if (activeClub == null || joinCode == null || joinCode.isEmpty) {
      return const SizedBox.shrink();
    }
    final inviteLink = _authService.buildActiveClubInviteLink();

    return Card(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${activeClub.clubName} — Join Code',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
            ),
            const SizedBox(height: 6),
            SelectableText(
              joinCode,
              key: const Key('club_join_code_text'),
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.5,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                OutlinedButton.icon(
                  key: const Key('club_copy_join_code_button'),
                  onPressed: () => _copyToClipboard(joinCode, 'Join code'),
                  icon: const Icon(Icons.copy, size: 16),
                  label: const Text('Copy Code'),
                ),
                if (inviteLink != null)
                  OutlinedButton.icon(
                    key: const Key('club_copy_invite_link_button'),
                    onPressed: () =>
                        _copyToClipboard(inviteLink, 'Invite link'),
                    icon: const Icon(Icons.link, size: 16),
                    label: const Text('Copy Invite Link'),
                  ),
                TextButton.icon(
                  key: const Key('club_rotate_join_code_button'),
                  onPressed: _isRotatingCode ? null : _rotateJoinCode,
                  icon: _isRotatingCode
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.autorenew, size: 16),
                  label: const Text('Rotate Code'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _authService,
      builder: (context, _) {
        return Scaffold(
          appBar: AppBar(
            title: const Text('User Accounts & Access'),
            actions: [
              if (_authService.isSupabaseConfigured)
                IconButton(
                  key: const Key('add_club_user_button'),
                  tooltip: 'Add User Account',
                  icon: const Icon(Icons.person_add_alt_1),
                  onPressed: _isLoading ? null : _showAddUserDialog,
                ),
              IconButton(
                tooltip: 'Refresh',
                icon: const Icon(Icons.refresh),
                onPressed: _isLoading ? null : _loadUsers,
              ),
            ],
          ),
          body: _isLoading
              ? const Center(child: CircularProgressIndicator())
              : _errorMessage != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _errorMessage!,
                          style: const TextStyle(color: Colors.red),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 12),
                        ElevatedButton(
                          onPressed: _loadUsers,
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                )
              : Column(
                  children: [
                    _buildClubInviteCard(),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                      child: TextField(
                        key: const Key('user_accounts_search_field'),
                        controller: _searchController,
                        decoration: const InputDecoration(
                          labelText: 'Search User Accounts',
                          hintText: 'Filter by name, username, or email',
                          prefixIcon: Icon(Icons.search),
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        onChanged: (value) {
                          setState(
                            () => _searchQuery = value.trim().toLowerCase(),
                          );
                        },
                      ),
                    ),
                    Expanded(
                      child: Builder(
                        builder: (context) {
                          final filteredUsers = _searchQuery.isEmpty
                              ? _users
                              : _users.where((u) {
                                  final haystack =
                                      '${u.displayName} ${u.username} ${u.email ?? ''}'
                                          .toLowerCase();
                                  return haystack.contains(_searchQuery);
                                }).toList();
                          return ListView.builder(
                            padding: const EdgeInsets.all(16),
                            itemCount: filteredUsers.length,
                            itemBuilder: (context, index) {
                              final user = filteredUsers[index];
                              final linkedNames = user.linkedMemberIds
                                  .map(_memberName)
                                  .join(', ');
                              return Card(
                                margin: const EdgeInsets.only(bottom: 12),
                                child: ListTile(
                                  title: Text(
                                    user.displayName.isNotEmpty
                                        ? user.displayName
                                        : user.username,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  subtitle: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      if (user.email != null &&
                                          user.email!.isNotEmpty)
                                        Text(user.email!),
                                      const SizedBox(height: 4),
                                      Wrap(
                                        spacing: 6,
                                        children: user.roles
                                            .map(
                                              (r) => Chip(label: Text(r.name)),
                                            )
                                            .toList(),
                                      ),
                                      if (linkedNames.isNotEmpty)
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            top: 4,
                                          ),
                                          child: Text(
                                            'Linked Members: $linkedNames',
                                          ),
                                        )
                                      else
                                        const Padding(
                                          padding: EdgeInsets.only(top: 4),
                                          child: Text('Linked Members: None'),
                                        ),
                                    ],
                                  ),
                                  trailing: IconButton(
                                    key: Key('edit_user_${user.id}'),
                                    tooltip: 'Edit Access',
                                    icon: const Icon(Icons.manage_accounts),
                                    onPressed: () => _showEditDialog(user),
                                  ),
                                  onTap: () => _showEditDialog(user),
                                ),
                              );
                            },
                          );
                        },
                      ),
                    ),
                  ],
                ),
        );
      },
    );
  }
}

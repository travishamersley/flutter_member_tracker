import 'package:flutter/material.dart';
import 'package:membership_tracker/controllers/club_controller.dart';
import 'package:membership_tracker/services/auth_service.dart';

class UserAccountsScreen extends StatefulWidget {
  final ClubController controller;

  const UserAccountsScreen({super.key, required this.controller});

  @override
  State<UserAccountsScreen> createState() => _UserAccountsScreenState();
}

class _UserAccountsScreenState extends State<UserAccountsScreen> {
  bool _isLoading = true;
  String? _errorMessage;
  List<UserAccount> _users = [];
  List<Role> _availableRoles = const [Role.admin, Role.member];

  @override
  void initState() {
    super.initState();
    _loadUsers();
  }

  Future<void> _loadUsers() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    try {
      final result = await widget.controller.authService.fetchUserDirectory();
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

  Future<void> _showEditDialog(UserAccount user) async {
    final selectedRoles = user.roles.map((r) => r.name).toSet();
    final selectedMembers = user.linkedMemberIds.toSet();
    bool isSaving = false;
    String? dialogError;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final allMembers = widget.controller.members;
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
                        setDialogState(() {
                          isSaving = true;
                          dialogError = null;
                        });
                        try {
                          final updated = await widget.controller.authService
                              .updateUserAccess(
                                userId: user.id,
                                roles: selectedRoles.toList(),
                                linkedMemberIds: selectedMembers.toList(),
                              );
                          if (!mounted) return;
                          setState(() {
                            final idx = _users.indexWhere(
                              (u) => u.id == updated.id,
                            );
                            if (idx != -1) {
                              _users[idx] = updated;
                            }
                          });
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('User Accounts & Access'),
        actions: [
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
          : ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: _users.length,
              itemBuilder: (context, index) {
                final user = _users[index];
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
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (user.email != null && user.email!.isNotEmpty)
                          Text(user.email!),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 6,
                          children: user.roles
                              .map((r) => Chip(label: Text(r.name)))
                              .toList(),
                        ),
                        if (linkedNames.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text('Linked Members: $linkedNames'),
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
            ),
    );
  }
}

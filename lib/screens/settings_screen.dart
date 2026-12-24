import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:membership_tracker/controllers/club_controller.dart';
import 'package:membership_tracker/models.dart';
import 'package:membership_tracker/screens/login_screen.dart';
import 'package:membership_tracker/screens/user_accounts_screen.dart';
import 'dart:convert';
import 'package:flutter_quill/flutter_quill.dart' as quill;

const bool kEnableDevControls = true; // Feature flag for developer features

class SettingsScreen extends StatefulWidget {
  final ClubController controller;

  const SettingsScreen({super.key, required this.controller});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late quill.QuillController _quillController;

  @override
  void initState() {
    super.initState();
    try {
      final decoded = jsonDecode(widget.controller.consentDocumentText);
      _quillController = quill.QuillController(
        document: quill.Document.fromJson(decoded),
        selection: const TextSelection.collapsed(offset: 0),
      );
    } catch (_) {
      final doc = quill.Document()..insert(0, widget.controller.consentDocumentText);
      _quillController = quill.QuillController(
        document: doc,
        selection: const TextSelection.collapsed(offset: 0),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: kEnableDevControls ? 3 : 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text("App Settings"),
          bottom: TabBar(
            tabs: [
              const Tab(text: "General"),
              const Tab(text: "Gradings"),
              if (kEnableDevControls) const Tab(text: "Advanced"),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            // General Tab
            SingleChildScrollView(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildServerAndAccountSection(context),
                  const SizedBox(height: 24),
                  _buildPriceRules(context),
                  const SizedBox(height: 24),
                  const Text(
                    "Consent Document Text",
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: Colors.blueAccent),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.grey),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Column(
                      children: [
                        quill.QuillSimpleToolbar(
                          controller: _quillController,
                          config: const quill.QuillSimpleToolbarConfig(
                            showFontFamily: false,
                            showFontSize: false,
                          ),
                        ),
                        Container(
                          height: 250,
                          padding: const EdgeInsets.all(8),
                          child: quill.QuillEditor.basic(
                            controller: _quillController,
                            config: const quill.QuillEditorConfig(
                              placeholder: "Enter the legal consent documentation here...",
                              expands: false,
                              padding: EdgeInsets.zero,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton(
                      onPressed: () async {
                        final jsonStr = jsonEncode(_quillController.document.toDelta().toJson());
                        await widget.controller.updateConsentDoc(jsonStr);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text("Settings saved successfully!")),
                          );
                        }
                      },
                      child: const Text("Save Consent Doc"),
                    ),
                  ),
                ],
              ),
            ),
            
            // Gradings Tab
            SingleChildScrollView(
              padding: const EdgeInsets.all(16.0),
              child: _buildGradeLevels(context),
            ),
            
            // Advanced Tab
            if (kEnableDevControls)
              SingleChildScrollView(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      "Developer Controls",
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: Colors.redAccent),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.redAccent,
                          side: const BorderSide(color: Colors.redAccent),
                        ),
                        onPressed: () async {
                          final confirm = await showDialog<bool>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: const Text("Clear Data?"),
                              content: const Text("This will remove all classes, attendance, and payments. People will be kept. Proceed?"),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(ctx, false),
                                  child: const Text("Cancel"),
                                ),
                                ElevatedButton(
                                  style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent, foregroundColor: Colors.white),
                                  onPressed: () => Navigator.pop(ctx, true),
                                  child: const Text("Clear"),
                                ),
                              ],
                            ),
                          );
                          if (confirm == true) {
                            await widget.controller.clearClassesAndPayments();
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text("Classes and payment info cleared.")),
                              );
                            }
                          }
                        },
                        child: const Text("Clear Classes & Payments"),
                      ),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: widget.controller.isSyncing
                          ? const Center(child: CircularProgressIndicator())
                          : ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.purple.shade50,
                                foregroundColor: Colors.purple.shade800,
                              ),
                              onPressed: () async {
                                final exported = await widget.controller.exportToZip();
                                if (context.mounted && exported) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text("Backup created successfully.")),
                                  );
                                } else if (context.mounted && widget.controller.lastError != null) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text(widget.controller.lastError!), backgroundColor: Colors.red),
                                  );
                                }
                              },
                              icon: const Icon(Icons.archive),
                              label: const Text("Create Full Data Backup (Zip)"),
                            ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: widget.controller.isSyncing
                          ? const SizedBox.shrink()
                          : OutlinedButton.icon(
                              onPressed: () async {
                                final imported = await widget.controller.importExcel();
                                if (context.mounted && imported) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text("Backup imported successfully.")),
                                  );
                                } else if (context.mounted && widget.controller.lastError != null) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text(widget.controller.lastError!), backgroundColor: Colors.red),
                                  );
                                }
                              },
                              icon: const Icon(Icons.restore),
                              label: const Text("Restore Data Backup (.zip / .xlsx)"),
                            ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildServerAndAccountSection(BuildContext context) {
    final authService = widget.controller.authService;
    final user = authService.currentUser;
    final serverStatus = authService.isSupabaseConfigured
        ? (authService.isStandaloneMode
              ? 'Standalone Local Mode (Offline)'
              : 'Supabase Cloud')
        : (authService.hasServerUrl
              ? authService.serverUrl
              : 'Not configured (Standalone Local Mode)');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Server & Account',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 18,
            color: Colors.blueAccent,
          ),
        ),
        const SizedBox(height: 8),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.account_circle_outlined),
          title: Text(
            user != null
                ? '${user.displayName.isNotEmpty ? user.displayName : user.username} (${user.roles.map((r) => r.name).join(', ')})'
                : 'Not signed in',
          ),
          subtitle: Text('Backend: $serverStatus'),
        ),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            ElevatedButton.icon(
              key: const Key('settings_open_login_button'),
              onPressed: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (ctx) => LoginScreen(
                      authService: authService,
                      onSignedIn: () => Navigator.pop(ctx),
                      onMfaRequired: () => Navigator.popUntil(
                        ctx,
                        (route) => route.isFirst,
                      ),
                    ),
                  ),
                );
                if (context.mounted && authService.requiresMfaVerification) {
                  Navigator.popUntil(context, (route) => route.isFirst);
                } else if (mounted) {
                  setState(() {});
                }
              },
              icon: const Icon(Icons.cloud_outlined),
              label: const Text('Configure Server / Sign In'),
            ),
            if (user != null &&
                user.isAdmin &&
                !authService.isStandaloneMode &&
                (authService.isSupabaseConfigured
                    ? authService.activeClubId != null
                    : authService.hasServerUrl))
              OutlinedButton.icon(
                key: const Key('settings_manage_users_button'),
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          UserAccountsScreen(controller: widget.controller),
                    ),
                  );
                },
                icon: const Icon(Icons.manage_accounts),
                label: const Text('Manage User Accounts & Access'),
              ),
            if (user != null)
              OutlinedButton.icon(
                key: const Key('settings_logout_button'),
                onPressed: () async {
                  await authService.logout();
                  if (context.mounted) {
                    Navigator.popUntil(context, (route) => route.isFirst);
                  }
                },
                icon: const Icon(Icons.logout),
                label: const Text('Sign Out'),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildPriceRules(BuildContext context) {
    // Sort rules latest to oldest for display
    final sortedRules = List<PriceRule>.from(widget.controller.priceRules)
      ..sort((a, b) => b.effectiveDate.compareTo(a.effectiveDate));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          "Class Price Schedule",
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: Colors.blueAccent),
        ),
        const SizedBox(height: 8),
        ...sortedRules.map((rule) {
          return ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text("\$${rule.price.toStringAsFixed(2)}", style: const TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text("Effective: ${DateFormat('dd/MM/yyyy').format(rule.effectiveDate)}"),
            trailing: IconButton(
              icon: const Icon(Icons.delete, color: Colors.red),
              onPressed: () {
                 if (widget.controller.priceRules.length == 1) {
                   ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Cannot delete the only price rule.")));
                   return;
                 }
                 setState(() {
                   widget.controller.priceRules.removeWhere((r) => r.id == rule.id);
                   widget.controller.savePriceRules(widget.controller.priceRules);
                 });
              },
            ),
          );
        }),
        const SizedBox(height: 8),
        ElevatedButton.icon(
          onPressed: () => _showAddPriceRuleDialog(context),
          icon: const Icon(Icons.add),
          label: const Text("Schedule New Price"),
        )
      ],
    );
  }

  void _showAddPriceRuleDialog(BuildContext context) {
    final priceCtrl = TextEditingController();
    DateTime selectedDate = DateTime.now();

    showDialog(context: context, builder: (ctx) {
      return StatefulBuilder(builder: (context, setDialogState) {
        return AlertDialog(
          title: const Text("Add Price Rule"),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: priceCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: "New Price", prefixText: "\$"),
              ),
              const SizedBox(height: 16),
              ListTile(
                title: const Text("Effective Date"),
                subtitle: Text(DateFormat('dd/MM/yyyy').format(selectedDate)),
                trailing: const Icon(Icons.calendar_today),
                onTap: () async {
                  final d = await showDatePicker(
                    context: context,
                    initialDate: selectedDate,
                    firstDate: DateTime(2000),
                    lastDate: DateTime(2100),
                    initialEntryMode: DatePickerEntryMode.input,
                    locale: const Locale('en', 'AU'),
                  );
                  if (d != null) {
                    setDialogState(() => selectedDate = d);
                  }
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text("Cancel"),
            ),
            ElevatedButton(
              onPressed: () async {
                final newPrice = double.tryParse(priceCtrl.text);
                if (newPrice == null) return;

                DateTime? lastClassDate;
                if (widget.controller.classSessions.isNotEmpty) {
                  final completed = widget.controller.classSessions.where((s) => s.isCompleted).toList();
                  if (completed.isNotEmpty) {
                    completed.sort((a, b) => b.dateTime.compareTo(a.dateTime));
                    lastClassDate = completed.first.dateTime;
                  }
                }
                
                if (lastClassDate != null && selectedDate.isBefore(lastClassDate)) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text("Effective date must be after ${lastClassDate.toIso8601String().split('T').first} (Last Class).")),
                    );
                  }
                  return;
                }

                await widget.controller.addPriceRule(PriceRule.create(price: newPrice, effectiveDate: selectedDate));
                if (context.mounted) {
                  Navigator.pop(ctx);
                  setState(() {});
                }
              },
              child: const Text("Add"),
            ),
          ],
        );
      });
    });
  }

  Widget _buildGradeLevels(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          "Grade Levels Configuration",
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: Colors.blueAccent),
        ),
        const SizedBox(height: 8),
        if (widget.controller.gradeLevels.isEmpty)
          const Text("No Grade Levels configured.")
        else
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: widget.controller.gradeLevels.length,
            onReorder: (oldIndex, newIndex) async {
              await widget.controller.reorderGradeLevels(oldIndex, newIndex);
              setState(() {});
            },
            itemBuilder: (context, index) {
              final grade = widget.controller.gradeLevels[index];
              return ListTile(
                key: ValueKey(grade.id),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.drag_indicator, color: Colors.grey),
                title: Text(grade.name),
                subtitle: Text("${grade.techniques.length} techniques"),
                trailing: IconButton(
                  icon: const Icon(Icons.edit),
                  onPressed: () => _showEditGradeDialog(context, grade),
                ),
                onTap: () => _showEditGradeDialog(context, grade),
              );
            },
          ),
        const SizedBox(height: 8),
        ElevatedButton.icon(
          onPressed: () => _showAddGradeDialog(context),
          icon: const Icon(Icons.add),
          label: const Text("Add Grade Level"),
        )
      ],
    );
  }

  Future<void> _showEditGradeDialog(BuildContext context, GradeLevel grade) async {
    final nameCtrl = TextEditingController(text: grade.name);
    final techniqueCtrl = TextEditingController();

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            title: const Text("Edit Grade Level"),
            content: SizedBox(
              width: double.maxFinite,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(labelText: "Grade Name"),
                  ),
                  const SizedBox(height: 16),
                  const Text("Techniques:", style: TextStyle(fontWeight: FontWeight.bold)),
                  if (grade.techniques.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 8.0),
                      child: Text("No techniques added yet."),
                    )
                  else
                    ListView.builder(
                      shrinkWrap: true,
                      itemCount: grade.techniques.length,
                      itemBuilder: (context, index) {
                        return ListTile(
                          title: Text(grade.techniques[index]),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete, color: Colors.red),
                            onPressed: () {
                              setDialogState(() {
                                grade.techniques.removeAt(index);
                              });
                            },
                          ),
                        );
                      },
                    ),
                  const Divider(),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: techniqueCtrl,
                          decoration: const InputDecoration(labelText: "New Technique"),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.add),
                        onPressed: () {
                          if (techniqueCtrl.text.trim().isNotEmpty) {
                            setDialogState(() {
                              grade.techniques.add(techniqueCtrl.text.trim());
                              techniqueCtrl.clear();
                            });
                          }
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
            actions: [
              ElevatedButton(
                onPressed: () async {
                  grade.name = nameCtrl.text.trim();
                  await widget.controller.updateGradeLevel(grade);
                  if (ctx.mounted) Navigator.pop(ctx);
                  setState(() {});
                },
                child: const Text("Save & Close"),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _showAddGradeDialog(BuildContext context) async {
    final gradeNameController = TextEditingController();

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Add Grade Level"),
        content: TextField(
          controller: gradeNameController,
          decoration: const InputDecoration(labelText: "Grade Name (e.g., Yellow Belt)"),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text("Cancel"),
          ),
          ElevatedButton(
            onPressed: () async {
              if (gradeNameController.text.trim().isNotEmpty) {
                await widget.controller.addGradeLevel(gradeNameController.text.trim());
                if (!ctx.mounted) return;
                Navigator.pop(ctx);
                setState(() {});
              }
            },
            child: const Text("Add"),
          ),
        ],
      ),
    );
  }
}

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:membership_tracker/controllers/club_controller.dart';
import 'package:membership_tracker/models.dart';
import 'package:membership_tracker/services/media_service.dart';
import 'package:membership_tracker/widgets/member_form.dart';
import 'package:membership_tracker/screens/consent_screen.dart';
import 'dart:convert';
import 'package:flutter_quill/flutter_quill.dart' as quill;

class MemberDetailsScreen extends StatefulWidget {
  final ClubController controller;
  final Member member;

  const MemberDetailsScreen({
    super.key,
    required this.controller,
    required this.member,
  });

  @override
  State<MemberDetailsScreen> createState() => _MemberDetailsScreenState();
}

class _MemberDetailsScreenState extends State<MemberDetailsScreen> {
  Member get _member => widget.controller.members.firstWhere(
    (m) => m.id == widget.member.id,
    orElse: () => widget.member,
  );

  @override
  Widget build(BuildContext context) {
    // Re-fetch balance
    final balance = widget.controller.getMemberBalance(_member.id);

    // History
    final transactions =
        widget.controller.transactions
            .where((t) => t.memberId == _member.id)
            .toList()
          ..sort((a, b) => b.date.compareTo(a.date)); // Descending

    final attendance =
        widget.controller.attendance
            .where((a) => a.memberId == _member.id)
            .toList()
          ..sort((a, b) => b.date.compareTo(a.date)); // Descending

    return Scaffold(
      appBar: AppBar(
        title: Text("${_member.firstName} ${_member.lastName}"),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit),
            onPressed: () => _showEditMemberDialog(context),
          ),
          IconButton(
            icon: const Icon(Icons.delete, color: Colors.redAccent),
            onPressed: () => _showDeleteConfirmationDialog(context),
          ),
        ],
      ),
      body: DefaultTabController(
        length: 3,
        child: Column(
          children: [
            _buildProfileHeader(context, balance),
            const TabBar(
              tabs: [
                Tab(text: "History"),
                Tab(text: "Gradings"),
                Tab(text: "Profile"),
              ],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  _buildHistoryTab(transactions, attendance),
                  _buildGradingsTab(),
                  _buildProfileTab(),
                ],
              ),
            ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _showPaymentDialog(context),
        label: const Text("Add Payment"),
        icon: const Icon(Icons.attach_money),
      ),
    );
  }

  Widget _buildProfileHeader(BuildContext context, double balance) {
    return Container(
      padding: const EdgeInsets.all(24),
      color: Theme.of(context).cardColor,
      width: double.infinity,
      child: Column(
        children: [
          CircleAvatar(
            radius: 40,
            backgroundColor: Theme.of(context).primaryColor,
            child: Text(
              (_member.firstName.isNotEmpty ? _member.firstName[0] : '') +
              (_member.lastName.isNotEmpty ? _member.lastName[0] : ''),
              style: const TextStyle(
                fontSize: 32,
                color: Colors.black,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            "Balance: \$${balance.abs().toStringAsFixed(2)}",
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.bold,
              color: balance < 0 ? Colors.redAccent : Colors.greenAccent,
            ),
          ),
          Text(balance < 0 ? "Outstanding Debt" : "Credit Available"),
        ],
      ),
    );
  }

  Widget _buildHistoryTab(
    List<Transaction> transactions,
    List<ClassAttendance> attendance,
  ) {
    // Combine lists for a consolidated view? Or separate?
    // Let's do two sections.
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _sectionHeader("Recent Activity"),
        if (transactions.isEmpty && attendance.isEmpty)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text("No history yet"),
            ),
          ),

        ...transactions.map(
          (t) => ListTile(
            leading: const Icon(Icons.attach_money, color: Colors.green),
            title: Text("Payment: \$${t.amount.toStringAsFixed(2)}"),
            subtitle: Text(t.description),
            trailing: Text(DateFormat('dd/MM/yyyy').format(t.date)),
          ),
        ),

        ...attendance.map(
          (a) => ListTile(
            leading: const Icon(Icons.sports_martial_arts, color: Colors.white),
            title: Text("Class: ${a.classType}"),
            subtitle: Text("Checked In"),
            trailing: Text(DateFormat('dd/MM/yyyy').format(a.date)),
          ),
        ),
      ],
    );
  }

  Widget _buildGradingsTab() {
    final studentGrades = widget.controller.studentGrades
        .where((g) => g.memberId == _member.id)
        .toList()
      ..sort((a, b) => b.date.compareTo(a.date));

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _sectionHeader("Grading History"),
        if (studentGrades.isEmpty)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text("No gradings recorded yet"),
            ),
          ),
        ...studentGrades.map((g) {
          final gradeName = widget.controller.gradeLevels.firstWhere(
            (lvl) => lvl.id == g.gradeId,
            orElse: () => GradeLevel(id: '', name: 'Unknown'),
          ).name;

          return Card(
            child: Padding(
              padding: const EdgeInsets.all(12.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        gradeName,
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                      ),
                      Text(DateFormat('dd/MM/yyyy').format(g.date)),
                    ],
                  ),
                  const Divider(),
                  if (g.notes.isNotEmpty) ...[
                    const Text("Notes:", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                    Text(g.notes),
                    const SizedBox(height: 8),
                  ],
                  if (g.areasOfImprovement.isNotEmpty) ...[
                    const Text("Areas of Improvement:", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                    Text(g.areasOfImprovement),
                  ],
                ],
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _buildProfileTab() {
    final studentGrades = widget.controller.studentGrades
        .where((g) => g.memberId == _member.id)
        .toList()
      ..sort((a, b) => b.date.compareTo(a.date));

    String currentGradeName = "None";
    if (studentGrades.isNotEmpty) {
      final currentGradeId = studentGrades.first.gradeId;
      final grade = widget.controller.gradeLevels.firstWhere(
        (g) => g.id == currentGradeId,
        orElse: () => GradeLevel(id: '', name: 'Unknown Grade'),
      );
      currentGradeName = grade.name;
    }

    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _sectionHeader("Personal Details"),
            _infoRow("Current Grade", currentGradeName),
            _infoRow(
              "Date of Birth",
              DateFormat('dd/MM/yyyy').format(_member.dob),
            ),
            _infoRow("Age", _member.age.toString()),
            if (_member.age < 18)
              _infoRow("Legal Guardian", _member.legalGuardian ?? "N/A"),
            _infoRow("Address", _member.address),
            _infoRow("Email", _member.email),
            _infoRow("Heard About", _member.heardAbout),

            _sectionHeader("Contact Info"),
            _infoRow("Mobile", _member.mobile),
            _infoRow(
              "Home Phone",
              _member.homePhone.isNotEmpty
                  ? _member.homePhone
                  : "N/A",
            ),
            _infoRow("Emergency Contact", _member.emergencyContact),

            _sectionHeader("Medical History"),
            // Display as chips or list
            if (_member.medicalHistory.toString() == "None")
              const Text("None", style: TextStyle(color: Colors.white70))
            else
              Wrap(
                spacing: 8.0,
                runSpacing: 4.0,
                children: _member.medicalHistory
                    .toString()
                    .split(", ")
                    .map((condition) {
                      return Chip(label: Text(condition));
                    })
                    .toList(),
              ),

            if (_member.hasBeenSuspended) ...[
              _sectionHeader("Suspension Details"),
              Text(
                _member.suspendedDetails ?? "No details provided.",
                style: const TextStyle(color: Colors.redAccent),
              ),
            ],

            _sectionHeader("Consent & Legal"),
            Card(
              elevation: 1,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(
                  color: _member.consentSigned
                      ? Colors.green.shade400
                      : Colors.amber.shade700,
                  width: 1.5,
                ),
              ),
              color: _member.consentSigned
                  ? Colors.green.shade900.withOpacity(0.15)
                  : Colors.amber.shade900.withOpacity(0.15),
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          _member.consentSigned
                              ? Icons.verified
                              : Icons.warning_amber_rounded,
                          color: _member.consentSigned
                              ? Colors.greenAccent
                              : Colors.amberAccent,
                          size: 24,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _member.consentSigned
                                ? "Consent Document Signed"
                                : "Consent Document Required",
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                              color: _member.consentSigned
                                  ? Colors.greenAccent
                                  : Colors.amberAccent,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: _member.consentSigned
                                ? Colors.green.withOpacity(0.2)
                                : Colors.amber.withOpacity(0.2),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: _member.consentSigned
                                  ? Colors.greenAccent
                                  : Colors.amberAccent,
                            ),
                          ),
                          child: Text(
                            _member.consentSigned ? "SIGNED" : "REQUIRED",
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: _member.consentSigned
                                  ? Colors.greenAccent
                                  : Colors.amberAccent,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (_member.consentSigned) ...[
                      Text(
                        "Signed on: ${_member.consentDate != null ? DateFormat('dd/MM/yyyy').format(_member.consentDate!) : 'Unknown Date'}",
                        style: const TextStyle(
                            fontSize: 13, color: Colors.white70),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              icon: const Icon(Icons.description),
                              label: const Text("View Signed Agreement"),
                              onPressed: () =>
                                  _showSignedAgreementDialog(context),
                            ),
                          ),
                        ],
                      ),
                    ] else ...[
                      const Text(
                        "This member has not yet signed the legal consent document.",
                        style: TextStyle(fontSize: 13, color: Colors.white70),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.amber.shade700,
                            foregroundColor: Colors.black,
                          ),
                          icon: const Icon(Icons.draw, color: Colors.black),
                          label: const Text(
                            "SIGN CONSENT DOCUMENT NOW",
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                          onPressed: _handleSignConsentFromProfile,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),

            const Divider(height: 32),
            _buildFamilySection(),

            const SizedBox(height: 32),
            OutlinedButton.icon(
              onPressed: () => _showEditMemberDialog(context),
              icon: const Icon(Icons.edit),
              label: const Text("Edit Details"),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFamilySection() {
    final familyId = _member.familyGroupId;
    final List<Member> familyMembers = [];

    if (familyId != null && familyId.isNotEmpty) {
      familyMembers.addAll(
        widget.controller.members.where((m) => m.familyGroupId == familyId),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader("Family Group"),
        if (familyId == null || familyId.isEmpty) ...[
          const Text("Not part of a family group."),
          const SizedBox(height: 8),
          ElevatedButton(
            onPressed: () => _showCreateFamilyDialog(),
            child: const Text("Create Family Group"),
          ),
        ] else ...[
          Text("Family Members (${familyMembers.length})"),
          const SizedBox(height: 8),
          ...familyMembers.map(
            (m) => ListTile(
              leading: const Icon(Icons.person),
              title: Text("${m.firstName} ${m.lastName}"),
              subtitle: m.id == widget.member.id
                  ? const Text("This Member")
                  : null,
              trailing: m.id == widget.member.id
                  ? null
                  : IconButton(
                      icon: const Icon(
                        Icons.remove_circle_outline,
                        color: Colors.red,
                      ),
                      onPressed: () async {
                        // Allow removing other members? Or just self leaving?
                        // Let's assume we can remove others if we want, or just "Leave" self.
                        // For now, let's keep it simple: Remove THIS member from family == Leave.
                        // To remove another member, we'd need to go to their profile or have a specific button.
                        // For simplicity, let's just show the list.
                      },
                    ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              TextButton.icon(
                icon: const Icon(Icons.add),
                label: const Text("Add Member"),
                onPressed: () => _showAddMemberToFamilyDialog(familyId),
              ),
              const Spacer(),
              TextButton.icon(
                icon: const Icon(Icons.exit_to_app, color: Colors.redAccent),
                label: const Text(
                  "Leave Family",
                  style: TextStyle(color: Colors.redAccent),
                ),
                onPressed: () async {
                  await widget.controller.removeFromFamilyGroup(_member);
                  setState(() {});
                },
              ),
            ],
          ),
        ],
      ],
    );
  }

  void _showCreateFamilyDialog() {
    // Show list of members NOT in a family
    final candidates = widget.controller.members
        .where(
          (m) =>
              (m.familyGroupId == null || m.familyGroupId!.isEmpty) &&
              m.id != _member.id,
        )
        .toList();

    Map<String, bool> selected = {};

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              title: const Text("Create Family Group"),
              content: SizedBox(
                width: double.maxFinite,
                child: candidates.isEmpty
                    ? const Text("No other available members to add.")
                    : ListView.builder(
                        shrinkWrap: true,
                        itemCount: candidates.length,
                        itemBuilder: (context, index) {
                          final m = candidates[index];
                          return CheckboxListTile(
                            title: Text("${m.firstName} ${m.lastName}"),
                            value: selected[m.id] ?? false,
                            onChanged: (val) {
                              setState(() {
                                selected[m.id] = val ?? false;
                              });
                            },
                          );
                        },
                      ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text("Cancel"),
                ),
                if (candidates.isNotEmpty)
                  ElevatedButton(
                    onPressed: () async {
                      final membersToAdd = candidates
                          .where((m) => selected[m.id] == true)
                          .toList();
                      if (membersToAdd.isNotEmpty) {
                        await widget.controller.createFamilyGroup(
                          _member,
                          membersToAdd,
                        );
                        if (!ctx.mounted) return;
                        Navigator.pop(ctx);
                        this.setState(() {});
                      }
                    },
                    child: const Text("Create"),
                  ),
              ],
            );
          },
        );
      },
    );
  }

  void _showAddMemberToFamilyDialog(String familyId) {
    // Show list of members NOT in a family
    final candidates = widget.controller.members
        .where(
          (m) =>
              (m.familyGroupId == null || m.familyGroupId!.isEmpty) &&
              m.id != _member.id,
        )
        .toList();

    // Single select for simplicity or reuse the multi select
    // Let's allow adding one at a time for now to keep it simple or reuse the same logic
    // Actually, adding multiple at once is better.
    Map<String, bool> selected = {};

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              title: const Text("Add to Family"),
              content: SizedBox(
                width: double.maxFinite,
                child: candidates.isEmpty
                    ? const Text("No available members to add.")
                    : ListView.builder(
                        shrinkWrap: true,
                        itemCount: candidates.length,
                        itemBuilder: (context, index) {
                          final m = candidates[index];
                          return CheckboxListTile(
                            title: Text("${m.firstName} ${m.lastName}"),
                            value: selected[m.id] ?? false,
                            onChanged: (val) {
                              setState(() {
                                selected[m.id] = val ?? false;
                              });
                            },
                          );
                        },
                      ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text("Cancel"),
                ),
                if (candidates.isNotEmpty)
                  ElevatedButton(
                    onPressed: () async {
                      final membersToAdd = candidates
                          .where((m) => selected[m.id] == true)
                          .toList();
                      for (var m in membersToAdd) {
                        await widget.controller.addToFamilyGroup(m, familyId);
                      }
                      if (!ctx.mounted) return;
                      Navigator.pop(ctx);
                      this.setState(() {});
                    },
                    child: const Text("Add"),
                  ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _sectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(
        title,
        style: const TextStyle(
          fontWeight: FontWeight.bold,
          fontSize: 18,
          color: Color(0xFFD4AF37),
        ),
      ),
    );
  }

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(color: Colors.white70)),
          Text(value, style: const TextStyle(fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }

  void _showPaymentDialog(BuildContext context) {
    final amountController = TextEditingController();
    final descriptionController = TextEditingController(text: "Fee Payment");

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Record Payment"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: amountController,
              decoration: const InputDecoration(
                labelText: "Amount",
                prefixText: "\$",
              ),
              keyboardType: TextInputType.number,
            ),
            const SizedBox(height: 8),
            TextField(
              controller: descriptionController,
              decoration: const InputDecoration(labelText: "Description"),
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
              final amount = double.tryParse(amountController.text);
              if (amount != null) {
                await widget.controller.recordPayment(
                  _member.id,
                  amount,
                  descriptionController.text,
                );
                if (!ctx.mounted) return;
                Navigator.pop(ctx);
                setState(() {});
              }
            },
            child: const Text("Pay"),
          ),
        ],
      ),
    );
  }
  void _showEditMemberDialog(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (context) => Scaffold(
          appBar: AppBar(title: const Text("Edit Member")),
          body: MemberForm(
            existingMember: _member,
            controller: widget.controller,
            onSubmit: (updatedMember) async {
              await widget.controller.updateMember(updatedMember);
              if (!context.mounted) return;
              Navigator.pop(context);
              setState(() {}); // Refresh view
            },
          ),
        ),
      ),
    );
  }

  void _showSignedAgreementDialog(BuildContext context) {
    quill.QuillController qController;
    try {
      final decoded = jsonDecode(_member.consentDocText ?? "");
      qController = quill.QuillController(
        document: quill.Document.fromJson(decoded),
        selection: const TextSelection.collapsed(offset: 0),
        readOnly: true,
      );
    } catch (_) {
      final doc = quill.Document()..insert(0, _member.consentDocText ?? "No text recorded.");
      qController = quill.QuillController(
        document: doc,
        selection: const TextSelection.collapsed(offset: 0),
        readOnly: true,
      );
    }

    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: const Text("Signed Agreement"),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_member.consentDate != null)
                  Text("Signed On: ${_member.consentDate!.toLocal().toString().split('.')[0]}", style: const TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 16),
                const Text("Agreement Text:", style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                Container(
                  height: 200,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.grey),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: quill.QuillEditor.basic(
                    controller: qController,
                    config: const quill.QuillEditorConfig(
                      expands: true,
                      padding: EdgeInsets.zero,
                      showCursor: false,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text("Signature:", style: TextStyle(fontWeight: FontWeight.bold)),
                          const SizedBox(height: 8),
                          if (_member.consentSignaturePath != null && _member.consentSignaturePath!.isNotEmpty)
                            Container(
                              color: Colors.white,
                              child: MemberMediaImage(
                                mediaService: widget.controller.mediaService,
                                memberId: _member.id,
                                kind: MemberMediaKind.signature,
                                localPathHint: _member.consentSignaturePath,
                                height: 80,
                                fit: BoxFit.contain,
                                fallback: const Text("Signature image not found"),
                              ),
                            )
                          else
                            const Text("No signature saved"),
                        ],
                      ),
                    ),
                    if (_member.consentPhotoPath != null && _member.consentPhotoPath!.isNotEmpty) ...[
                      const SizedBox(width: 16),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text("Signee Photo:", style: TextStyle(fontWeight: FontWeight.bold)),
                          const SizedBox(height: 8),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: SizedBox(
                              width: 80,
                              height: 80,
                              child: MemberMediaImage(
                                mediaService: widget.controller.mediaService,
                                memberId: _member.id,
                                kind: MemberMediaKind.photo,
                                localPathHint: _member.consentPhotoPath,
                                height: 80,
                                fit: BoxFit.cover,
                                fallback: const Text("Photo not found"),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text("Close"),
            ),
          ],
        );
      },
    );
  }

  void _handleSignConsentFromProfile() async {
    final guardian = _member.legalGuardian?.trim() ?? "";
    String signeeName = guardian.isNotEmpty
        ? guardian
        : "${_member.firstName} ${_member.lastName}".trim();

    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ConsentScreen(
          documentText: widget.controller.consentDocumentText,
          signeeName: signeeName,
        ),
      ),
    );

    if (!mounted) return;

    if (result != null && result is Map) {
      final sigBytes = result['signatureBytes'] as Uint8List?;
      final photoBytes = result['photoBytes'] as Uint8List?;
      final sigPathHint = result['signaturePath'] as String?;
      final photoPathHint = result['photoPath'] as String?;

      _member.consentSigned = true;
      _member.consentSignaturePath = widget.controller.authService.isWeb
          ? MediaService.canonicalMediaRef(_member.id, MemberMediaKind.signature)
          : sigPathHint;
      _member.consentPhotoPath = photoBytes != null
          ? (widget.controller.authService.isWeb
              ? MediaService.canonicalMediaRef(_member.id, MemberMediaKind.photo)
              : photoPathHint)
          : null;
      _member.consentDate = result['date'];
      _member.consentDocText = widget.controller.consentDocumentText;

      await widget.controller.updateMember(_member);
      if (sigBytes != null || photoBytes != null) {
        final updatedMember = await widget.controller.saveConsentMediaForMember(
          member: _member,
          signatureBytes: sigBytes,
          photoBytes: photoBytes,
          signaturePathHint: sigPathHint,
          photoPathHint: photoPathHint,
        );
        _member.consentSignaturePath = updatedMember.consentSignaturePath;
        _member.consentPhotoPath = updatedMember.consentPhotoPath;
      }
      setState(() {});
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Consent document signed successfully!")),
        );
      }
    }
  }

  void _showDeleteConfirmationDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Delete Member"),
        content: Text("Are you sure you want to delete ${_member.firstName} ${_member.lastName}? This action cannot be undone."),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text("Cancel"),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () async {
              await widget.controller.deleteMember(_member.id);
              if (!ctx.mounted) return;
              Navigator.pop(ctx); // Close dialog
              if (!context.mounted) return;
              Navigator.pop(context); // Close details screen
            },
            child: const Text("Delete", style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }
}

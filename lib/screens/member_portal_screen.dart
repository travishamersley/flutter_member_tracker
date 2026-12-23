import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:intl/intl.dart';
import 'package:membership_tracker/controllers/club_controller.dart';
import 'package:membership_tracker/models.dart';
import 'package:membership_tracker/screens/consent_screen.dart';
import 'package:membership_tracker/services/media_service.dart';
import 'package:membership_tracker/widgets/club_switcher_actions.dart';
import 'package:membership_tracker/widgets/member_form.dart';

class MemberPortalScreen extends StatefulWidget {
  final ClubController controller;

  const MemberPortalScreen({super.key, required this.controller});

  @override
  State<MemberPortalScreen> createState() => _MemberPortalScreenState();
}

class _MemberPortalScreenState extends State<MemberPortalScreen> {
  String? _selectedMemberId;

  List<Member> _resolveLinkedMembers() {
    final user = widget.controller.authService.currentUser;
    if (user == null) {
      return [];
    }
    final directIds = user.linkedMemberIds.toSet();
    if (directIds.isEmpty) {
      return [];
    }

    return widget.controller.members
        .where((m) => directIds.contains(m.id))
        .toList();
  }

  Member? _activeMember(List<Member> linkedMembers) {
    if (linkedMembers.isEmpty) return null;
    if (_selectedMemberId != null) {
      for (final m in linkedMembers) {
        if (m.id == _selectedMemberId) return m;
      }
    }
    return linkedMembers.first;
  }

  Future<void> _openSelfRegistration({bool isFamilyMember = false}) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (ctx) => Scaffold(
          appBar: AppBar(
            title: Text(
              isFamilyMember
                  ? 'Register Family Member'
                  : 'Member Self-Registration',
            ),
          ),
          body: MemberForm(
            controller: widget.controller,
            showDisciplinarySection: false,
            onSubmit: (newMember) async {
              await widget.controller.addMemberObj(newMember);
              await widget.controller.authService.addLinkedMemberId(
                newMember.id,
              );
              await widget.controller.syncWithServer();
              await widget.controller.authService.refreshCurrentUser();
              if (mounted) {
                setState(() => _selectedMemberId = newMember.id);
              }
              if (ctx.mounted) {
                Navigator.pop(ctx);
              }
            },
          ),
        ),
      ),
    );
  }

  Future<void> _openEditMember(Member member) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (ctx) => Scaffold(
          appBar: AppBar(title: const Text('Update Contact & Medical Info')),
          body: MemberForm(
            controller: widget.controller,
            existingMember: member,
            showDisciplinarySection: false,
            allowIdentityEdit: false,
            onSubmit: (updated) async {
              await widget.controller.updateMember(updated);
              await widget.controller.syncWithServer();
              if (ctx.mounted) {
                Navigator.pop(ctx);
              }
            },
          ),
        ),
      ),
    );
  }

  Future<void> _signConsentWaiver(Member member) async {
    final guardian = member.legalGuardian?.trim() ?? '';
    final signeeName = guardian.isNotEmpty
        ? guardian
        : '${member.firstName} ${member.lastName}'.trim();

    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ConsentScreen(
          documentText: widget.controller.consentDocumentText,
          signeeName: signeeName,
        ),
      ),
    );

    if (!mounted || result is! Map) return;

    final sigBytes = result['signatureBytes'] as Uint8List?;
    final photoBytes = result['photoBytes'] as Uint8List?;
    final sigPathHint = result['signaturePath'] as String?;
    final photoPathHint = result['photoPath'] as String?;

    final updated = member.copyWith(
      consentSigned: true,
      consentSignaturePath: widget.controller.authService.isWeb
          ? MediaService.canonicalMediaRef(member.id, MemberMediaKind.signature)
          : sigPathHint,
      consentPhotoPath: photoBytes != null
          ? (widget.controller.authService.isWeb
                ? MediaService.canonicalMediaRef(
                    member.id,
                    MemberMediaKind.photo,
                  )
                : photoPathHint)
          : null,
      consentDate: result['date'] as DateTime? ?? DateTime.now(),
      consentDocText: widget.controller.consentDocumentText,
      updatedAt: DateTime.now(),
    );

    await widget.controller.updateMember(updated);
    if (sigBytes != null || photoBytes != null) {
      await widget.controller.saveConsentMediaForMember(
        member: updated,
        signatureBytes: sigBytes,
        photoBytes: photoBytes,
        signaturePathHint: sigPathHint,
        photoPathHint: photoPathHint,
      );
    }
    await widget.controller.syncWithServer();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Consent Waiver signed successfully.')),
      );
    }
  }

  void _showSignedWaiverDialog(Member member) {
    quill.Document doc;
    try {
      final decoded = jsonDecode(member.consentDocText ?? '');
      doc = quill.Document.fromJson(decoded);
    } catch (_) {
      doc = quill.Document()
        ..insert(0, member.consentDocText ?? 'No text recorded.');
    }
    final quillCtrl = quill.QuillController(
      document: doc,
      selection: const TextSelection.collapsed(offset: 0),
      readOnly: true,
    );

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Signed Consent Waiver'),
        content: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (member.consentDate != null)
                Text(
                  'Signed On: ${DateFormat('dd/MM/yyyy').format(member.consentDate!)}',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              const SizedBox(height: 8),
              Flexible(
                child: Container(
                  constraints: const BoxConstraints(maxHeight: 240),
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.grey.shade300),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: SingleChildScrollView(
                    child: quill.QuillEditor.basic(controller: quillCtrl),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              if (member.consentSignaturePath != null &&
                  member.consentSignaturePath!.isNotEmpty)
                Container(
                  color: Colors.white,
                  child: MemberMediaImage(
                    mediaService: widget.controller.mediaService,
                    memberId: member.id,
                    kind: MemberMediaKind.signature,
                    localPathHint: member.consentSignaturePath,
                    height: 80,
                    fit: BoxFit.contain,
                    fallback: const Text('Signature image not found'),
                  ),
                ),
              if (member.consentPhotoPath != null &&
                  member.consentPhotoPath!.isNotEmpty) ...[
                const SizedBox(height: 10),
                MemberMediaImage(
                  mediaService: widget.controller.mediaService,
                  memberId: member.id,
                  kind: MemberMediaKind.photo,
                  localPathHint: member.consentPhotoPath,
                  height: 120,
                  fit: BoxFit.contain,
                  fallback: const Text('Waiver photo not found'),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.controller,
        widget.controller.authService,
      ]),
      builder: (context, _) {
        final linkedMembers = _resolveLinkedMembers();
        final active = _activeMember(linkedMembers);
        final activeClub = widget.controller.authService.activeClub;

        return Scaffold(
          appBar: AppBar(
            title: Text(
              activeClub != null
                  ? '${activeClub.clubName} — Member Portal'
                  : 'Member Portal',
              overflow: TextOverflow.ellipsis,
            ),
            actions: [
              ClubSwitcherActions(controller: widget.controller),
              if (widget.controller.canSyncRemotely)
                IconButton(
                  key: const Key('portal_sync_button'),
                  tooltip: 'Sync',
                  icon: widget.controller.isSyncing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.sync),
                  onPressed: widget.controller.isSyncing
                      ? null
                      : () => widget.controller.syncWithServer(),
                ),
              IconButton(
                key: const Key('portal_sign_out_button'),
                tooltip: 'Sign Out',
                icon: const Icon(Icons.logout),
                onPressed: () => widget.controller.authService.logout(),
              ),
            ],
          ),
          body: SafeArea(
            child: active == null
                ? _buildEmptyState()
                : _buildMemberDashboard(linkedMembers, active),
          ),
        );
      },
    );
  }

  Widget _buildEmptyState() {
    final user = widget.controller.authService.currentUser;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.person_add_alt_1,
                size: 64,
                color: Colors.blueAccent,
              ),
              const SizedBox(height: 16),
              const Text(
                'No Club Members Linked Yet',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                'Signed in as ${user?.email ?? user?.username ?? "Member"}. '
                'Register yourself or ask a club administrator to link your account.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              ElevatedButton.icon(
                key: const Key('portal_self_register_button'),
                onPressed: () => _openSelfRegistration(),
                icon: const Icon(Icons.app_registration),
                label: const Text('Register as Member'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMemberDashboard(List<Member> linkedMembers, Member member) {
    final balance = widget.controller.getMemberBalance(member.id);
    final hasFamily =
        member.familyGroupId != null && member.familyGroupId!.isNotEmpty;
    final familyMemberNames = hasFamily
        ? linkedMembers
              .where((m) => m.familyGroupId == member.familyGroupId)
              .map((m) => '${m.firstName} ${m.lastName}')
              .join(', ')
        : '';

    return DefaultTabController(
      length: 3,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (linkedMembers.length > 1)
                  DropdownButtonFormField<String>(
                    key: const Key('portal_member_switcher'),
                    initialValue: member.id,
                    decoration: const InputDecoration(
                      labelText: 'Viewing Member',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: linkedMembers
                        .map(
                          (m) => DropdownMenuItem(
                            value: m.id,
                            child: Text('${m.firstName} ${m.lastName}'),
                          ),
                        )
                        .toList(),
                    onChanged: (val) {
                      if (val != null) {
                        setState(() => _selectedMemberId = val);
                      }
                    },
                  )
                else
                  Text(
                    '${member.firstName} ${member.lastName}',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                const SizedBox(height: 10),
                Card(
                  color: balance >= 0
                      ? Colors.green.shade50
                      : Colors.red.shade50,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              hasFamily
                                  ? 'Family Group Balance'
                                  : 'Member Balance',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              '\$${balance.toStringAsFixed(2)}',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: balance >= 0
                                    ? Colors.green.shade800
                                    : Colors.red.shade800,
                              ),
                            ),
                          ],
                        ),
                        if (hasFamily && familyMemberNames.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            'Shared with: $familyMemberNames',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    key: const Key('portal_register_family_button'),
                    onPressed: () =>
                        _openSelfRegistration(isFamilyMember: true),
                    icon: const Icon(Icons.group_add),
                    label: const Text('Register Family Member'),
                  ),
                ),
              ],
            ),
          ),
          const TabBar(
            tabs: [
              Tab(text: 'Profile'),
              Tab(text: 'History'),
              Tab(text: 'Gradings'),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                _buildProfileTab(member),
                _buildHistoryTab(member),
                _buildGradingsTab(member),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProfileTab(Member member) {
    final med = member.medicalHistory;
    final activeConditions = <String>[
      if (med.backInjury) 'Back Injury',
      if (med.hernia) 'Hernia',
      if (med.epilepsy) 'Epilepsy',
      if (med.allergies) 'Allergies',
      if (med.heartCondition) 'Heart Condition',
      if (med.physicalDisability) 'Physical Disability',
      if (med.asthma) 'Asthma',
      if (med.psychological) 'Psychological',
      if (med.other && (med.otherDetails?.isNotEmpty ?? false))
        med.otherDetails!,
    ];

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      member.consentSigned
                          ? 'Consent Waiver Signed'
                          : 'Consent Waiver Pending',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: member.consentSigned
                            ? Colors.green.shade800
                            : Colors.orange.shade900,
                      ),
                    ),
                    if (member.consentSigned)
                      TextButton(
                        onPressed: () => _showSignedWaiverDialog(member),
                        child: const Text('View Signed Waiver'),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                ElevatedButton.icon(
                  key: const Key('portal_sign_waiver_button'),
                  onPressed: () => _signConsentWaiver(member),
                  icon: const Icon(Icons.draw),
                  label: Text(
                    member.consentSigned ? 'Re-sign Waiver' : 'Sign Waiver Now',
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        ElevatedButton.icon(
          key: const Key('portal_edit_member_button'),
          onPressed: () => _openEditMember(member),
          icon: const Icon(Icons.edit),
          label: const Text('Edit Contact & Medical Info'),
        ),
        const SizedBox(height: 12),
        ListTile(
          leading: const Icon(Icons.email_outlined),
          title: const Text('Email'),
          subtitle: Text(member.email),
        ),
        ListTile(
          leading: const Icon(Icons.phone_outlined),
          title: const Text('Mobile'),
          subtitle: Text(member.mobile),
        ),
        ListTile(
          leading: const Icon(Icons.home_outlined),
          title: const Text('Address'),
          subtitle: Text(member.address),
        ),
        ListTile(
          leading: const Icon(Icons.contact_emergency_outlined),
          title: const Text('Emergency Contact'),
          subtitle: Text(member.emergencyContact),
        ),
        ListTile(
          leading: const Icon(Icons.medical_information_outlined),
          title: const Text('Medical Conditions'),
          subtitle: Text(
            activeConditions.isEmpty
                ? 'None reported'
                : activeConditions.join(', '),
          ),
        ),
      ],
    );
  }

  Widget _buildHistoryTab(Member member) {
    final txs = widget.controller.transactions
        .where((t) => t.memberId == member.id)
        .toList()
      ..sort((a, b) => b.date.compareTo(a.date));
    final att = widget.controller.attendance
        .where((a) => a.memberId == member.id)
        .toList()
      ..sort((a, b) => b.date.compareTo(a.date));

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Attendance',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 6),
        if (att.isEmpty)
          const Text('No classes attended yet.')
        else
          ...att.map(
            (a) => ListTile(
              leading: Icon(
                a.isGrading ? Icons.emoji_events : Icons.sports_martial_arts,
              ),
              title: Text(a.classType ?? 'Class Session'),
              subtitle: Text(DateFormat('dd/MM/yyyy HH:mm').format(a.date)),
            ),
          ),
        const Divider(height: 24),
        const Text(
          'Transactions',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 6),
        if (txs.isEmpty)
          const Text('No transactions recorded.')
        else
          ...txs.map(
            (t) => ListTile(
              leading: Icon(
                t.amount >= 0 ? Icons.arrow_downward : Icons.arrow_upward,
                color: t.amount >= 0 ? Colors.green : Colors.red,
              ),
              title: Text(t.description),
              subtitle: Text(DateFormat('dd/MM/yyyy').format(t.date)),
              trailing: Text('\$${t.amount.toStringAsFixed(2)}'),
            ),
          ),
      ],
    );
  }

  Widget _buildGradingsTab(Member member) {
    final grades = widget.controller.studentGrades
        .where((g) => g.memberId == member.id)
        .toList()
      ..sort((a, b) => b.date.compareTo(a.date));

    if (grades.isEmpty) {
      return const Center(child: Text('No grades recorded yet.'));
    }

    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: grades.length,
      itemBuilder: (context, index) {
        final sg = grades[index];
        final level = widget.controller.gradeLevels.where(
          (g) => g.id == sg.gradeId,
        );
        final matchedLevel = level.isNotEmpty ? level.first : null;
        final gradeName = matchedLevel != null ? matchedLevel.name : sg.gradeId;
        final curriculumTechniques =
            matchedLevel?.techniques ?? const <String>[];

        return Card(
          margin: const EdgeInsets.only(bottom: 12),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  gradeName,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(DateFormat('dd/MM/yyyy').format(sg.date)),
                if (curriculumTechniques.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text('Curriculum: ${curriculumTechniques.join(', ')}'),
                ],
                if (sg.notes.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text('Notes: ${sg.notes}'),
                ],
                if (sg.areasOfImprovement.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text('Areas to Improve: ${sg.areasOfImprovement}'),
                ],
                if (sg.techniqueRatings.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: sg.techniqueRatings.entries
                        .map(
                          (e) => Chip(label: Text('${e.key}: ${e.value}')),
                        )
                        .toList(),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:membership_tracker/models.dart';
import 'package:membership_tracker/controllers/club_controller.dart';
import 'package:membership_tracker/screens/consent_screen.dart';
import 'package:membership_tracker/services/media_service.dart';

class MemberForm extends StatefulWidget {
  final Member? existingMember;
  final ClubController controller;
  final Function(Member) onSubmit;
  final bool showDisciplinarySection;
  final bool allowIdentityEdit;

  const MemberForm({
    super.key,
    this.existingMember,
    required this.controller,
    required this.onSubmit,
    this.showDisciplinarySection = true,
    this.allowIdentityEdit = true,
  });

  @override
  State<MemberForm> createState() => _MemberFormState();
}

class _MemberFormState extends State<MemberForm> {
  final _formKey = GlobalKey<FormState>();

  // Controllers
  final _firstNameController = TextEditingController();
  final _lastNameController = TextEditingController();
  final _addressController = TextEditingController();
  final _emailController = TextEditingController();
  final _mobileController = TextEditingController();
  final _homePhoneController = TextEditingController();
  final _emergencyContactController = TextEditingController();
  final _suspendedDetailsController = TextEditingController();
  final _heardAboutController = TextEditingController();
  final _legalGuardianController = TextEditingController();
  final _otherMedicalDetailsController = TextEditingController();

  DateTime? _selectedDob;

  // Flags
  bool _backInjury = false;
  bool _hernia = false;
  bool _epilepsy = false;
  bool _allergies = false;
  bool _heartCondition = false;
  bool _physicalDisability = false;
  bool _asthma = false;
  bool _psychological = false;
  bool _otherMedical = false;

  bool _hasBeenSuspended = false;
  bool _consentSigned = false;
  String? _consentSignaturePath;
  String? _consentPhotoPath;
  Uint8List? _pendingSignatureBytes;
  Uint8List? _pendingPhotoBytes;
  DateTime? _consentDate;

  bool _isDirty = false;

  void _markDirty() {
    if (!_isDirty && mounted) {
      setState(() => _isDirty = true);
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.existingMember != null) {
      final m = widget.existingMember!;
      _firstNameController.text = m.firstName;
      _lastNameController.text = m.lastName;
      _addressController.text = m.address;
      _emailController.text = m.email;
      _mobileController.text = m.mobile;
      _homePhoneController.text = m.homePhone;
      _emergencyContactController.text = m.emergencyContact;
      _suspendedDetailsController.text = m.suspendedDetails ?? "";
      _heardAboutController.text = m.heardAbout;
      _legalGuardianController.text = m.legalGuardian ?? "";
      
      _selectedDob = m.dob;
      _hasBeenSuspended = m.hasBeenSuspended;
      _consentSigned = m.consentSigned;
      _consentSignaturePath = m.consentSignaturePath;
      _consentPhotoPath = m.consentPhotoPath;
      _consentDate = m.consentDate;

      final med = m.medicalHistory;
      _backInjury = med.backInjury;
      _hernia = med.hernia;
      _epilepsy = med.epilepsy;
      _allergies = med.allergies;
      _heartCondition = med.heartCondition;
      _physicalDisability = med.physicalDisability;
      _asthma = med.asthma;
      _psychological = med.psychological;
      _otherMedical = med.other;
      _otherMedicalDetailsController.text = med.otherDetails ?? "";
    }

    _firstNameController.addListener(_markDirty);
    _lastNameController.addListener(_markDirty);
    _addressController.addListener(_markDirty);
    _emailController.addListener(_markDirty);
    _mobileController.addListener(_markDirty);
    _homePhoneController.addListener(_markDirty);
    _emergencyContactController.addListener(_markDirty);
    _suspendedDetailsController.addListener(_markDirty);
    _heardAboutController.addListener(_markDirty);
    _legalGuardianController.addListener(_markDirty);
    _otherMedicalDetailsController.addListener(_markDirty);
  }

  @override
  void dispose() {
    _firstNameController.dispose();
    _lastNameController.dispose();
    _addressController.dispose();
    _emailController.dispose();
    _mobileController.dispose();
    _homePhoneController.dispose();
    _emergencyContactController.dispose();
    _suspendedDetailsController.dispose();
    _heardAboutController.dispose();
    _legalGuardianController.dispose();
    _otherMedicalDetailsController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return WillPopScope(
      onWillPop: () async {
        if (!_isDirty) return true;
        final bool? result = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Unsaved Changes'),
            content: const Text('You have unsaved changes. Do you want to discard them?'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent, foregroundColor: Colors.white),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Discard'),
              ),
              ElevatedButton(
                onPressed: () {
                  Navigator.pop(ctx, false);
                  _submit();
                },
                child: const Text('Save'),
              ),
            ],
          ),
        );
        return result ?? false;
      },
      child: SafeArea(
      child: Form(
      key: _formKey,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _sectionHeader("Personal Details"),
            Row(
              children: [
                Expanded(
                  child: _buildTextField(
                    _firstNameController,
                    "First Name",
                    required: true,
                    enabled: widget.allowIdentityEdit || widget.existingMember == null,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: _buildTextField(
                    _lastNameController,
                    "Surname",
                    required: false,
                    enabled: widget.allowIdentityEdit || widget.existingMember == null,
                  ),
                ),
              ],
            ),
            _buildTextField(_addressController, "Address", required: false),
            _buildTextField(
              _emailController,
              "Email",
              required: false,
              email: true,
            ),

            // DOB Picker
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8.0),
              child: InkWell(
                onTap: (widget.allowIdentityEdit || widget.existingMember == null)
                    ? _pickDate
                    : null,
                child: InputDecorator(
                  decoration: InputDecoration(
                    labelText: "Date of Birth *",
                    border: const OutlineInputBorder(),
                    suffixIcon: const Icon(Icons.calendar_today),
                    enabled: widget.allowIdentityEdit || widget.existingMember == null,
                  ),
                  child: Text(
                    _selectedDob != null
                        ? DateFormat('dd/MM/yyyy').format(_selectedDob!)
                        : "Select Date",
                  ),
                ),
              ),
            ),
            if (_isUnder18())
              _buildTextField(
                _legalGuardianController,
                "Legal Parent/Guardian",
                required: false,
              ),

            _sectionHeader("Contact Info"),
            Row(
              children: [
                Expanded(
                  child: _buildTextField(
                    _mobileController,
                    "Mobile",
                    required: false,
                  ),
                ), // User req said Mobile? "Mobile, home"
                const SizedBox(width: 16),
                Expanded(
                  child: _buildTextField(_homePhoneController, "Home Phone"),
                ),
              ],
            ),
            _buildTextField(
              _emergencyContactController,
              "Emergency Contact Details",
              required: false,
            ), // "emergecny contact details"

            _sectionHeader("Medical History"),
            Wrap(
              spacing: 8.0,
              children: [
                _buildCheckbox(
                  "Back Injury",
                  _backInjury,
                  (v) {
                    setState(() => _backInjury = v!);
                    _markDirty();
                  },
                ),
                _buildCheckbox(
                  "Hernia",
                  _hernia,
                  (v) {
                    setState(() => _hernia = v!);
                    _markDirty();
                  },
                ),
                _buildCheckbox(
                  "Epilepsy",
                  _epilepsy,
                  (v) {
                    setState(() => _epilepsy = v!);
                    _markDirty();
                  },
                ),
                _buildCheckbox(
                  "Allergies",
                  _allergies,
                  (v) {
                    setState(() => _allergies = v!);
                    _markDirty();
                  },
                ),
                _buildCheckbox(
                  "Heart Condition",
                  _heartCondition,
                  (v) {
                    setState(() => _heartCondition = v!);
                    _markDirty();
                  },
                ),
                _buildCheckbox(
                  "Physical Disability",
                  _physicalDisability,
                  (v) {
                    setState(() => _physicalDisability = v!);
                    _markDirty();
                  },
                ),
                _buildCheckbox(
                  "Asthma",
                  _asthma,
                  (v) {
                    setState(() => _asthma = v!);
                    _markDirty();
                  },
                ),
                _buildCheckbox(
                  "Psychological",
                  _psychological,
                  (v) {
                    setState(() => _psychological = v!);
                    _markDirty();
                  },
                ),
                _buildCheckbox(
                  "Other",
                  _otherMedical,
                  (v) {
                    setState(() => _otherMedical = v!);
                    _markDirty();
                  },
                ),
              ],
            ),
            if (_otherMedical)
              _buildTextField(
                _otherMedicalDetailsController,
                "Other Medical Details",
                required: false,
              ),

            _sectionHeader("Other Information"),
            if (widget.showDisciplinarySection) ...[
              SwitchListTile(
                title: const Text(
                  "Have you ever been suspended, expelled or refused admission to any Martial Arts Organisation?",
                ),
                value: _hasBeenSuspended,
                onChanged: (val) {
                  setState(() => _hasBeenSuspended = val);
                  _markDirty();
                },
              ),
              if (_hasBeenSuspended)
                _buildTextField(
                  _suspendedDetailsController,
                  "Details of suspension/refusal",
                  required: false,
                ),
            ],

            _buildTextField(
              _heardAboutController,
              "Where did you hear about Yoseikan Budo?",
              required: false,
              enabled: widget.allowIdentityEdit || widget.existingMember == null,
            ), // "where did you hear..."

            const SizedBox(height: 16),
            _sectionHeader("Legal & Consent"),
            Card(
              elevation: 2,
              margin: const EdgeInsets.symmetric(vertical: 8.0),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(
                  color: _consentSigned ? Colors.green.shade400 : Colors.amber.shade700,
                  width: 1.5,
                ),
              ),
              color: _consentSigned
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
                          _consentSigned ? Icons.verified : Icons.warning_amber_rounded,
                          color: _consentSigned ? Colors.greenAccent : Colors.amberAccent,
                          size: 24,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _consentSigned ? "Consent Document Signed" : "Consent Document Required",
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                              color: _consentSigned ? Colors.greenAccent : Colors.amberAccent,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: _consentSigned ? Colors.green.withOpacity(0.2) : Colors.amber.withOpacity(0.2),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: _consentSigned ? Colors.greenAccent : Colors.amberAccent,
                            ),
                          ),
                          child: Text(
                            _consentSigned ? "SIGNED" : "REQUIRED",
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: _consentSigned ? Colors.greenAccent : Colors.amberAccent,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _consentSigned
                          ? "Signed on: ${_consentDate != null ? DateFormat('dd/MM/yyyy').format(_consentDate!) : 'Unknown Date'}"
                          : "A signed legal consent document is required for all members. You can sign now or save and complete it later.",
                      style: const TextStyle(fontSize: 13, color: Colors.white70),
                    ),
                    if (_consentSigned && _consentSignaturePath != null && _consentSignaturePath!.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Container(
                        margin: const EdgeInsets.symmetric(vertical: 4),
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.grey.shade700),
                          borderRadius: BorderRadius.circular(8),
                          color: Colors.white10,
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: SizedBox(
                            height: 90,
                            width: double.infinity,
                            child: MemberMediaImage(
                              mediaService: widget.controller.mediaService,
                              memberId: widget.existingMember?.id ?? '',
                              kind: MemberMediaKind.signature,
                              localPathHint: _consentSignaturePath,
                              preloadedBytes: _pendingSignatureBytes,
                              height: 90,
                              fit: BoxFit.contain,
                              fallback: const Padding(
                                padding: EdgeInsets.all(12.0),
                                child: Text("Signature file available", style: TextStyle(color: Colors.grey)),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: _consentSigned
                          ? OutlinedButton.icon(
                              icon: const Icon(Icons.draw),
                              label: const Text("Update / Resign Consent"),
                              onPressed: () => _handleSignConsent(isUpdate: true),
                            )
                          : ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.amber.shade700,
                                foregroundColor: Colors.black,
                              ),
                              icon: const Icon(Icons.draw, color: Colors.black),
                              label: const Text(
                                "SIGN CONSENT DOCUMENT NOW",
                                style: TextStyle(fontWeight: FontWeight.bold),
                              ),
                              onPressed: () => _handleSignConsent(),
                            ),
                    ),
                    if (!_consentSigned)
                      const Padding(
                        padding: EdgeInsets.only(top: 8.0),
                        child: Text(
                          "Note: Unsigned profiles can still be saved and signed at a later time.",
                          style: TextStyle(fontSize: 11, fontStyle: FontStyle.italic, color: Colors.grey),
                        ),
                      ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton(
                onPressed: _submit,
                child: const Text("Save Member"),
              ),
            ),
          ],
        ),
      ),
      ),
      ),
    );
  }

  Widget _sectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(top: 24, bottom: 8),
      child: Text(
        title,
        style: const TextStyle(
          fontWeight: FontWeight.bold,
          fontSize: 18,
          color: Colors.blueAccent,
        ),
      ),
    );
  }

  Widget _buildTextField(
    TextEditingController controller,
    String label, {
    bool required = false,
    bool email = false,
    bool enabled = true,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: TextFormField(
        controller: controller,
        enabled: enabled,
        decoration: InputDecoration(
          labelText: label + (required ? " *" : ""),
          border: const OutlineInputBorder(),
        ),
        keyboardType: email ? TextInputType.emailAddress : TextInputType.text,
        validator: (value) {
          if (required && (value == null || value.isEmpty)) {
            return "Required";
          }
          if (email &&
              value != null &&
              value.isNotEmpty &&
              !value.contains('@')) {
            return "Invalid email";
          }
          return null;
        },
      ),
    );
  }

  Widget _buildCheckbox(String label, bool value, Function(bool?) onChanged) {
    return FilterChip(
      label: Text(label),
      selected: value,
      onSelected: (bool selected) {
        onChanged(selected);
      },
      checkmarkColor: Colors.white,
    );
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDob ?? DateTime.now(),
      firstDate: DateTime(1900),
      lastDate: DateTime.now(),
      initialEntryMode: DatePickerEntryMode.input,
      locale: const Locale('en', 'AU'),
    );
    if (picked != null && picked != _selectedDob) {
      setState(() {
        _selectedDob = picked;
      });
      _markDirty();
    }
  }

  bool _isUnder18() {
    if (_selectedDob == null) return false;
    final now = DateTime.now();
    var age = now.year - _selectedDob!.year;
    if (now.month < _selectedDob!.month ||
        (now.month == _selectedDob!.month && now.day < _selectedDob!.day)) {
      age--;
    }
    return age < 18;
  }

  Future<void> _submit() async {
    if (_formKey.currentState!.validate()) {
      final medicalHistory = MedicalHistory(
        backInjury: _backInjury,
        hernia: _hernia,
        epilepsy: _epilepsy,
        allergies: _allergies,
        heartCondition: _heartCondition,
        physicalDisability: _physicalDisability,
        asthma: _asthma,
        psychological: _psychological,
        other: _otherMedical,
        otherDetails: _otherMedical
            ? _otherMedicalDetailsController.text
            : null,
      );

      final draftMember = widget.existingMember != null
          ? Member(
              id: widget.existingMember!.id,
              firstName: _firstNameController.text,
              lastName: _lastNameController.text,
              address: _addressController.text,
              email: _emailController.text,
              dob: _selectedDob ?? DateTime.now(),
              mobile: _mobileController.text,
              homePhone: _homePhoneController.text,
              emergencyContact: _emergencyContactController.text,
              medicalHistory: medicalHistory,
              hasBeenSuspended: _hasBeenSuspended,
              suspendedDetails: _hasBeenSuspended ? _suspendedDetailsController.text : null,
              heardAbout: _heardAboutController.text,
              legalGuardian: _isUnder18() ? _legalGuardianController.text : null,
              consentSigned: _consentSigned,
              consentSignaturePath: _consentSignaturePath,
              consentPhotoPath: _consentPhotoPath,
              consentDate: _consentDate,
              consentDocText: widget.controller.consentDocumentText,
              familyGroupId: widget.existingMember!.familyGroupId,
              balance: widget.existingMember!.balance,
            )
          : Member.create(
              firstName: _firstNameController.text,
              lastName: _lastNameController.text,
              address: _addressController.text,
              email: _emailController.text,
              dob: _selectedDob ?? DateTime.now(),
              mobile: _mobileController.text,
              homePhone: _homePhoneController.text,
              emergencyContact: _emergencyContactController.text,
              medicalHistory: medicalHistory,
              hasBeenSuspended: _hasBeenSuspended,
              suspendedDetails: _hasBeenSuspended ? _suspendedDetailsController.text : null,
              heardAbout: _heardAboutController.text,
              legalGuardian: _isUnder18() ? _legalGuardianController.text : null,
              consentSigned: _consentSigned,
              consentSignaturePath: _consentSignaturePath,
              consentPhotoPath: _consentPhotoPath,
              consentDate: _consentDate,
              consentDocText: widget.controller.consentDocumentText,
            );

      final isWeb = widget.controller.authService.isWeb;
      final member = draftMember.copyWith(
        consentSignaturePath: _pendingSignatureBytes != null && isWeb
            ? MediaService.canonicalMediaRef(draftMember.id, MemberMediaKind.signature)
            : draftMember.consentSignaturePath,
        consentPhotoPath: _pendingPhotoBytes != null && isWeb
            ? MediaService.canonicalMediaRef(draftMember.id, MemberMediaKind.photo)
            : draftMember.consentPhotoPath,
      );

      await Future.sync(() => widget.onSubmit(member));

      if (_pendingSignatureBytes != null || _pendingPhotoBytes != null) {
        await widget.controller.saveConsentMediaForMember(
          member: member,
          signatureBytes: _pendingSignatureBytes,
          photoBytes: _pendingPhotoBytes,
          signaturePathHint: _consentSignaturePath,
          photoPathHint: _consentPhotoPath,
        );
      }
    }
  }

  void _handleSignConsent({bool isUpdate = false}) async {
    final firstName = _firstNameController.text.trim();
    final lastName = _lastNameController.text.trim();
    final guardian = _legalGuardianController.text.trim();

    if ((firstName.isEmpty || lastName.isEmpty) && guardian.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("You must complete the member details before signing consent")),
      );
      return;
    }

    String signeeName = guardian.isNotEmpty ? guardian : "$firstName $lastName".trim();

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
      setState(() {
        _consentSigned = true;
        _consentSignaturePath = result['signaturePath'];
        _consentPhotoPath = result['photoPath'];
        _pendingSignatureBytes = result['signatureBytes'] as Uint8List?;
        _pendingPhotoBytes = result['photoBytes'] as Uint8List?;
        _consentDate = result['date'];
      });
      _markDirty();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(isUpdate ? "Signature updated successfully!" : "Consent signed successfully!")),
      );
    }
  }
}

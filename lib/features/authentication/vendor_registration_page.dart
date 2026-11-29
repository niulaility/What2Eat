import 'vendor_application_pending_page.dart';
import 'vendor_application_status_page.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../profile/user_profile.dart';
import 'registration_validators.dart';
import 'university_directory.dart';

class VendorRegistrationPage extends StatefulWidget {
  const VendorRegistrationPage({super.key, this.loadUniversities});

  /// Overrides the Supabase university directory (used by widget tests).
  final UniversityLoader? loadUniversities;
  @override
  State<VendorRegistrationPage> createState() => _VendorRegistrationPageState();
}

class _VendorRegistrationPageState extends State<VendorRegistrationPage> {
  final forms = List.generate(3, (_) => GlobalKey<FormState>());
  final password = TextEditingController();
  final fields = <String, TextEditingController>{};
  final confirmation = GlobalKey<FormFieldState<String>>();
  final universityField = GlobalKey<FormFieldState<Set<String>>>();
  final uploads = <String, List<Uint8List>>{};
  final uploadFields = <String, GlobalKey<FormFieldState<List<Uint8List>>>>{};
  final scroll = ScrollController();
  int step = 0;
  bool hidden = true, confirmHidden = true, confirmationEdited = false;
  bool agreed = false;
  bool registering = false;
  String? picking;
  static const titles = [
    'Account Information',
    'Business Information',
    'Document Verification',
  ];
  List<UniversityChoice> universities = [];
  bool loadingUniversities = true, universityLoadFailed = false;

  @override
  void initState() {
    super.initState();
    loadUniversities();
  }

  Future<void> loadUniversities() async {
    setState(() {
      loadingUniversities = true;
      universityLoadFailed = false;
    });
    try {
      final choices =
          await (widget.loadUniversities ?? loadActiveUniversities)();
      if (mounted) setState(() => universities = choices);
    } catch (error) {
      debugPrint('Could not load universities: $error');
      if (mounted) setState(() => universityLoadFailed = true);
    } finally {
      if (mounted) setState(() => loadingUniversities = false);
    }
  }

  String universityName(String id) =>
      universities.where((u) => u.id == id).firstOrNull?.name ??
      'Unavailable university';

  @override
  void dispose() {
    password.dispose();
    for (final controller in fields.values) {
      controller.dispose();
    }
    scroll.dispose();
    super.dispose();
  }

  void message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  void showApplicationPendingPage({bool? receiptEmailSent}) {
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => VendorApplicationPendingPage(
          receiptEmailSent: receiptEmailSent,
        ),
      ),
    );
  }

  void moveTo(int value) {
    FocusScope.of(context).unfocus();
    setState(() => step = value);
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  Future<void> next() async {
    if (!forms[step].currentState!.validate()) return;
    if (step < 2) {
      moveTo(step + 1);
      return;
    }
    await registerVendor();
  }

  Future<void> registerVendor() async {
    if (registering) return;
    setState(() => registering = true);
    final client = Supabase.instance.client;
    final values =
        fields.map((key, controller) => MapEntry(key, controller.text.trim()));
    try {
      // Free, or already this email's own username (resuming a
      // registration). Never reveals whose email a username belongs to.
      final available = await client.rpc(
        'is_username_available',
        params: {
          'p_username': values['Username'],
          'p_email': values['Email Address'],
        },
      );
      if (available != true) {
        if (mounted) {
          message('That username is already taken. Choose another one.');
        }
        return;
      }
      final email = values['Email Address']!.toLowerCase();
      User? user = client.auth.currentUser;
      var signupEmailRateLimited = false;
      if (user != null && user.email?.toLowerCase() != email) {
        // The form's email is the identity being registered. Clear any
        // unrelated session before creating or resuming that account.
        await client.auth.signOut();
        user = null;
      }
      if (user == null) {
        final createResponse = await client.functions.invoke(
          'vendor-create-account',
          body: {
            'email': email,
            'password': password.text,
            'username': values['Username'],
            'full_name': values['Full Name'],
            'phone_number': values['Phone Number'],
            'terms_accepted': true,
          },
        );
        if (createResponse.status < 200 ||
            createResponse.status >= 300 ||
            createResponse.data is! Map ||
            createResponse.data['ready_to_sign_in'] != true) {
          throw const AuthException('Could not prepare the vendor account.');
        }
      }
      if (client.auth.currentSession == null) {
        try {
          final response = await client.auth.signInWithPassword(
            email: email,
            password: password.text,
          );
          user = response.user;
        } on AuthException catch (error) {
          // A previous attempt may already have saved a pending vendor row.
          // The approval hook refuses a session for that account; treat that
          // response as confirmation of the existing submission.
          if (error.message
              .toLowerCase()
              .contains('awaiting administrator approval')) {
            showApplicationPendingPage();
            return;
          }
          if (mounted) {
            if (error.message.toLowerCase().contains('not confirmed')) {
              message(
                  'This account was created before vendor email confirmation was disabled. Confirm it once, then retry registration.');
            } else {
              message(error.message);
            }
          }
          return;
        }
      }
      user ??= client.auth.currentUser;
      if (user == null) {
        throw const AuthException('Account creation returned no user.');
      }
      final profile = await client
          .from('profiles')
          .select('role')
          .eq('id', user.id)
          .single();
      if (profile['role'] != 'vendor') {
        throw const AuthException(
            'This email belongs to a non-vendor account. Use another email.');
      }
      // An application already exists for this account: show its status
      // instead of saving a second copy of the documents.
      final existing = await client
          .from('vendors')
          .select('status')
          .eq('user_id', user.id)
          .maybeSingle();
      if (existing != null) {
        if (existing['status'] == 'approved') {
          await client.auth.signOut();
          if (mounted) {
            message('This vendor account is already approved. Sign in instead.');
          }
          return;
        }
        if (!mounted) return;
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute<void>(
            builder: (_) => const VendorApplicationStatusPage(),
          ),
          (_) => false,
        );
        return;
      }
      final logoBytes = uploads['logo']?.first;
      String? logoUrl;
      if (logoBytes != null) {
        final path =
            '${user.id}/${DateTime.now().microsecondsSinceEpoch}_logo.jpg';
        await client.storage.from('vendor-logos').uploadBinary(path, logoBytes);
        logoUrl = client.storage.from('vendor-logos').getPublicUrl(path);
      }
      await client.from('vendors').upsert({
        'user_id': user.id,
        'business_name': values['Business Name'],
        'business_description': values['Business Description'],
        'business_contact_number': values['Business Contact Number'],
        'business_address': values['Business Address'],
        // Set the values checked by the INSERT RLS policy explicitly so
        // signup does not depend on a hosted DB column default being current.
        'status': 'pending',
        'is_active': false,
        'reviewed_at': null,
        'rejection_reason': null,
        if (logoUrl != null) 'logo_url': logoUrl,
      }, onConflict: 'user_id');
      final vendor = await client
          .from('vendors')
          .select('id')
          .eq('user_id', user.id)
          .maybeSingle();
      if (vendor == null) {
        throw const AuthException(
          'The vendor application was saved without a readable vendor record. Check the vendors SELECT policy for this account.',
        );
      }
      // The selector stores university IDs from public.universities
      // (including the "Other university" row), so they are linked directly.
      // RLS only accepts active universities.
      final chosen = universityField.currentState!.value ?? <String>{};
      final selected = chosen
          .map((id) => {'vendor_id': vendor['id'], 'university_id': id})
          .toList();
      if (selected.isEmpty) {
        throw const AuthException('Select at least one university.');
      }
      await client.from('vendor_universities').upsert(
            selected,
            onConflict: 'vendor_id,university_id',
            ignoreDuplicates: true,
          );

      const documentTypes = {
        'icFront': 'ic_front',
        'icBack': 'ic_back',
        'selfie': 'selfie',
        'ssm': 'ssm',
        'kkm': 'kkm',
        'typhoid': 'typhoid',
        'kitchen': 'kitchen',
      };
      final documents = <Map<String, dynamic>>[];
      for (final entry in documentTypes.entries) {
        final images = uploads[entry.key] ?? [];
        for (var index = 0; index < images.length; index++) {
          final path =
              '${user.id}/${DateTime.now().microsecondsSinceEpoch}_${entry.key}_$index.jpg';
          await client.storage
              .from('vendor-documents')
              .uploadBinary(path, images[index]);
          documents.add({
            'vendor_id': vendor['id'],
            'document_type': entry.value,
            'file_url': path
          });
        }
      }
      if (documents.isNotEmpty) {
        await client.from('vendor_documents').insert(documents);
      }
      var receiptEmailSent = false;
      try {
        final emailResponse = await client.functions.invoke(
          'vendor-application-received',
          body: const <String, dynamic>{},
        );
        receiptEmailSent = emailResponse.status >= 200 &&
            emailResponse.status < 300 &&
            emailResponse.data is Map &&
            emailResponse.data['sent'] == true;
        if (!receiptEmailSent) {
          debugPrint(
            'Vendor application receipt email was not sent: ${emailResponse.data}',
          );
        }
      } catch (error) {
        // The application is saved; report email failure on the pending page.
        debugPrint('Vendor application email failed: $error');
      }
      // A submitted application is not an active vendor session; signing in
      // again shows the application status screen.
      // Sign-out is best-effort: the application has already been saved, so a
      // transient auth/network error must not keep the user on the form.
      try {
        await client.auth.signOut();
      } catch (error) {
        debugPrint('Could not sign out after vendor submission: $error');
      }
      showApplicationPendingPage(receiptEmailSent: receiptEmailSent);
    } on AuthException catch (error) {
      debugPrint('Vendor signup AuthException: $error');
      if (mounted) {
        if (error.statusCode == '500' && error.code == 'unexpected_failure') {
          message(
              'Supabase could not save the new account. Apply the latest SQL migration in supabase/migrations, then retry.');
          return;
        }
        final details = [
          error.message,
          if (error.code != null) 'code: ${error.code}',
          if (error.statusCode != null) 'HTTP ${error.statusCode}',
        ];
        message(details.join(' · '));
      }
    } on PostgrestException catch (error) {
      debugPrint('Vendor registration PostgrestException: $error');
      if (mounted) message('Registration could not be saved: ${error.message}');
    } on StorageException catch (error) {
      debugPrint('Vendor registration StorageException: $error');
      if (mounted) {
        message('A registration file could not be uploaded: ${error.message}');
      }
    } catch (error) {
      debugPrint('Vendor registration failed: $error');
      if (mounted) message('Vendor registration failed: $error');
    } finally {
      if (mounted) setState(() => registering = false);
    }
  }

  Widget input(
    String label,
    String hint, {
    String? Function(String?)? validator,
    bool phone = false,
    bool secret = false,
    bool confirm = false,
    int lines = 1,
    int? maxLength,
  }) {
    final obscure = confirm ? confirmHidden : hidden;
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: TextFormField(
        key: confirm ? confirmation : null,
        controller: secret && !confirm
            ? password
            : fields.putIfAbsent(label, TextEditingController.new),
        autovalidateMode: AutovalidateMode.onUserInteraction,
        validator: validator,
        maxLines: lines,
        maxLength: maxLength,
        obscureText: secret && obscure,
        autocorrect: !secret,
        enableSuggestions: !secret,
        keyboardType: phone
            ? TextInputType.phone
            : label == 'Email Address'
                ? TextInputType.emailAddress
                : lines > 1
                    ? TextInputType.multiline
                    : TextInputType.text,
        inputFormatters: phone
            ? [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(15),
              ]
            : null,
        onChanged: (_) {
          if (confirm) confirmationEdited = true;
          if (secret && !confirm && confirmationEdited) {
            confirmation.currentState?.validate();
          }
        },
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          alignLabelWithHint: lines > 1,
          errorMaxLines: 3,
          suffixIcon: secret
              ? IconButton(
                  tooltip: obscure ? 'Show password' : 'Hide password',
                  onPressed: () => setState(() {
                    if (confirm) {
                      confirmHidden = !confirmHidden;
                    } else {
                      hidden = !hidden;
                    }
                  }),
                  icon: Icon(
                    obscure
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                )
              : null,
        ),
      ),
    );
  }

  String? requiredText(String? value, String label, int min) {
    final text = (value ?? '').trim();
    if (text.length < min ||
        !RegExp(r'[\p{L}]', unicode: true).hasMatch(text)) {
      return 'Enter a valid $label (at least $min characters).';
    }
    return null;
  }

  Future<void> pick(String id, bool multiple) async {
    if (picking != null) return;
    setState(() => picking = id);
    try {
      final picker = ImagePicker();
      final images = multiple
          ? await picker.pickMultiImage(
              maxWidth: 2000,
              maxHeight: 2000,
              imageQuality: 90,
              limit: 6,
            )
          : [
              if (await picker.pickImage(
                source: ImageSource.gallery,
                maxWidth: 2000,
                maxHeight: 2000,
                imageQuality: 90,
              )
                  case final XFile file)
                file,
            ];
      if (images.isEmpty) return;
      final bytes = <Uint8List>[];
      for (final image in images) {
        if (await image.length() > 10 * 1024 * 1024) {
          throw const FormatException('Select images smaller than 10 MB.');
        }
        bytes.add(await image.readAsBytes());
      }
      if (!mounted) return;
      setState(() => uploads[id] = bytes);
      uploadFields[id]?.currentState?.didChange(bytes);
    } on FormatException catch (error) {
      if (mounted) message(error.message);
    } catch (_) {
      if (mounted) message('Could not select these photos. Please try again.');
    } finally {
      if (mounted) setState(() => picking = null);
    }
  }

  void reviewPhotos(String title, List<Uint8List> photos, int initialIndex) {
    showDialog<void>(
      context: context,
      builder: (context) => Dialog.fullscreen(
        backgroundColor: const Color(0xFF172019),
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 8, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close preview',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close, color: Colors.white),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: _PhotoGallery(
                  photos: List.of(photos),
                  initialIndex: initialIndex,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget upload(
    String id,
    String title, {
    bool optional = false,
    bool multiple = false,
    bool logo = false,
  }) {
    final key = uploadFields.putIfAbsent(
      id,
      () => GlobalKey<FormFieldState<List<Uint8List>>>(),
    );
    return FormField<List<Uint8List>>(
      key: key,
      initialValue: uploads[id],
      autovalidateMode: AutovalidateMode.onUserInteraction,
      validator: (value) => !optional && (value == null || value.isEmpty)
          ? 'Please add $title.'
          : null,
      builder: (state) {
        final photos = state.value ?? [];
        return Padding(
          padding: const EdgeInsets.only(bottom: 18),
          child: Material(
            color: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(
                color: state.hasError
                    ? Theme.of(context).colorScheme.error
                    : const Color(0xFFDDDCD3),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: ValueKey('upload-$id'),
              onTap: picking == null ? () => pick(id, multiple) : null,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text.rich(
                            TextSpan(
                              style: const TextStyle(
                                inherit: false,
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF253729),
                                decoration: TextDecoration.none,
                              ),
                              children: [
                                TextSpan(text: title),
                                if (optional)
                                  const TextSpan(text: ' (optional)')
                                else if (!logo)
                                  const TextSpan(
                                    text: ' *',
                                    style: TextStyle(color: Color(0xFFBA1A1A)),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        if (photos.isEmpty)
                          IconButton(
                            tooltip: 'Upload $title',
                            onPressed: picking == null
                                ? () => pick(id, multiple)
                                : null,
                            icon: picking == id
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.upload_outlined),
                          )
                        else
                          SizedBox(
                            width: photos.length == 1 ? 56 : 112,
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (var index = 0;
                                    index < photos.length;
                                    index++)
                                  SizedBox(
                                    width: 52,
                                    height: 56,
                                    child: Stack(
                                      children: [
                                        Positioned(
                                          left: 0,
                                          bottom: 0,
                                          child: Tooltip(
                                            message:
                                                'Review $title photo ${index + 1}',
                                            child: InkWell(
                                              onTap: () => reviewPhotos(
                                                title,
                                                photos,
                                                index,
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                              child: ClipRRect(
                                                borderRadius:
                                                    BorderRadius.circular(8),
                                                child: Image.memory(
                                                  photos[index],
                                                  width: 48,
                                                  height: 48,
                                                  fit: BoxFit.cover,
                                                  errorBuilder: (
                                                    _,
                                                    error,
                                                    stack,
                                                  ) =>
                                                      const SizedBox(
                                                    width: 48,
                                                    height: 48,
                                                    child: Icon(
                                                      Icons
                                                          .broken_image_outlined,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                        Positioned(
                                          top: 0,
                                          right: 0,
                                          child: SizedBox(
                                            width: 24,
                                            height: 24,
                                            child: IconButton.filled(
                                              tooltip:
                                                  'Remove $title photo ${index + 1}',
                                              padding: EdgeInsets.zero,
                                              iconSize: 14,
                                              style: IconButton.styleFrom(
                                                backgroundColor: const Color(
                                                  0xFF253729,
                                                ),
                                                foregroundColor: Colors.white,
                                              ),
                                              onPressed: picking == null
                                                  ? () {
                                                      final remaining =
                                                          List<Uint8List>.of(
                                                        photos,
                                                      )..removeAt(index);
                                                      setState(
                                                        () => uploads[id] =
                                                            remaining,
                                                      );
                                                      state.didChange(
                                                        remaining,
                                                      );
                                                    }
                                                  : null,
                                              icon: const Icon(Icons.close),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                    if (state.hasError)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          state.errorText!,
                          style: TextStyle(
                            fontSize: 12,
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget universitySelector() => FormField<Set<String>>(
        key: universityField,
        initialValue: <String>{},
        autovalidateMode: AutovalidateMode.onUserInteraction,
        validator: (value) => value == null || value.isEmpty
            ? 'Select at least one university.'
            : null,
        builder: (state) => Padding(
          padding: const EdgeInsets.only(bottom: 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () async {
                  if (loadingUniversities) {
                    message('Loading universities. Please wait a moment.');
                    return;
                  }
                  if (universityLoadFailed) {
                    message('Could not load universities. Retrying…');
                    await loadUniversities();
                    if (universityLoadFailed) return;
                  }
                  if (!mounted) return;
                  final selected = Set<String>.of(state.value ?? {});
                  final result = await showDialog<Set<String>>(
                    context: context,
                    builder: (context) => StatefulBuilder(
                      builder: (context, update) => AlertDialog(
                        title: const Text('Universities Served'),
                        content: SizedBox(
                          width: 380,
                          child: SingleChildScrollView(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: universities
                                  .map(
                                    (u) => CheckboxListTile(
                                      contentPadding: EdgeInsets.zero,
                                      title: Text(u.name),
                                      value: selected.contains(u.id),
                                      onChanged: (checked) => update(() {
                                        if (checked == true) {
                                          selected.add(u.id);
                                        } else {
                                          selected.remove(u.id);
                                        }
                                      }),
                                    ),
                                  )
                                  .toList(),
                            ),
                          ),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(context),
                            child: const Text('Cancel'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(context, selected),
                            child: const Text('Done'),
                          ),
                        ],
                      ),
                    ),
                  );
                  if (result != null && mounted) state.didChange(result);
                },
                child: InputDecorator(
                  decoration: InputDecoration(
                    labelText: 'Universities Served',
                    errorText: state.errorText,
                    suffixIcon: const Icon(Icons.arrow_drop_down),
                  ),
                  child: Text(
                    loadingUniversities
                        ? 'Loading universities…'
                        : universityLoadFailed
                        ? 'Could not load universities · Tap to retry'
                        : state.value!.isEmpty
                        ? 'Select universities'
                        : '${state.value!.length} selected',
                  ),
                ),
              ),
              if (state.value!.isNotEmpty)
                Wrap(
                  spacing: 6,
                  children: state.value!
                      .map(
                        (id) => InputChip(
                          label: Text(
                            universityName(id),
                            style: const TextStyle(fontSize: 11),
                          ),
                          onDeleted: () =>
                              state.didChange({...state.value!}..remove(id)),
                        ),
                      )
                      .toList(),
                ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: step == 0,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop && step > 0) moveTo(step - 1);
        },
        child: Scaffold(
          appBar: AppBar(
            backgroundColor: const Color(0xFFFFFCF5),
            title: const Text('Vendor registration'),
            leading: IconButton(
              tooltip: step == 0 ? 'Back to sign in' : 'Previous step',
              icon: const Icon(Icons.arrow_back),
              onPressed: () {
                if (step > 0) {
                  moveTo(step - 1);
                } else {
                  Navigator.pop(context);
                }
              },
            ),
          ),
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: SingleChildScrollView(
                  controller: scroll,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'STEP ${step + 1} OF 3',
                        style: const TextStyle(
                          fontSize: 11,
                          letterSpacing: 2,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF728053),
                        ),
                      ),
                      const SizedBox(height: 10),
                      LinearProgressIndicator(
                        value: (step + 1) / 3,
                        minHeight: 6,
                        borderRadius: BorderRadius.circular(8),
                        color: const Color(0xFF344B35),
                        backgroundColor: const Color(0xFFECEEE3),
                      ),
                      const SizedBox(height: 20),
                      Text(
                        titles[step],
                        style: const TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF253729),
                        ),
                      ),
                      const SizedBox(height: 24),
                      IndexedStack(
                        index: step,
                        sizing: StackFit.loose,
                        children: [
                          for (var index = 0; index < 3; index++)
                            Visibility(
                              visible: step == index,
                              maintainState: true,
                              child: Form(
                                key: forms[index],
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: index == 0
                                      ? [
                                          input(
                                            'Full Name',
                                            'Enter your full name',
                                            validator: (value) => requiredText(
                                              value,
                                              'full name',
                                              2,
                                            ),
                                          ),
                                          input(
                                            'Username',
                                            'Choose a username',
                                            validator:
                                                RegistrationValidators.username,
                                          ),
                                          input(
                                            'Email Address',
                                            'you@example.com',
                                            validator:
                                                RegistrationValidators.email,
                                          ),
                                          input(
                                            'Phone Number',
                                            '0123456789',
                                            phone: true,
                                            validator:
                                                RegistrationValidators.phone,
                                          ),
                                          input(
                                            'Password',
                                            'At least 8 characters, letters and numbers',
                                            secret: true,
                                            validator:
                                                RegistrationValidators.password,
                                          ),
                                          input(
                                            'Confirm Password',
                                            'Re-enter your password',
                                            secret: true,
                                            confirm: true,
                                            validator: (value) =>
                                                RegistrationValidators
                                                    .confirmation(
                                              value,
                                              password.text,
                                            ),
                                          ),
                                        ]
                                      : index == 1
                                          ? [
                                              upload(
                                                'logo',
                                                'Business Logo',
                                                logo: true,
                                              ),
                                              input(
                                                'Business Name',
                                                'Enter your business name',
                                                maxLength: 100,
                                                validator: (value) =>
                                                    requiredText(
                                                  value,
                                                  'business name',
                                                  2,
                                                ),
                                              ),
                                              input(
                                                'Business Description',
                                                'Tell customers about your kitchen and food',
                                                lines: 4,
                                                maxLength: 1000,
                                                validator: (value) =>
                                                    requiredText(
                                                  value,
                                                  'business description',
                                                  20,
                                                ),
                                              ),
                                              input(
                                                'Business Contact Number',
                                                '0123456789',
                                                phone: true,
                                                validator:
                                                    RegistrationValidators
                                                        .phone,
                                              ),
                                              input(
                                                'Business Address',
                                                'Unit, street, city, postcode and state',
                                                lines: 3,
                                                maxLength: 500,
                                                validator: (value) =>
                                                    requiredText(
                                                  value,
                                                  'business address',
                                                  10,
                                                ),
                                              ),
                                              universitySelector(),
                                            ]
                                          : [
                                              upload('icFront',
                                                  'IC Photo — Front'),
                                              upload(
                                                  'icBack', 'IC Photo — Back'),
                                              upload(
                                                  'selfie', 'Selfie with IC'),
                                              upload(
                                                'ssm',
                                                'SSM Business Registration Certificate',
                                                optional: true,
                                              ),
                                              upload(
                                                'kkm',
                                                'KKM Food Premises Registration',
                                                optional: true,
                                              ),
                                              upload(
                                                'typhoid',
                                                'Typhoid Vaccination Evidence',
                                              ),
                                              upload(
                                                'kitchen',
                                                'Food Preparation Area Photos',
                                                multiple: true,
                                              ),
                                              FormField<bool>(
                                                initialValue: false,
                                                validator: (value) => value ==
                                                        true
                                                    ? null
                                                    : 'Please accept the agreement to continue.',
                                                builder: (state) => Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    CheckboxListTile(
                                                      contentPadding:
                                                          EdgeInsets.zero,
                                                      controlAffinity:
                                                          ListTileControlAffinity
                                                              .leading,
                                                      value: state.value,
                                                      onChanged: (value) {
                                                        agreed = value ?? false;
                                                        state.didChange(agreed);
                                                      },
                                                      title: const Text(
                                                        'I agree to the Terms of Service and Privacy Policy.',
                                                        style: TextStyle(
                                                            fontSize: 13),
                                                      ),
                                                    ),
                                                    if (state.hasError)
                                                      Text(
                                                        state.errorText!,
                                                        style: TextStyle(
                                                          fontSize: 12,
                                                          color:
                                                              Theme.of(context)
                                                                  .colorScheme
                                                                  .error,
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFFFFD85C),
                          foregroundColor: const Color(0xFF253729),
                          minimumSize: const Size.fromHeight(56),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        onPressed:
                            picking == null && !registering ? next : null,
                        child: Text(
                          registering
                              ? 'Creating account…'
                              : step == 2
                                  ? 'Register'
                                  : 'Continue',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}

class _PhotoGallery extends StatefulWidget {
  const _PhotoGallery({required this.photos, required this.initialIndex});
  final List<Uint8List> photos;
  final int initialIndex;
  @override
  State<_PhotoGallery> createState() => _PhotoGalleryState();
}

class _PhotoGalleryState extends State<_PhotoGallery> {
  late final PageController pages;
  late int index;
  @override
  void initState() {
    super.initState();
    index = widget.initialIndex;
    pages = PageController(initialPage: index);
  }

  @override
  void dispose() {
    pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
        children: [
          Expanded(
            child: PageView.builder(
              controller: pages,
              itemCount: widget.photos.length,
              onPageChanged: (value) => setState(() => index = value),
              itemBuilder: (context, index) => InteractiveViewer(
                minScale: 1,
                maxScale: 5,
                child: Center(
                  child: Image.memory(
                    widget.photos[index],
                    fit: BoxFit.contain,
                    errorBuilder: (_, error, stack) => const Text(
                      'Unable to display this photo.',
                      style: TextStyle(color: Colors.white),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: 'Previous photo',
                  onPressed: index > 0
                      ? () => pages.previousPage(
                            duration: const Duration(milliseconds: 200),
                            curve: Curves.easeOut,
                          )
                      : null,
                  icon: const Icon(Icons.chevron_left),
                  color: Colors.white,
                  disabledColor: Colors.white30,
                ),
                Text(
                  '${index + 1} / ${widget.photos.length}',
                  style: const TextStyle(color: Colors.white),
                ),
                IconButton(
                  tooltip: 'Next photo',
                  onPressed: index < widget.photos.length - 1
                      ? () => pages.nextPage(
                            duration: const Duration(milliseconds: 200),
                            curve: Curves.easeOut,
                          )
                      : null,
                  icon: const Icon(Icons.chevron_right),
                  color: Colors.white,
                  disabledColor: Colors.white30,
                ),
              ],
            ),
          ),
        ],
      );
}

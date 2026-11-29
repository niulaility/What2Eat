import 'package:flutter/material.dart';

import 'admin_universities_repository.dart';
import 'vendor_application_repository.dart';

const _ink = Color(0xFF253729);
const _green = Color(0xFF344B35);
const _muted = Color(0xFF596451);
const _line = Color(0xFFCBD2BE);
const _red = Color(0xFFA3342D);

/// Supported universities: add, edit, turn on or off, and delete unused
/// ones. Off universities are hidden from registration and campus pickers.
class AdminUniversitiesPage extends StatefulWidget {
  const AdminUniversitiesPage({super.key, this.repository});
  final AdminUniversitiesRepository? repository;

  @override
  State<AdminUniversitiesPage> createState() => _AdminUniversitiesPageState();
}

class _AdminUniversitiesPageState extends State<AdminUniversitiesPage> {
  late final AdminUniversitiesRepository _repository =
      widget.repository ?? SupabaseAdminUniversitiesRepository();
  late Future<List<ManagedUniversity>> _universities = _repository
      .loadUniversities();
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _reload() => setState(() {
    _universities = _repository.loadUniversities();
  });

  void _done(String message) {
    _reload();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _edit(
    List<ManagedUniversity> all, [
    ManagedUniversity? university,
  ]) async {
    final message = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _UniversityDialog(
        repository: _repository,
        university: university,
        others: [
          for (final u in all)
            if (u.id != university?.id) u,
        ],
      ),
    );
    if (message != null && mounted) {
      _search.clear();
      _query = '';
      _done(message);
    }
  }

  Future<void> _toggle(ManagedUniversity university) async {
    final turnOff = university.isActive;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(turnOff ? 'Turn off university?' : 'Turn on university?'),
        scrollable: true,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              university.name,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 17),
            ),
            const SizedBox(height: 12),
            Text(
              turnOff
                  ? 'New students and vendors will not be able to choose it. '
                        'People already linked to it keep it.'
                  : 'Students and vendors will be able to choose it again.',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('confirm-toggle-university'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(turnOff ? 'Turn off' : 'Turn on'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(
      () => _repository.setActive(university.id, active: !turnOff),
      '${university.name} was turned ${turnOff ? 'off' : 'on'}.',
    );
  }

  Future<void> _delete(ManagedUniversity university) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete university?'),
        scrollable: true,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              university.name,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 17),
            ),
            const SizedBox(height: 12),
            const Text('No students or vendors use it. This cannot be undone.'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('confirm-remove-university'),
            style: FilledButton.styleFrom(
              backgroundColor: _red,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(
      () => _repository.deleteUniversity(university.id),
      '${university.name} was deleted.',
    );
  }

  Future<void> _run(Future<void> Function() action, String success) async {
    try {
      await action();
      if (mounted) _done(success);
    } on VendorApplicationFailure catch (failure) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(failure.message)));
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<ManagedUniversity>>(
    future: _universities,
    builder: (context, snapshot) {
      final all = snapshot.data ?? const <ManagedUniversity>[];
      final query = _query.trim().toLowerCase();
      final visible =
          all
              .where(
                (u) => '${u.name} ${u.code} ${u.state ?? ''}'
                    .toLowerCase()
                    .contains(query),
              )
              .toList()
            // "Other university" last, like everywhere else in the app.
            ..sort((a, b) {
              if (a.isOther != b.isOther) return a.isOther ? 1 : -1;
              return a.name.toLowerCase().compareTo(b.name.toLowerCase());
            });
      final on = all.where((u) => u.isActive).length;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Universities',
                      style: TextStyle(
                        fontSize: 25,
                        height: 1.3,
                        fontWeight: FontWeight.w600,
                        color: _ink,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      snapshot.hasData
                          ? '${all.length} ${all.length == 1 ? 'university' : 'universities'} · $on offered'
                          : 'Supported campuses',
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.4,
                        color: _muted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              Tooltip(
                message: 'Add university',
                child: SizedBox(
                  width: 48,
                  height: 48,
                  child: FilledButton(
                    key: const ValueKey('add-university'),
                    style: FilledButton.styleFrom(
                      padding: EdgeInsets.zero,
                      backgroundColor: const Color(0xFFFFD85C),
                      foregroundColor: _ink,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    onPressed: snapshot.hasData ? () => _edit(all) : null,
                    child: const Icon(
                      Icons.add,
                      size: 28,
                      semanticLabel: 'Add university',
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          TextField(
            key: const ValueKey('university-search'),
            controller: _search,
            onChanged: (value) => setState(() => _query = value),
            decoration: InputDecoration(
              hintText: 'Search universities',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear search',
                      onPressed: () {
                        _search.clear();
                        setState(() => _query = '');
                      },
                      icon: const Icon(Icons.close),
                    ),
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: const BorderSide(color: _line),
              ),
            ),
          ),
          const SizedBox(height: 20),
          if (snapshot.hasError)
            _Message(
              key: const ValueKey('universities-error'),
              icon: Icons.cloud_off_outlined,
              text: snapshot.error is VendorApplicationFailure
                  ? snapshot.error.toString()
                  : 'Could not load universities.',
              action: TextButton.icon(
                onPressed: _reload,
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'),
              ),
            )
          else if (!snapshot.hasData)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (visible.isEmpty)
            _Message(
              icon: Icons.school_outlined,
              text: all.isEmpty
                  ? 'No universities added yet'
                  : 'No universities match your search',
            ),
          for (final university in visible)
            _UniversityCard(
              university: university,
              onEdit: () => _edit(all, university),
              onToggle: () => _toggle(university),
              onDelete: () => _delete(university),
            ),
        ],
      );
    },
  );
}

class _Message extends StatelessWidget {
  const _Message({
    super.key,
    required this.icon,
    required this.text,
    this.action,
  });
  final IconData icon;
  final String text;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(28),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: _line),
    ),
    child: Column(
      children: [
        Icon(icon, size: 40, color: _muted),
        const SizedBox(height: 12),
        Text(
          text,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 17, height: 1.4),
        ),
        ?action,
      ],
    ),
  );
}

class _UniversityCard extends StatelessWidget {
  const _UniversityCard({
    required this.university,
    required this.onEdit,
    required this.onToggle,
    required this.onDelete,
  });
  final ManagedUniversity university;
  final VoidCallback onEdit, onToggle, onDelete;

  @override
  Widget build(BuildContext context) {
    final u = university;
    final usage = [
      '${u.students} ${u.students == 1 ? 'student' : 'students'}',
      '${u.vendors} ${u.vendors == 1 ? 'vendor' : 'vendors'}',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        key: ValueKey('university-${u.code}'),
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: _line),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onEdit,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 4, 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEEF1E4),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.school_outlined,
                    size: 24,
                    color: u.isActive ? _green : _muted,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        u.name,
                        style: TextStyle(
                          fontSize: 16,
                          height: 1.4,
                          fontWeight: FontWeight.w600,
                          color: u.isActive ? _ink : _muted,
                        ),
                      ),
                      Text(
                        [
                          u.code.toUpperCase(),
                          if (u.state != null) u.state!,
                        ].join(' · '),
                        style: const TextStyle(fontSize: 13, color: _muted),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        usage,
                        style: const TextStyle(fontSize: 13, color: _muted),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        key: ValueKey('university-status-${u.code}'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: u.isActive
                              ? const Color(0xFFEEF1E4)
                              : const Color(0xFFF1F1EF),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          u.isActive ? 'Offered' : 'Turned off',
                          style: const TextStyle(fontSize: 13, color: _green),
                        ),
                      ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  key: ValueKey('university-menu-${u.code}'),
                  tooltip: 'Options for ${u.name}',
                  onSelected: (value) => switch (value) {
                    'edit' => onEdit(),
                    'toggle' => onToggle(),
                    _ => onDelete(),
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'edit', child: Text('Edit')),
                    if (!u.isOther)
                      PopupMenuItem(
                        value: 'toggle',
                        child: Text(u.isActive ? 'Turn off' : 'Turn on'),
                      ),
                    if (!u.isOther && !u.inUse)
                      const PopupMenuItem(
                        value: 'delete',
                        child: Text('Delete', style: TextStyle(color: _red)),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Adds or edits a university. Pops with a confirmation message once saved.
class _UniversityDialog extends StatefulWidget {
  const _UniversityDialog({
    required this.repository,
    required this.others,
    this.university,
  });
  final AdminUniversitiesRepository repository;
  final List<ManagedUniversity> others;
  final ManagedUniversity? university;
  @override
  State<_UniversityDialog> createState() => _UniversityDialogState();
}

class _UniversityDialogState extends State<_UniversityDialog> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.university?.name);
  late final _code = TextEditingController(text: widget.university?.code);
  late final _state = TextEditingController(text: widget.university?.state);
  bool _saving = false;
  String? _error;

  bool get _editing => widget.university != null;

  @override
  void dispose() {
    for (final c in [_name, _code, _state]) {
      c.dispose();
    }
    super.dispose();
  }

  static String _normalize(String value) =>
      value.trim().replaceAll(RegExp(r'\s+'), ' ');

  Future<void> _submit() async {
    if (_saving || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    final draft = (
      name: _normalize(_name.text),
      code: _code.text.trim().toLowerCase(),
      state: _normalize(_state.text),
    );
    try {
      if (_editing) {
        await widget.repository.updateUniversity(widget.university!.id, draft);
      } else {
        await widget.repository.addUniversity(draft);
      }
      if (!mounted) return;
      Navigator.of(context)
          .pop('${draft.name} was ${_editing ? 'saved' : 'added'}.');
    } on VendorApplicationFailure catch (failure) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = failure.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      title: Text(_editing ? 'Edit university' : 'Add university'),
      scrollable: true,
      content: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              key: const ValueKey('university-name'),
              controller: _name,
              enabled: !_saving,
              autofocus: !_editing,
              maxLength: 120,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              autovalidateMode: AutovalidateMode.onUserInteraction,
              decoration: const InputDecoration(
                labelText: 'University name',
                hintText: 'Enter the full university name',
                border: OutlineInputBorder(),
                errorMaxLines: 3,
              ),
              validator: (value) {
                final name = _normalize(value ?? '');
                if (name.length < 3) {
                  return 'Enter a university name with at least 3 characters.';
                }
                if (widget.others.any(
                  (u) => u.name.toLowerCase() == name.toLowerCase(),
                )) {
                  return 'This university is already in the list.';
                }
                return null;
              },
            ),
            const SizedBox(height: 8),
            TextFormField(
              key: const ValueKey('university-code'),
              controller: _code,
              // The built-in "Other university" code is fixed.
              enabled: !_saving && widget.university?.isOther != true,
              maxLength: 20,
              textInputAction: TextInputAction.next,
              autovalidateMode: AutovalidateMode.onUserInteraction,
              decoration: const InputDecoration(
                labelText: 'Short code',
                hintText: 'e.g. UTM',
                border: OutlineInputBorder(),
                errorMaxLines: 3,
              ),
              validator: (value) {
                final code = (value ?? '').trim().toLowerCase();
                if (!RegExp(r'^[a-z0-9][a-z0-9-]{1,19}$').hasMatch(code)) {
                  return 'Use 2 to 20 letters, numbers or dashes.';
                }
                if (code == 'other' && widget.university?.isOther != true) {
                  return 'This code is reserved.';
                }
                if (widget.others.any((u) => u.code == code)) {
                  return 'Another university already uses this code.';
                }
                return null;
              },
            ),
            const SizedBox(height: 8),
            TextFormField(
              key: const ValueKey('university-state'),
              controller: _state,
              enabled: !_saving,
              maxLength: 60,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.done,
              onFieldSubmitted: (_) => _submit(),
              decoration: const InputDecoration(
                labelText: 'State (optional)',
                hintText: 'e.g. Johor',
                border: OutlineInputBorder(),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                key: const ValueKey('university-error'),
                style: const TextStyle(color: _red),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('confirm-add-university'),
          onPressed: _saving ? null : _submit,
          child: _saving
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(_editing ? 'Save' : 'Add'),
        ),
      ],
    ),
  );
}

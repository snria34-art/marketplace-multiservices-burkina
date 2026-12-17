import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/provider_modules.dart';
import '../data/provider_repository.dart';

/// Formulaire d'ajout ou de modification d'une annonce, construit à partir
/// de la description du module.
class ProviderListingFormPage extends ConsumerStatefulWidget {
  const ProviderListingFormPage({super.key, required this.module, this.initial});

  final ProviderModule module;
  final Map<String, dynamic>? initial;

  @override
  ConsumerState<ProviderListingFormPage> createState() =>
      _ProviderListingFormPageState();
}

class _ProviderListingFormPageState extends ConsumerState<ProviderListingFormPage> {
  final _formKey = GlobalKey<FormState>();
  final Map<String, TextEditingController> _text = {};
  final Map<String, String?> _choice = {};
  final Map<String, DateTime?> _dates = {};
  final Map<String, Future<List<Map<String, dynamic>>>> _refs = {};
  bool _saving = false;

  bool get _editing => widget.initial?['id'] != null;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial ?? const <String, dynamic>{};
    final repo = ref.read(providerRepositoryProvider);
    final byModule = <String, Future<List<Map<String, dynamic>>>>{};
    for (final field in widget.module.fields) {
      final value = initial[field.key];
      switch (field.kind) {
        case ProviderFieldKind.choice:
          _choice[field.key] = value?.toString();
        case ProviderFieldKind.reference:
          _choice[field.key] = value?.toString();
          final target = field.refModule;
          if (repo != null && target != null) {
            _refs[field.key] = byModule[target] ??= repo.listings(target);
          }
        case ProviderFieldKind.dateTime:
          _dates[field.key] = DateTime.tryParse('${value ?? ''}')?.toLocal();
        case ProviderFieldKind.money || ProviderFieldKind.integer:
          final number = num.tryParse('${value ?? ''}');
          _text[field.key] = TextEditingController(
            text: number == null ? '' : number.round().toString(),
          );
        case ProviderFieldKind.text || ProviderFieldKind.multiline:
          _text[field.key] = TextEditingController(text: value?.toString() ?? '');
      }
    }
  }

  @override
  void dispose() {
    for (final controller in _text.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _pickDate(ProviderField field) async {
    final now = DateTime.now();
    final current = _dates[field.key] ?? now.add(const Duration(days: 1));
    final day = await showDatePicker(
      context: context,
      initialDate: current.isBefore(now) ? now : current,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 730)),
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(current),
    );
    if (time == null) return;
    setState(() {
      _dates[field.key] = DateTime(day.year, day.month, day.day, time.hour, time.minute);
    });
  }

  Map<String, dynamic> _data() {
    final data = <String, dynamic>{};
    for (final field in widget.module.fields) {
      switch (field.kind) {
        case ProviderFieldKind.choice || ProviderFieldKind.reference:
          data[field.key] = _choice[field.key];
        case ProviderFieldKind.dateTime:
          data[field.key] = _dates[field.key]?.toUtc().toIso8601String();
        case _:
          final value = _text[field.key]?.text.trim() ?? '';
          data[field.key] = value.isEmpty ? null : value;
      }
    }
    return data;
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    for (final field in widget.module.fields) {
      if (field.kind == ProviderFieldKind.dateTime && field.required && _dates[field.key] == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Choisissez : ${field.label}.')),
        );
        return;
      }
    }
    final repo = ref.read(providerRepositoryProvider);
    if (repo == null) return;
    setState(() => _saving = true);
    try {
      await repo.save(
        widget.module.code,
        _data(),
        id: widget.initial?['id']?.toString(),
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(providerErrorMessage(error))),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String? _required(ProviderField field, String? value) {
    if (field.required && (value == null || value.trim().isEmpty)) {
      return 'Obligatoire';
    }
    return null;
  }

  Widget _field(ProviderField field) {
    final locked = _editing && field.createOnly;
    switch (field.kind) {
      case ProviderFieldKind.choice:
        return DropdownButtonFormField<String>(
          initialValue: field.choices.containsKey(_choice[field.key]) ? _choice[field.key] : null,
          decoration: InputDecoration(labelText: field.label, border: const OutlineInputBorder()),
          items: [
            for (final entry in field.choices.entries)
              DropdownMenuItem(value: entry.key, child: Text(entry.value)),
          ],
          validator: (v) => _required(field, v),
          onChanged: locked ? null : (v) => setState(() => _choice[field.key] = v),
        );
      case ProviderFieldKind.reference:
        final target = providerModules[field.refModule];
        return FutureBuilder<List<Map<String, dynamic>>>(
          future: _refs[field.key],
          builder: (context, snapshot) {
            final rows = (snapshot.data ?? const <Map<String, dynamic>>[])
                .where((r) => r['active'] != false || r['id']?.toString() == _choice[field.key])
                .toList();
            final ids = rows.map((r) => r['id']?.toString()).toSet();
            if (snapshot.connectionState == ConnectionState.done && rows.isEmpty) {
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.info_outline),
                title: Text(field.label),
                subtitle: Text(
                  'Ajoutez d’abord ${target?.itemLabel ?? 'un élément'} dans « ${target?.label ?? ''} ».',
                ),
              );
            }
            return DropdownButtonFormField<String>(
              initialValue: ids.contains(_choice[field.key]) ? _choice[field.key] : null,
              isExpanded: true,
              decoration: InputDecoration(labelText: field.label, border: const OutlineInputBorder()),
              items: [
                for (final row in rows)
                  DropdownMenuItem(
                    value: row['id']?.toString(),
                    child: Text(target?.title(row) ?? '', overflow: TextOverflow.ellipsis),
                  ),
              ],
              validator: (v) => _required(field, v),
              onChanged: locked ? null : (v) => setState(() => _choice[field.key] = v),
            );
          },
        );
      case ProviderFieldKind.dateTime:
        final value = _dates[field.key];
        return InputDecorator(
          decoration: InputDecoration(
            labelText: field.required ? '${field.label} *' : field.label,
            border: const OutlineInputBorder(),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(value == null ? 'Non choisi' : providerDateText(value.toIso8601String())),
              ),
              if (value != null && !field.required)
                IconButton(
                  tooltip: 'Effacer',
                  icon: const Icon(Icons.clear),
                  onPressed: () => setState(() => _dates[field.key] = null),
                ),
              TextButton(onPressed: () => _pickDate(field), child: const Text('Choisir')),
            ],
          ),
        );
      case ProviderFieldKind.money || ProviderFieldKind.integer:
        return TextFormField(
          controller: _text[field.key],
          enabled: !locked,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(
            labelText: field.required ? '${field.label} *' : field.label,
            suffixText: field.kind == ProviderFieldKind.money ? 'FCFA' : null,
            border: const OutlineInputBorder(),
          ),
          validator: (v) => _required(field, v),
        );
      case ProviderFieldKind.text || ProviderFieldKind.multiline:
        final multiline = field.kind == ProviderFieldKind.multiline;
        return TextFormField(
          controller: _text[field.key],
          enabled: !locked,
          maxLength: field.maxLength,
          minLines: multiline ? 3 : 1,
          maxLines: multiline ? 6 : 1,
          decoration: InputDecoration(
            labelText: field.required ? '${field.label} *' : field.label,
            hintText: field.hint,
            border: const OutlineInputBorder(),
          ),
          validator: (v) => _required(field, v),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final module = widget.module;
    return Scaffold(
      appBar: AppBar(
        title: Text(_editing ? 'Modifier' : 'Ajouter ${module.itemLabel}'),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (module.reviewed)
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: Text(
                  'Notre équipe vérifie cette annonce avant sa mise en ligne, '
                  'et à nouveau après chaque modification.',
                ),
              ),
            for (final field in module.fields) ...[
              _field(field),
              const SizedBox(height: 12),
            ],
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.check),
              label: const Text('Enregistrer'),
            ),
          ],
        ),
      ),
    );
  }
}

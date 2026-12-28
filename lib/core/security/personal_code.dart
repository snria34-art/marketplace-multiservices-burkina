import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../notifications/push_notification_service.dart';
import '../providers/repository_providers.dart';
import '../theme/app_colors.dart';
import '../format/status_text.dart';

// =============================================================================
// Code personnel des professionnels
// • demandé à chaque ouverture de l'App (et après 2 min en arrière-plan) ;
// • la première saisie du jour ouvre la journée de travail (côté serveur) ;
// • redemandé pour les actions sensibles via [confirmWithPersonalCode].
// Le code ne quitte le téléphone que vers les fonctions Supabase, qui le
// comparent à un hachage bcrypt : il n'est jamais stocké en clair.
// =============================================================================

/// Demande au verrou de se refermer (fin de journée, invitation acceptée…).
final personalCodeRelock = ValueNotifier<int>(0);

class PersonalCodeRepository {
  PersonalCodeRepository(this.client);

  final SupabaseClient client;

  /// Limite d'attente : sur un réseau très lent, l'App ne reste pas bloquée.
  static const timeout = Duration(seconds: 15);

  Future<Map<String, dynamic>> status() async =>
      Map<String, dynamic>.from(await client.rpc('personal_code_status').timeout(timeout) as Map);

  Future<void> setCode(String newCode, {String? currentCode}) async {
    await client.rpc('set_personal_code', params: {
      'p_new_code': newCode,
      'p_current_code': currentCode,
    });
  }

  Future<void> endMyWorkDay() async {
    await client.rpc('end_my_work_day');
  }

  Future<Map<String, dynamic>> verify(String code, {required String purpose}) async =>
      Map<String, dynamic>.from(await client.rpc('verify_personal_code', params: {
        'p_code': code,
        'p_purpose': purpose,
      }) as Map);
}

final personalCodeRepositoryProvider = Provider<PersonalCodeRepository?>((ref) {
  final client = ref.watch(supabaseProvider);
  return client == null ? null : PersonalCodeRepository(client);
});

/// Traduit les erreurs serveur en messages clairs.
String personalCodeError(Object error) {
  final text = error is PostgrestException ? error.message : error.toString();
  const messages = {
    'personal_code_too_simple': 'Code trop simple. Évitez 000000, 123456 ou les suites.',
    'personal_code_format': 'Le code doit contenir exactement 6 chiffres.',
    'personal_code_unchanged': 'Choisissez un code différent de l’ancien.',
    'personal_code_current_required':
        'Pour créer un nouveau code, déconnectez-vous puis reconnectez-vous : '
            'vous aurez ensuite 10 minutes.',
    'personal_code_invalid': 'Code actuel incorrect.',
    'personal_code_locked': 'Trop d’erreurs : réessayez plus tard.',
    'personal_code_required': 'Saisissez votre code personnel pour confirmer.',
    'personal_code_not_set': 'Créez d’abord votre code personnel.',
  };
  for (final entry in messages.entries) {
    if (text.contains(entry.key)) return entry.value;
  }
  return 'Vérification impossible. Vérifiez votre connexion et réessayez.';
}

String _lockMessage(Object? lockedUntil) {
  final until = DateTime.tryParse(lockedUntil?.toString() ?? '')?.toLocal();
  if (until == null) return 'Trop d’erreurs : réessayez plus tard.';
  final h = until.hour.toString().padLeft(2, '0');
  final m = until.minute.toString().padLeft(2, '0');
  return 'Trop d’erreurs. Code bloqué jusqu’à $h:$m.';
}

// -----------------------------------------------------------------------------
// Pavé numérique à 6 chiffres
// -----------------------------------------------------------------------------
class PersonalCodePad extends StatefulWidget {
  const PersonalCodePad({
    super.key,
    required this.title,
    required this.onCompleted,
    this.subtitle,
    this.error,
    this.busy = false,
  });

  final String title;
  final String? subtitle;
  final String? error;
  final bool busy;
  final Future<void> Function(String code) onCompleted;

  @override
  State<PersonalCodePad> createState() => PersonalCodePadState();
}

class PersonalCodePadState extends State<PersonalCodePad> {
  String _code = '';

  void clear() => setState(() => _code = '');

  Future<void> _tap(String digit) async {
    if (widget.busy || _code.length >= 6) return;
    setState(() => _code += digit);
    if (_code.length == 6) {
      final code = _code;
      await widget.onCompleted(code);
      if (mounted) setState(() => _code = '');
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget key(String label, {VoidCallback? onTap, IconData? icon}) => Expanded(
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: SizedBox(
              height: 60,
              child: TextButton(
                style: TextButton.styleFrom(
                  backgroundColor: const Color(0xFFF3F3F3),
                  foregroundColor: const Color(0xFF222222),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: widget.busy ? null : (onTap ?? () => _tap(label)),
                child: icon != null
                    ? Icon(icon, semanticLabel: 'Effacer')
                    : Text(label, style: const TextStyle(fontSize: 24)),
              ),
            ),
          ),
        );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          widget.title,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
        ),
        if (widget.subtitle != null) ...[
          const SizedBox(height: 6),
          Text(
            widget.subtitle!,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Color(0xFF666666), fontSize: 15),
          ),
        ],
        const SizedBox(height: 20),
        Semantics(
          label: '${_code.length} chiffres saisis sur 6',
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < 6; i++)
                Container(
                  margin: const EdgeInsets.symmetric(horizontal: 7),
                  width: 16,
                  height: 16,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i < _code.length
                        ? AppColors.red
                        : const Color(0xFFDDDDDD),
                  ),
                ),
            ],
          ),
        ),
        SizedBox(
          height: 44,
          child: Center(
            child: widget.busy
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.5),
                  )
                : Text(
                    widget.error ?? '',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: AppColors.danger, fontSize: 14),
                  ),
          ),
        ),
        for (final row in const [
          ['1', '2', '3'],
          ['4', '5', '6'],
          ['7', '8', '9'],
        ])
          Row(children: [for (final d in row) key(d)]),
        Row(
          children: [
            const Expanded(child: SizedBox()),
            key('0'),
            key(
              '',
              icon: Icons.backspace_outlined,
              onTap: () {
                if (_code.isNotEmpty) {
                  setState(() => _code = _code.substring(0, _code.length - 1));
                }
              },
            ),
          ],
        ),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// Verrou global de l'App pour les comptes professionnels
// -----------------------------------------------------------------------------
enum _GateMode { loading, open, setup, confirm, unlock, reset, resetConfirm, dayClosed }

class PersonalCodeGate extends ConsumerStatefulWidget {
  const PersonalCodeGate({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<PersonalCodeGate> createState() => _PersonalCodeGateState();
}

class _PersonalCodeGateState extends ConsumerState<PersonalCodeGate>
    with WidgetsBindingObserver {
  static const _relockAfter = Duration(minutes: 2);

  _GateMode _mode = _GateMode.loading;
  String? _userId;
  String? _firstEntry;
  String? _error;
  String? _info;
  bool _busy = false;
  DateTime? _pausedAt;
  StreamSubscription<AuthState>? _authSubscription;
  Timer? _closeTimer;
  DateTime? _closedAt;
  // Dernière réponse connue : ce compte doit-il saisir un code ? (null = pas encore su)
  bool? _required;
  // La vérification n'a pas pu se faire (réseau) : écran « Réessayer ».
  bool _checkFailed = false;

  void _onRelock() => _refresh(force: true);

  /// Programme la fermeture automatique à l'heure de descente du fournisseur.
  void _scheduleClose(Object? closesAt) {
    _closeTimer?.cancel();
    final at = DateTime.tryParse(closesAt?.toString() ?? '');
    if (at == null) return;
    final delay = at.difference(DateTime.now().toUtc());
    if (delay.isNegative) return;
    _closeTimer = Timer(delay + const Duration(seconds: 5), () => _refresh(force: true));
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    personalCodeRelock.addListener(_onRelock);
    _authSubscription = ref
        .read(supabaseProvider)
        ?.auth
        .onAuthStateChange
        .listen((_) => _refresh());
    _refresh();
  }

  @override
  void dispose() {
    _closeTimer?.cancel();
    personalCodeRelock.removeListener(_onRelock);
    _authSubscription?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _pausedAt = DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      final paused = _pausedAt;
      _pausedAt = null;
      if (paused != null &&
          DateTime.now().difference(paused) > _relockAfter &&
          _mode == _GateMode.open &&
          _userId != null &&
          _required == true) {
        _refresh(force: true);
      }
    }
  }

  Future<void> _refresh({bool force = false}) async {
    final client = ref.read(supabaseProvider);
    final repo = ref.read(personalCodeRepositoryProvider);
    final user = client?.auth.currentUser;

    if (user == null || repo == null) {
      if (mounted) {
        setState(() {
          _userId = null;
          _mode = _GateMode.open;
        });
      }
      return;
    }
    if (!force && user.id == _userId && _mode != _GateMode.loading) return;
    if (user.id != _userId) _required = null;
    _userId = user.id;
    if (mounted) {
      setState(() {
        _checkFailed = false;
        // Un client sans code garde l'App ouverte pendant la vérification.
        if (_required != false) _mode = _GateMode.loading;
      });
    }

    try {
      final status = await repo.status();
      if (!mounted) return;
      _scheduleClose(status['closes_at']);
      _required = status['required'] == true;
      setState(() {
        _error = status['locked_until'] != null
            ? _lockMessage(status['locked_until'])
            : null;
        _info = null;
        _closedAt = DateTime.tryParse(status['closes_at']?.toString() ?? '')?.toLocal();
        _mode = status['required'] != true
            ? _GateMode.open
            : status['day_closed'] == true
                ? _GateMode.dayClosed
                : status['has_code'] == true
                    ? _GateMode.unlock
                    : _GateMode.setup;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        if (_required == false) {
          // Compte client sans code : rien à verrouiller.
          _mode = _GateMode.open;
        } else {
          // Compte pro ou pas encore su : fermé par défaut, mais avec
          // « Réessayer » au lieu d'un clavier de code inutile.
          _checkFailed = true;
          _mode = _GateMode.unlock;
          _error = null;
        }
      });
    }
  }

  Future<void> _onCode(String code) async {
    final repo = ref.read(personalCodeRepositoryProvider);
    if (repo == null) return;

    switch (_mode) {
      case _GateMode.setup:
      case _GateMode.reset:
        setState(() {
          _firstEntry = code;
          _error = null;
          _mode = _mode == _GateMode.setup
              ? _GateMode.confirm
              : _GateMode.resetConfirm;
        });
        return;
      case _GateMode.confirm:
      case _GateMode.resetConfirm:
        if (code != _firstEntry) {
          setState(() {
            _error = 'Les deux codes ne correspondent pas. Recommencez.';
            _mode = _mode == _GateMode.confirm ? _GateMode.setup : _GateMode.reset;
          });
          return;
        }
        setState(() => _busy = true);
        try {
          await repo.setCode(code);
          await _unlockWith(repo, code);
        } catch (error) {
          if (!mounted) return;
          setState(() {
            _error = personalCodeError(error);
            _mode = _mode == _GateMode.confirm ? _GateMode.setup : _GateMode.reset;
          });
        } finally {
          if (mounted) setState(() => _busy = false);
        }
        return;
      case _GateMode.unlock:
        setState(() => _busy = true);
        try {
          await _unlockWith(repo, code);
        } catch (error) {
          if (mounted) setState(() => _error = personalCodeError(error));
        } finally {
          if (mounted) setState(() => _busy = false);
        }
        return;
      case _GateMode.loading:
      case _GateMode.open:
      case _GateMode.dayClosed:
        return;
    }
  }

  Future<void> _unlockWith(PersonalCodeRepository repo, String code) async {
    final result = await repo.verify(code, purpose: 'UNLOCK');
    if (!mounted) return;
    if (result['ok'] == true) {
      setState(() {
        _mode = _GateMode.open;
        _error = null;
        _firstEntry = null;
      });
      _scheduleClose(result['closes_at']);
      if (result['first_unlock_today'] == true) {
        final started = DateTime.tryParse(result['day_started_at']?.toString() ?? '')
            ?.toLocal();
        if (started != null) {
          final h = started.hour.toString().padLeft(2, '0');
          final m = started.minute.toString().padLeft(2, '0');
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(content: Text('Journée ouverte à $h:$m. Bon travail !')),
          );
        }
      }
      return;
    }
    if (result['day_closed'] == true) {
      setState(() {
        _closedAt =
            DateTime.tryParse(result['closed_at']?.toString() ?? '')?.toLocal();
        _mode = _GateMode.dayClosed;
        _error = null;
      });
      return;
    }
    setState(() {
      _error = result['locked_until'] != null
          ? _lockMessage(result['locked_until'])
          : 'Code incorrect. Encore ${countText(result['remaining_attempts'], 'essai(s)')} '
              'avant blocage.';
    });
  }

  Future<void> _signOut() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    setState(() => _busy = true);
    try {
      await PushNotificationService.instance
          .signOutAndDeactivateCurrentDevice(client: client);
    } catch (_) {
      await client.auth.signOut();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_mode == _GateMode.open) return widget.child;

    if (_checkFailed) {
      return Stack(
        children: [
          ExcludeSemantics(child: AbsorbPointer(child: widget.child)),
          Positioned.fill(
            child: Material(
              color: Colors.white,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.wifi_off, size: 52, color: AppColors.red),
                      const SizedBox(height: 16),
                      const Text(
                        'Connexion impossible',
                        style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Vérifiez votre connexion internet, puis réessayez.',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 16, color: Color(0xFF555555)),
                      ),
                      const SizedBox(height: 24),
                      FilledButton.icon(
                        onPressed: _busy ? null : () => _refresh(force: true),
                        icon: const Icon(Icons.refresh),
                        label: const Text('Réessayer'),
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: _busy ? null : _signOut,
                        child: const Text('Se déconnecter'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }

    if (_mode == _GateMode.dayClosed) {
      final at = _closedAt;
      final hour = at == null
          ? ''
          : ' à ${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
      return Stack(
        children: [
          ExcludeSemantics(child: AbsorbPointer(child: widget.child)),
          Positioned.fill(
            child: Material(
              color: Colors.white,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.nightlight_round,
                          size: 56, color: AppColors.red),
                      const SizedBox(height: 16),
                      const Text(
                        'Journée terminée',
                        style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Votre fournisseur a fermé l’App$hour. '
                        'Elle rouvrira demain. Bon repos !',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 16, color: Color(0xFF555555)),
                      ),
                      const SizedBox(height: 24),
                      TextButton(
                        onPressed: _busy ? null : _signOut,
                        child: const Text('Se déconnecter'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }

    final (title, subtitle) = switch (_mode) {
      _GateMode.setup => (
          'Créez votre code personnel',
          '6 chiffres, rien que pour vous. Ne le donnez à personne, '
              'pas même à un collègue.'
        ),
      _GateMode.confirm => ('Confirmez votre code', 'Saisissez-le une deuxième fois.'),
      _GateMode.reset => (
          'Nouveau code personnel',
          'Choisissez un nouveau code à 6 chiffres.'
        ),
      _GateMode.resetConfirm => ('Confirmez le nouveau code', null),
      _ => ('Code personnel', 'Saisissez votre code pour ouvrir l’App.'),
    };

    return Stack(
      children: [
        // L'App reste montée derrière, mais inaccessible.
        ExcludeSemantics(child: AbsorbPointer(child: widget.child)),
        Positioned.fill(
          child: Material(
            color: Colors.white,
            child: SafeArea(
              child: _mode == _GateMode.loading
                  ? const Center(child: CircularProgressIndicator())
                  : SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(24, 32, 24, 16),
                      child: Column(
                        children: [
                          const Icon(Icons.lock_outline,
                              size: 44, color: AppColors.red),
                          const SizedBox(height: 12),
                          PersonalCodePad(
                            key: ValueKey(_mode),
                            title: title,
                            subtitle: _info ?? subtitle,
                            error: _error,
                            busy: _busy,
                            onCompleted: _onCode,
                          ),
                          const SizedBox(height: 12),
                          if (_mode == _GateMode.unlock)
                            TextButton(
                              onPressed: _busy
                                  ? null
                                  : () => setState(() {
                                        _mode = _GateMode.reset;
                                        _error = null;
                                        _info =
                                            'Possible seulement dans les 10 minutes '
                                            'qui suivent une connexion.';
                                      }),
                              child: const Text('Code oublié ?'),
                            ),
                          if (_mode == _GateMode.reset ||
                              _mode == _GateMode.resetConfirm)
                            TextButton(
                              onPressed: () => setState(() {
                                _mode = _GateMode.unlock;
                                _error = null;
                                _info = null;
                              }),
                              child: const Text('Retour'),
                            ),
                          TextButton(
                            onPressed: _busy ? null : _signOut,
                            child: const Text(
                              'Se déconnecter',
                              style: TextStyle(color: Color(0xFF757575)),
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
          ),
        ),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// Confirmation d'une action sensible (retrait, remboursement…)
// -----------------------------------------------------------------------------
Future<bool> confirmWithPersonalCode(
  BuildContext context,
  WidgetRef ref, {
  String reason = 'Confirmez avec votre code personnel.',
}) async {
  final repo = ref.read(personalCodeRepositoryProvider);
  if (repo == null) return false;

  final confirmed = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) {
      String? error;
      var busy = false;
      return StatefulBuilder(
        builder: (context, setSheetState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: PersonalCodePad(
              title: 'Action sensible',
              subtitle: reason,
              error: error,
              busy: busy,
              onCompleted: (code) async {
                setSheetState(() {
                  busy = true;
                  error = null;
                });
                try {
                  final result = await repo.verify(code, purpose: 'SENSITIVE');
                  if (result['ok'] == true) {
                    if (sheetContext.mounted) Navigator.of(sheetContext).pop(true);
                    return;
                  }
                  setSheetState(() {
                    error = result['locked_until'] != null
                        ? _lockMessage(result['locked_until'])
                        : 'Code incorrect. Encore ${result['remaining_attempts']} '
                            'essai(s).';
                  });
                } catch (e) {
                  setSheetState(() => error = personalCodeError(e));
                } finally {
                  if (sheetContext.mounted) setSheetState(() => busy = false);
                }
              },
            ),
          ),
        ),
      );
    },
  );
  return confirmed == true;
}

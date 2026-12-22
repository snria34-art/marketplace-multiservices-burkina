import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../transport_agent_labels.dart';
import '../data/transport_agent_repository.dart';

/// Préfixe du code QR d'un billet de bus.
const busTicketQrPrefix = 'BILLET:';

/// Lit le numéro de billet dans un code scanné ou tapé.
/// Renvoie null si ce n'est pas un billet.
String? busTicketIdFrom(String raw) {
  var value = raw.trim();
  if (value.toUpperCase().startsWith(busTicketQrPrefix)) value = value.substring(busTicketQrPrefix.length).trim();
  final ok = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$').hasMatch(value);
  return ok ? value.toLowerCase() : null;
}

/// La compagnie scanne le billet du voyageur à l'embarquement.
/// La base refuse un billet d'une autre compagnie, pas payé ou déjà scanné.
class BusTicketScanPage extends ConsumerStatefulWidget {
  const BusTicketScanPage({super.key});

  @override
  ConsumerState<BusTicketScanPage> createState() => _BusTicketScanPageState();
}

class _BusTicketScanPageState extends ConsumerState<BusTicketScanPage> {
  final MobileScannerController _scanner = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  bool _busy = false;
  String? _message;
  bool _ok = false;
  String? _last;

  @override
  void dispose() {
    unawaited(_scanner.dispose());
    super.dispose();
  }

  Future<void> _check(String raw, {required bool typed}) async {
    if (_busy) return;
    if (!typed && raw == _last) return;
    _last = raw;
    final id = busTicketIdFrom(raw);
    if (id == null) {
      setState(() {
        _ok = false;
        _message = 'Ce code n’est pas un billet de bus.';
      });
      return;
    }
    final repo = ref.read(transportAgentRepositoryProvider);
    if (repo == null) return;
    setState(() => _busy = true);
    try {
      final first = await repo.validateTicket(id);
      if (!mounted) return;
      setState(() {
        _ok = first;
        _message = first ? 'Billet valable : le voyageur peut monter.' : 'Ce billet a déjà été scanné.';
      });
    } catch (error) {
      if (!mounted) return;
      final text = '$error';
      setState(() {
        _ok = false;
        _message = text.contains('ticket_not_payable')
            ? 'Ce billet n’est pas payé.'
            : text.contains('ticket_validation_not_authorized')
                ? 'Ce billet est celui d’une autre compagnie.'
                : text.contains('ticket_not_found')
                    ? 'Billet inconnu.'
                    : transportErrorMessage(error);
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _type() async {
    final c = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Saisir le code du billet'),
        content: TextField(controller: c, decoration: const InputDecoration(labelText: 'Code inscrit sous le QR')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(d, c.text), child: const Text('Vérifier')),
        ],
      ),
    );
    c.dispose();
    if (value != null && mounted) await _check(value, typed: true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Scanner un billet'),
        actions: [IconButton(onPressed: _type, icon: const Icon(Icons.keyboard), tooltip: 'Saisir le code')],
      ),
      body: Column(
        children: [
          Expanded(
            child: MobileScanner(
              controller: _scanner,
              onDetect: (capture) {
                for (final code in capture.barcodes) {
                  final raw = code.rawValue;
                  if (raw != null && raw.isNotEmpty) {
                    _check(raw, typed: false);
                    break;
                  }
                }
              },
              errorBuilder: (context, error) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('La caméra ne s’ouvre pas.', textAlign: TextAlign.center),
                      const SizedBox(height: 8),
                      FilledButton(onPressed: _type, child: const Text('Saisir le code du billet')),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            color: _message == null
                ? Colors.white
                : _ok
                    ? const Color(0xFFE6F6EA)
                    : const Color(0xFFFDECEC),
            child: Text(
              _busy ? 'Vérification…' : (_message ?? 'Visez le code QR du billet.'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }
}

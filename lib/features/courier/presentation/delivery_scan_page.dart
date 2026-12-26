import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../../core/providers/repository_providers.dart';
import '../../delivery/delivery_qr.dart';
import 'courier_labels.dart';
import '../../../core/theme/app_colors.dart';

/// Écran du livreur : scanne le code QR du client pour confirmer la remise du colis.
/// Le serveur vérifie que c'est bien le livreur désigné, que le code est le bon,
/// qu'il n'a pas expiré et qu'il n'a jamais servi. Renvoie true si le colis est livré.
class DeliveryScanPage extends ConsumerStatefulWidget {
  const DeliveryScanPage({super.key, required this.packageId});

  final String packageId;

  @override
  ConsumerState<DeliveryScanPage> createState() => _DeliveryScanPageState();
}

class _DeliveryScanPageState extends ConsumerState<DeliveryScanPage> {
  final MobileScannerController _scanner = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.normal,
  );
  bool _busy = false;
  bool _done = false;
  String? _message;
  bool _messageIsError = false;
  String? _lastRejected;

  @override
  void dispose() {
    unawaited(_scanner.dispose());
    super.dispose();
  }

  Future<void> _submit(String raw, {required bool typed}) async {
    if (_busy || _done) return;
    final value = raw.trim();
    // Même code QR déjà refusé à l'instant : on ne le renvoie pas en boucle.
    if (!typed && value == _lastRejected) return;
    final local = deliveryScanLocalProblem(value, widget.packageId);
    if (local != null) {
      setState(() {
        _message = local;
        _messageIsError = true;
        _lastRejected = value;
      });
      return;
    }
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    setState(() {
      _busy = true;
      _message = 'Vérification…';
      _messageIsError = false;
    });
    try {
      final result = await client.rpc('courier_confirm_delivery_qr', params: {
        'p_package_id': widget.packageId,
        'p_code': value,
      });
      final status = result is Map ? result['status']?.toString() : null;
      if (!mounted) return;
      if (status == 'delivered') {
        setState(() {
          _done = true;
          _message = deliveryScanStatusMessage(status);
          _messageIsError = false;
        });
        await _scanner.stop();
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        if (!mounted) return;
        final navigator = Navigator.of(context);
        if (navigator.canPop()) {
          navigator.pop(true);
        } else {
          context.go('/courier');
        }
        return;
      }
      setState(() {
        _message = deliveryScanStatusMessage(status);
        _messageIsError = true;
        _lastRejected = value;
      });
    } catch (error) {
      if (!mounted) return;
      // Erreur réseau ou serveur : le même code peut être retenté.
      setState(() {
        _message = courierActionError(error);
        _messageIsError = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _typeBackupCode() async {
    final controller = TextEditingController();
    String? errorText;
    final code = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Code de secours du client'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Si le code QR ne se lit pas, le client peut afficher un code de '
                'secours à 6 chiffres dans sa commande (« Le livreur ne peut pas scanner ? »).',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                autofocus: true,
                keyboardType: TextInputType.number,
                maxLength: 6,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                onChanged: (_) {
                  if (errorText != null) setLocal(() => errorText = null);
                },
                decoration: InputDecoration(
                  labelText: 'Code à 6 chiffres',
                  errorText: errorText,
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: () {
                final value = controller.text.replaceAll(RegExp(r'\D'), '');
                if (isDeliveryBackupCode(value)) {
                  Navigator.pop(ctx, value);
                } else {
                  setLocal(() => errorText = 'Le code doit avoir 6 chiffres.');
                }
              },
              child: const Text('Valider'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (code != null) await _submit(code, typed: true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: const Text('Scanner le code QR du client'),
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
      ),
      body: Column(
        children: [
          Expanded(
            child: Stack(
              alignment: Alignment.center,
              children: [
                MobileScanner(
                  controller: _scanner,
                  onDetect: (capture) {
                    for (final code in capture.barcodes) {
                      final raw = code.rawValue;
                      if (raw != null && raw.isNotEmpty) {
                        _submit(raw, typed: false);
                        break;
                      }
                    }
                  },
                  errorBuilder: (context, error) => _CameraProblem(
                    onTypeCode: _typeBackupCode,
                  ),
                ),
                // Cadre de visée, caché si la caméra ne s'ouvre pas.
                ValueListenableBuilder<MobileScannerState>(
                  valueListenable: _scanner,
                  builder: (context, state, _) => state.error != null
                      ? const SizedBox.shrink()
                      : IgnorePointer(
                          child: Container(
                            width: 240,
                            height: 240,
                            decoration: BoxDecoration(
                              border: Border.all(color: Colors.white, width: 3),
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                        ),
                ),
                if (_busy) const CircularProgressIndicator(color: Colors.white),
              ],
            ),
          ),
          Container(
            width: double.infinity,
            color: Colors.white,
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _message ??
                      'Demandez au client d’ouvrir sa commande dans l’App et visez son code QR. '
                          'Le code ne sert qu’une fois.',
                  key: const ValueKey('delivery-scan-message'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: _message == null
                        ? const Color(0xFF44524A)
                        : _messageIsError
                            ? AppColors.danger
                            : AppColors.green,
                    fontWeight: _message == null ? FontWeight.normal : FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: _busy || _done ? null : _typeBackupCode,
                  icon: const Icon(Icons.dialpad),
                  label: const Text('Saisir le code de secours'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CameraProblem extends StatelessWidget {
  const _CameraProblem({required this.onTypeCode});

  final VoidCallback onTypeCode;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.black,
      padding: const EdgeInsets.all(24),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.no_photography_outlined, color: Colors.white, size: 48),
          const SizedBox(height: 12),
          const Text(
            'La caméra ne s’ouvre pas. Autorisez la caméra pour l’App, '
            'ou demandez au client son code de secours.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: onTypeCode,
            icon: const Icon(Icons.dialpad),
            label: const Text('Saisir le code de secours'),
          ),
        ],
      ),
    );
  }
}

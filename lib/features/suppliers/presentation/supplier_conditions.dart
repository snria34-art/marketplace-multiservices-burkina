import 'package:material_ui/material_ui.dart';

import '../../../core/format/fcfa_text.dart';
import '../../../core/theme/app_colors.dart';
import '../data/suppliers_repository.dart';

/// Lignes « Conditions du fournisseur » : (icône, intitulé, valeur).
/// Une valeur absente n'est pas affichée.
List<(IconData, String, String)> supplierConditionRows(
  Map<String, dynamic>? c,
) {
  if (c == null) return const [];
  final rows = <(IconData, String, String)>[];
  final delay = shippingDelayLabel(c['handling_hours']);
  if (delay != null) {
    rows.add((
      Icons.local_shipping_outlined,
      'Délai d’expédition',
      delay.replaceFirst('Expédié sous', 'Sous'),
    ));
  }
  final moq = int.tryParse('${c['min_order_qty']}');
  if (moq != null) {
    final q = moq < 1 ? 1 : moq;
    rows.add((
      Icons.inventory_2_outlined,
      'Commande minimum',
      'Dès $q pièce${q > 1 ? 's' : ''}',
    ));
  }
  final discount = num.tryParse('${c['best_discount_percent']}');
  final fromQty = int.tryParse('${c['wholesale_from_qty']}');
  if (discount != null && discount > 0 && fromQty != null) {
    rows.add((
      Icons.sell_outlined,
      'Prix de gros',
      'Jusqu’à −${percentText(discount)} %, dès $fromQty pièces',
    ));
  }
  final place = supplierPlace(c['city']?.toString(), c['area']?.toString());
  if (place != null) rows.add((Icons.place_outlined, 'Ville', place));
  final years = int.tryParse('${c['years_active']}');
  if (years != null) {
    rows.add((Icons.history, 'Sur l’App', supplierYearsLabel(years)));
  }
  if (c['verified'] == true) {
    rows.add((Icons.verified, 'Entreprise', 'Vérifiée par l’équipe'));
  }
  return rows;
}

/// Encadré de la page /vendeurs/{id} : délai, commande minimum, prix de
/// gros et contact par la messagerie de l'App.
class SupplierConditionsCard extends StatelessWidget {
  const SupplierConditionsCard({
    super.key,
    required this.conditions,
    required this.onContact,
  });

  final Future<Map<String, dynamic>?> conditions;
  final VoidCallback onContact;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>?>(
      future: conditions,
      builder: (context, snap) {
        final rows = supplierConditionRows(snap.data);
        return Container(
          color: Colors.white,
          margin: const EdgeInsets.only(top: 8),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Conditions du fournisseur',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 6),
              for (final (icon, label, value) in rows)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    children: [
                      Icon(icon, size: 18, color: AppColors.greenDark),
                      const SizedBox(width: 8),
                      Text(
                        label,
                        style: const TextStyle(
                          fontSize: 13,
                          color: Color(0xFF555555),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          value,
                          textAlign: TextAlign.right,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              if (rows.isEmpty && snap.connectionState != ConnectionState.done)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 6),
                  child: LinearProgressIndicator(),
                ),
              const SizedBox(height: 6),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: AppColors.red),
                  onPressed: onContact,
                  icon: const Icon(Icons.chat_bubble_outline, size: 18),
                  label: const Text('Contacter le fournisseur'),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Bandeau d'un fournisseur qui n'a pas encore de photo de couverture.
class SupplierDefaultBanner extends StatelessWidget {
  const SupplierDefaultBanner({super.key, this.height = 90});

  final double height;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height,
      width: double.infinity,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.red, AppColors.redDark, AppColors.greenDark],
        ),
      ),
      alignment: Alignment.centerRight,
      padding: const EdgeInsets.only(right: 20),
      child: Icon(
        Icons.storefront,
        size: 56,
        color: Colors.white.withValues(alpha: 0.25),
      ),
    );
  }
}

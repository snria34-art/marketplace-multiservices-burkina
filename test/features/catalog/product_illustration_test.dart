import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/catalog/presentation/widgets/product_illustration.dart';

void main() {
  test('pictogramme tiré du nom du produit', () {
    expect(productEmoji('Riz local de Bagré 50 kg'), '🍚');
    expect(productEmoji('Smartphone Android 6,5" 128 Go'), '📱');
    expect(productEmoji('Téléphone simple double SIM'), '📱');
    expect(productEmoji('Écouteurs sans fil'), '🎧');
    expect(productEmoji('Beurre de karité pur 500 g'), '🧴');
    expect(productEmoji('Mil local 10 kg'), '🌾');
    expect(productEmoji('Sac en cuir de Ouaga'), '👜');
    expect(productEmoji('Kit solaire 100 W'), '☀️');
    expect(productEmoji('Savon au karité (lot de 6)'), '🧼');
    expect(productEmoji('Lampe solaire rechargeable'), '🔦');
  });

  test('même nom = mêmes couleurs', () {
    expect(illustrationColors('Riz parfumé 25 kg'), illustrationColors('Riz parfumé 25 kg'));
  });
}

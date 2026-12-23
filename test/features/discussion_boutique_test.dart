import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/shop_chat/presentation/shop_chat_pages.dart';

void main() {
  test('quatre questions rapides, en français', () {
    expect(kQuickShopQuestions, hasLength(4));
    expect(kQuickShopQuestions, contains('Puis-je payer à la livraison ?'));
  });

  test('texte envoyé avec l’article : nom et prix lisibles', () {
    expect(shopChatProductText('Riz parfumé 25 kg', 16500.0),
        'Je vous écris au sujet de cet article : Riz parfumé 25 kg (16 500 FCFA).');
  });

  test('le message d’accueil dit qu’il est automatique ailleurs, pas de promesse ferme', () {
    expect(kShopWelcomeText, contains('en général'));
  });
}

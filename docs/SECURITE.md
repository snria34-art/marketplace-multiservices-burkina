# Sécurité et anti-fraude (5 décembre 2026)

## Protections en place

| Risque | Protection |
|---|---|
| Faux avis, fausses ventes | Achat dans sa propre boutique bloqué (propriétaire et vendeurs). Avis réservés aux acheteurs livrés dans les 7 jours. |
| Commandes fantômes (paiement à la livraison) | 10 commandes/heure, 5 commandes impayées/24 h au maximum ; alerte si beaucoup d'annulations. |
| Contournement de la plateforme, arnaques | Numéros de téléphone et liens WhatsApp/Telegram masqués dans les discussions acheteur ↔ boutique et dans leurs notifications. Le téléphone de l'acheteur n'est jamais transmis aux boutiques. |
| Spam | 30 messages / 5 min, 10 questions / heure, 5 signalements / jour. |
| Faux fournisseurs ou livreurs | Pièce d'identité recto/verso + photo du visage à l'appareil photo ; une pièce = un seul compte ; validation par l'administrateur. |
| Comptes multiples (abus de coupons) | Alerte si un même téléphone de livraison sert à plusieurs comptes ; un coupon par compte. |
| Accès aux données | Sécurité au niveau des lignes (RLS) sur toutes les tables, fonctions serveur pour toute écriture sensible, code personnel exigé pour les actions d'administration, comptes suspendus bloqués partout. |
| Paiements | Montants recalculés côté serveur, clés idempotentes, webhooks vérifiés, clés uniquement dans les secrets Supabase. |
| Téléphone volé / copie de l'appli | Sauvegarde Android désactivée (la session ne peut pas être extraite), HTTPS obligatoire, code de la version Play Store obscurci. |

Les alertes arrivent dans **Administration → Sécurité et fraude** (notification aux administrateurs pour les alertes élevées). Depuis cette page : « Traité » ou « Suspendre le compte ».

## Réglages à faire par le propriétaire (Supabase → Authentication)

1. **Sign In / Providers → Email** : longueur minimale du mot de passe **8**, exiger lettres et chiffres.
2. **Attack Protection** : activer la protection contre les mots de passe divulgués (offre Pro uniquement).
3. **Attack Protection → CAPTCHA** (plus tard) : Cloudflare Turnstile gratuit ; demande une petite modification de l'application.
4. **Rate Limits** : garder les valeurs actuelles (30 e-mails/h).
5. Supprimer les jetons d'accès qui ne servent plus (Account → Access Tokens).

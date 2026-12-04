# Cloud Shell : voir et tester l'application dans le navigateur

Ouvrir : https://shell.cloud.google.com (compte Gmail).

## Première fois (une seule commande)

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/snria34-art/marketplace-multiservices-burkina/claude/app-android-2026-12-03/scripts/cloudshell.sh) installer
```

Si le dossier `~/marketplace-multiservices-burkina` existe déjà :

```bash
bash ~/marketplace-multiservices-burkina/scripts/cloudshell.sh installer
```

Cela installe Flutter, télécharge l'application, la construit, lance l'aperçu,
crée la commande courte `mp` et relance l'aperçu automatiquement à chaque
ouverture de Cloud Shell.

## Ensuite

| Commande | Effet |
|---|---|
| `mp maj` | Dernière version + reconstruction + relance de l'aperçu |
| `mp demarrer` | Relance seulement l'aperçu (après une mise en veille) |
| `mp lien` | Adresse de l'aperçu |
| `mp verifier` | Analyse du code + tests automatiques |
| `mp etat` | Version, aperçu, Flutter |
| `mp arreter` | Arrête l'aperçu |

Ne faites pas de `git commit` / `git push` depuis Cloud Shell.

## Sécurité

Seule la clé **publique** de l'application est utilisée. Les clés secrètes
(paiement, SMTP Brevo, OpenAI, SMS) restent dans Supabase → Edge Functions →
Secrets, jamais dans Cloud Shell ni dans le dépôt.

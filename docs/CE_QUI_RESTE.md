# Ce qui reste à faire par le propriétaire (4 décembre 2026)

Ce qui est fait dans l'application et la base : photos d'exemple (24 produits, 4 plats),
3 bannières, restaurant de démonstration « Maquis Démo Ouaga », vérification d'identité
des fournisseurs et livreurs, code de connexion par e-mail, connexion par SMS (prête),
fiche Play Store, icône, bannière Play et construction de l'AAB signé.

Aucune clé ne doit être envoyée dans une discussion : elles se mettent dans
Supabase → Edge Functions → Secrets (ou GitHub → Settings → Secrets pour la signature Android).

| N° | Élément | Ce que vous devez faire |
|---|---|---|
| 1 | Mobile Money | Ouvrir un compte marchand CinetPay (et/ou Wave Business). Secrets Supabase : `CINETPAY_API_KEY`, `CINETPAY_SITE_ID`, `CINETPAY_SECRET_KEY` ; pour Wave : `WAVE_API_KEY`, `WAVE_SIGNING_SECRET`, `WAVE_WEBHOOK_SECRET` (`docs/payment-integration.md`). |
| 3 | Fournisseurs réels | Chaque fournisseur installe l'APK → Moi → Devenir fournisseur → Vérifier mon identité (pièce recto/verso + visage). Vous validez dans Administration → Partenaires. Il ajoute ensuite ses vendeurs lui-même. |
| 4 | Livreurs | Même parcours : Moi → Devenir fournisseur → bouton « Devenir livreur » → identité → validation par vous dans Administration → Partenaires (onglet Livreurs). |
| 5 | Connexion par SMS | Téléphone Android dédié + application « SMS Gateway for Android ». Secrets `SMSGATE_USERNAME`, `SMSGATE_PASSWORD`, `SEND_SMS_HOOK_SECRET`. Puis Supabase → Authentication → Sign In / Providers → Phone : activer ; Auth Hooks → Send SMS hook → fonction `send-sms-hook`. |
| 6 | Liens e-mail expirés | Déjà contourné : saisir le code à 8 chiffres reçu par e-mail. Facultatif : désactiver le suivi des clics dans les réglages transactionnels de Brevo. |
| 7 | Informations de la société | Dans l'application : Administration → Rapport mensuel → Informations de la société (raison sociale, RCCM, IFU, adresse, contact). Elles remplissent aussi les CGU et la politique de confidentialité. |
| 8 | Commission | Décision à prendre (taux par rayon ou unique). Rien n'est prélevé tant qu'elle n'est pas fixée. |
| 9 | Notifications push | Projet Firebase → ajouter l'application Android `com.marketplaceburkina.marketplace_multiservices_burkina` → fichier `google-services.json` dans `android/app/` + secrets Supabase `FCM_PROJECT_ID` et `FCM_SERVICE_ACCOUNT_JSON` (`docs/push-notifications.md`). |
| 10 | Bannières | 3 bannières d'exemple en place. Remplacez-les dans Administration → Bannières. |
| 11 | Restaurants | 1 restaurant d'exemple en place. Les vrais restaurants s'inscrivent comme fournisseurs, puis Espace vendeur → Restaurant. Ils fixent eux-mêmes leurs prix. |
| 12 | Assistante IA | Clé OpenAI dans Supabase → Edge Functions → Secrets (`OPENAI_API_KEY`). Facultatif. |
| 13 | Google Play | Voir `docs/PUBLICATION_PLAY_STORE.md` (compte 25 $, `mp cle-play`, 4 secrets GitHub, workflow « Publication Google Play »). |
| 14 | Apple | Plus tard : compte Apple Developer 99 $/an. |

Les données d'exemple portent la mention « Photo d'exemple » ou « Démo ». Elles seront
retirées (avec votre accord écrit) quand les vrais fournisseurs auront publié leurs produits.

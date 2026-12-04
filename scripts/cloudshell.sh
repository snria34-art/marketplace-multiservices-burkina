#!/usr/bin/env bash
# Outil Cloud Shell de Marketplace Multiservices Burkina.
#
# Usage (dans Cloud Shell) :
#   bash ~/marketplace-multiservices-burkina/scripts/cloudshell.sh <commande>
# Après « installer », la commande courte « mp » suffit : mp maj, mp demarrer…
#
# Commandes :
#   installer   Flutter + dépendances + commande « mp » + redémarrage auto
#   maj         Récupère la dernière version, reconstruit et relance l'aperçu
#   demarrer    Relance seulement le serveur d'aperçu (après une mise en veille)
#   arreter     Arrête le serveur d'aperçu
#   verifier    Analyse du code + tests automatiques
#   lien        Affiche l'adresse de l'aperçu
#   etat        Version, serveur, Flutter
#   cle-play    Crée la clé d'envoi Google Play (une seule fois, hors du dépôt)
#
# La clé utilisée ici est la clé PUBLIQUE de l'application (déjà dans l'APK).
# Aucune clé secrète (paiement, SMTP, OpenAI, SMS) ne doit être mise ici :
# elles vont dans Supabase → Edge Functions → Secrets.

set -u

REPO="${MP_REPO:-$HOME/marketplace-multiservices-burkina}"
BRANCHE="${MP_BRANCHE:-claude/app-android-2026-12-03}"
PORT="${MP_PORT:-8080}"
SUPABASE_URL="${SUPABASE_URL:-https://piojnvhpqbyvaijzhatm.supabase.co}"
SUPABASE_PUBLISHABLE_KEY="${SUPABASE_PUBLISHABLE_KEY:-sb_publishable_n6dCPYsCqR0coE2IyVM12Q_jGwxTsX6}"
FLUTTER_DIR="$HOME/flutter"
LOG="$HOME/serveur.log"

vert() { printf '\033[32m%s\033[0m\n' "$*"; }
rouge() { printf '\033[31m%s\033[0m\n' "$*"; }
info() { printf '\033[36m→ %s\033[0m\n' "$*"; }

assurer_flutter() {
  export PATH="$FLUTTER_DIR/bin:$PATH"
  if ! command -v flutter >/dev/null 2>&1; then
    info "Installation de Flutter (2 à 4 minutes)…"
    git clone https://github.com/flutter/flutter.git -b stable --depth 1 "$FLUTTER_DIR" || {
      rouge "Échec du téléchargement de Flutter."; return 1; }
  fi
}

assurer_depot() {
  if [ ! -d "$REPO/.git" ]; then
    info "Téléchargement de l'application…"
    git clone https://github.com/snria34-art/marketplace-multiservices-burkina.git "$REPO" || return 1
  fi
  cd "$REPO" || return 1
}

serveur_actif() {
  curl -s -o /dev/null -w '%{http_code}' "http://localhost:$PORT" 2>/dev/null | grep -q '^200$'
}

arreter() {
  pkill -f "http.server $PORT" >/dev/null 2>&1 || true
  sleep 1
}

demarrer() {
  if [ ! -f "$REPO/build/web/index.html" ]; then
    rouge "L'application n'est pas encore construite. Lancez : mp maj"
    return 1
  fi
  arreter
  (cd "$REPO/build/web" && nohup python3 -m http.server "$PORT" >"$LOG" 2>&1 </dev/null &)
  sleep 2
  if serveur_actif; then
    vert "✓ Aperçu en ligne."
    lien
  else
    rouge "Le serveur ne répond pas. Détails : cat $LOG"
    return 1
  fi
}

lien() {
  local url
  url="$(cloudshell get-web-preview-url -p "$PORT" 2>/dev/null || true)"
  if [ -n "$url" ]; then
    echo "👉 $url"
  else
    echo "👉 Bouton « Aperçu sur le Web » (en haut à droite) → port $PORT"
  fi
}

construire() {
  info "Construction de la version web (environ 3 minutes)…"
  flutter build web --release --no-wasm-dry-run \
    --dart-define=SUPABASE_URL="$SUPABASE_URL" \
    --dart-define=SUPABASE_PUBLISHABLE_KEY="$SUPABASE_PUBLISHABLE_KEY"
}

maj() {
  assurer_flutter || return 1
  assurer_depot || return 1
  # Les fichiers générés localement ne doivent jamais bloquer la mise à jour.
  git checkout -- pubspec.lock >/dev/null 2>&1 || true
  if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
    info "Modifications locales mises de côté (git stash list pour les revoir)."
    git stash push -m "cloudshell-auto-$(date +%Y%m%d-%H%M%S)" >/dev/null
  fi
  git fetch -q origin "$BRANCHE" && git checkout -q "$BRANCHE" 2>/dev/null || git checkout -q -b "$BRANCHE" "origin/$BRANCHE"
  git pull -q --ff-only origin "$BRANCHE" || { rouge "Mise à jour impossible."; return 1; }
  vert "✓ Version : $(git log --oneline -1)"
  flutter pub get >/dev/null || { rouge "flutter pub get a échoué."; return 1; }
  construire || { rouge "La construction a échoué (voir les lignes au-dessus)."; return 1; }
  git checkout -- pubspec.lock >/dev/null 2>&1 || true
  demarrer
}

verifier() {
  assurer_flutter || return 1
  assurer_depot || return 1
  flutter pub get >/dev/null
  info "Analyse du code…"
  flutter analyze
  info "Tests automatiques…"
  flutter test
  git checkout -- pubspec.lock >/dev/null 2>&1 || true
}

etat() {
  assurer_depot >/dev/null 2>&1 || true
  echo "Version  : $(git -C "$REPO" log --oneline -1 2>/dev/null || echo 'non téléchargée')"
  echo "Branche  : $(git -C "$REPO" branch --show-current 2>/dev/null)"
  if serveur_actif; then echo "Aperçu   : en ligne (port $PORT)"; else echo "Aperçu   : arrêté (mp demarrer)"; fi
  if [ -x "$FLUTTER_DIR/bin/flutter" ]; then
    echo "Flutter  : $("$FLUTTER_DIR/bin/flutter" --version 2>/dev/null | sed -n 1p)"
  else
    echo "Flutter  : non installé (mp installer)"
  fi
}

installer() {
  assurer_flutter || return 1
  assurer_depot || return 1
  flutter --version 2>/dev/null | sed -n 1p
  flutter pub get >/dev/null && vert "✓ Dépendances prêtes."
  git checkout -- pubspec.lock >/dev/null 2>&1 || true

  # Commande courte « mp » + PATH Flutter + relance automatique de l'aperçu
  # à l'ouverture d'un terminal (Cloud Shell s'arrête après inactivité).
  local marque="# >>> marketplace-burkina >>>"
  if ! grep -q "$marque" "$HOME/.bashrc" 2>/dev/null; then
    cat >>"$HOME/.bashrc" <<EOF
$marque
export PATH="\$HOME/flutter/bin:\$PATH"
alias mp='bash $REPO/scripts/cloudshell.sh'
if [ -f "$REPO/build/web/index.html" ] && ! pgrep -f "http.server $PORT" >/dev/null; then
  (cd "$REPO/build/web" && nohup python3 -m http.server $PORT >"$LOG" 2>&1 </dev/null &)
  echo "Aperçu Marketplace relancé (mp lien pour l'adresse)."
fi
# <<< marketplace-burkina <<<
EOF
    vert "✓ Commande « mp » installée."
  fi

  if [ ! -f "$REPO/build/web/index.html" ]; then
    maj
  else
    demarrer
  fi
  echo
  vert "Terminé. Ouvrez un nouvel onglet de terminal (ou tapez : source ~/.bashrc)"
  echo "puis utilisez : mp maj | mp demarrer | mp verifier | mp lien | mp etat"
}

cle_play() {
  local dossier="$HOME/cle-play-store"
  local fichier="$dossier/upload-keystore.jks"
  if [ -f "$fichier" ]; then
    rouge "Une clé existe déjà : $fichier (elle n'est pas remplacée)."
    return 1
  fi
  mkdir -p "$dossier" && chmod 700 "$dossier"
  local mdp
  mdp="$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 24)"
  keytool -genkeypair -v -keystore "$fichier" -storetype JKS -keyalg RSA -keysize 2048 \
    -validity 10000 -alias upload -storepass "$mdp" -keypass "$mdp" \
    -dname "CN=Marketplace Multiservices Burkina, O=Marketplace Burkina, C=BF" >/dev/null 2>&1 \
    || { rouge "keytool a échoué."; return 1; }
  base64 -w0 "$fichier" >"$dossier/keystore-base64.txt"
  printf 'ANDROID_KEY_ALIAS=upload\nANDROID_KEYSTORE_PASSWORD=%s\nANDROID_KEY_PASSWORD=%s\n' "$mdp" "$mdp" >"$dossier/secrets.txt"
  chmod 600 "$dossier"/*
  vert "✓ Clé d'envoi créée dans $dossier"
  echo "1. Téléchargez ce dossier (menu ⋮ → Télécharger) et gardez-le en lieu sûr : sans lui, plus de mise à jour possible."
  echo "2. GitHub → Settings → Secrets and variables → Actions → New repository secret :"
  echo "   ANDROID_KEYSTORE_BASE64  = contenu de keystore-base64.txt"
  echo "   ANDROID_KEY_ALIAS, ANDROID_KEYSTORE_PASSWORD, ANDROID_KEY_PASSWORD = valeurs de secrets.txt"
  echo "Ne copiez jamais ces valeurs dans une discussion."
}

case "${1:-aide}" in
  installer) installer ;;
  maj|mise-a-jour) maj ;;
  demarrer) demarrer ;;
  arreter) arreter; vert "✓ Aperçu arrêté." ;;
  verifier) verifier ;;
  lien) lien ;;
  etat) etat ;;
  cle-play) cle_play ;;
  *)
    sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'
    ;;
esac

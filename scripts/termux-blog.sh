#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# rejseblog — Hurtig mobil-udgivelse fra Termux til rejser.duckdns.org
#
# Daglig brug på telefonen:
#   1. Kopiér dagens billeder ind i mappen Pictures/Blog på telefonen
#   2. Kør: rejseblog   (eller: ~/rejser-zola/scripts/termux-blog.sh)
#   3. Vælg rejse, skriv overskrift + tekst + billedtekster -> git push!
# ==============================================================================

# Find repo-roden ud fra hvor scriptet ligger (virker også gennem symlink)
SCRIPT_PATH="$(readlink -f "${BASH_SOURCE[0]}")"
REPO_DIR="$(cd "$(dirname "$SCRIPT_PATH")/.." && pwd)"

if [[ -n "${1:-}" ]]; then
  INBOX_DIRS=("$1")
else
  INBOX_DIRS=(
    "$HOME/storage/media-0/Blog"
    "$HOME/blog-billeder"
    "$HOME/storage/pictures/Blog"
  )
fi

REJSER_DIR="$REPO_DIR/content/rejser"
IMAGES_DIR="$REPO_DIR/static/images"

slugify() {
  printf '%s' "$1" \
    | sed -e 's/Æ/ae/g; s/æ/ae/g; s/Ø/oe/g; s/ø/oe/g; s/Å/aa/g; s/å/aa/g; s/Ó/o/g; s/ó/o/g; s/Á/a/g; s/á/a/g; s/Í/i/g; s/í/i/g; s/Ú/u/g; s/ú/u/g; s/Ý/y/g; s/ý/y/g; s/Ð/d/g; s/ð/d/g' \
    | tr '[:upper:]' '[:lower:]' \
    | sed -E 's/[^a-z0-9]+/-/g; s/^-+//; s/-+$//'
}

echo "=========================================="
echo "  🧭 Rejseblog — Mobil-udgivelse (Termux)"
echo "=========================================="

# Opret standard-indbakker som altid virker i Termux
mkdir -p "$HOME/blog-billeder"
if [[ -d "$HOME/storage/media-0" ]]; then
  mkdir -p "$HOME/storage/media-0/Blog"
fi
if [[ -n "${1:-}" ]]; then
  mkdir -p "$1"
fi

# 1. Hent seneste ændringer fra GitHub
echo ""
echo "🔄 Synkroniserer med GitHub..."
cd "$REPO_DIR"
git pull --rebase --autostash origin main

# 2. Find billeder i indbakkerne inkl. undermapper (sorteret efter navn/tid)
EXISTING_INBOXES=()
for d in "${INBOX_DIRS[@]}"; do
  [[ -d "$d" ]] && EXISTING_INBOXES+=("$d")
done

PHOTOS=()
if (( ${#EXISTING_INBOXES[@]} > 0 )); then
  mapfile -d '' -t PHOTOS < <(
    find -L "${EXISTING_INBOXES[@]}" -type f \
      \( -iname "*.jpg" -o -iname "*.jpeg" -o -iname "*.png" -o -iname "*.webp" \) \
      -print0 | sort -z
  )
fi

echo ""
if (( ${#PHOTOS[@]} == 0 )) && command -v termux-storage-get >/dev/null 2>&1; then
  echo "📷 Ingen billeder ligger klar i ~/blog-billeder endnu."
  read -r -p "📲 Vil du vælge billeder med Androids billedvælger nu? [J/n]: " USE_PICKER
  if [[ ! "$USE_PICKER" =~ ^[Nn]$ ]]; then
    PICK_IDX=1
    while true; do
      PICK_FILE="$HOME/blog-billeder/valgt_$(date +%Y%m%d_%H%M%S)_${PICK_IDX}.jpg"
      echo "   Åbner billedvælger til billede #$PICK_IDX..."
      termux-storage-get "$PICK_FILE"
      read -r -p "   Tryk Enter når du har valgt billedet (eller skriv 's' for at stoppe): " PICK_WAIT
      [[ "$PICK_WAIT" =~ ^[SsQq]$ ]] && break
      if [[ -s "$PICK_FILE" ]]; then
        echo "   ✅ Modtog billede #$PICK_IDX ($(du -h "$PICK_FILE" | awk '{print $1}'))"
        PICK_IDX=$((PICK_IDX + 1))
      else
        rm -f "$PICK_FILE"
        echo "   ⚠️  Intet billede modtaget endnu."
      fi
      read -r -p "   Tilføj endnu et billede? [J/n]: " MORE_PICS
      [[ "$MORE_PICS" =~ ^[Nn]$ ]] && break
    done

    # Gen-scan indbakker efter valgte billeder
    PHOTOS=()
    mapfile -d '' -t PHOTOS < <(
      find -L "${EXISTING_INBOXES[@]}" -type f \
        \( -iname "*.jpg" -o -iname "*.jpeg" -o -iname "*.png" -o -iname "*.webp" \) \
        -print0 | sort -z
    )
    echo ""
  fi
fi

if (( ${#PHOTOS[@]} == 0 )); then
  echo "📷 Ingen billeder fundet i ~/blog-billeder."
  echo "💡 Tip: I Google Photos eller Material Files kan du også trykke Del → Termux."
  read -r -p "Vil du fortsætte kun med tekst? [j/N]: " ONLY_TEXT
  if [[ ! "$ONLY_TEXT" =~ ^[JjYy]$ ]]; then
    exit 0
  fi
else
  echo "📷 Fandt ${#PHOTOS[@]} billede(r):"
  for i in "${!PHOTOS[@]}"; do
    printf "   %d) %s\n" $((i + 1)) "$(basename "${PHOTOS[$i]}")"
  done
fi

# 3. Vælg eksisterende rejse eller opret en ny
echo ""
echo "🗺️  Vælg rejse:"
mapfile -t TRIP_FILES < <(
  find "$REJSER_DIR" -maxdepth 1 -type f -name "*.md" \
    ! -name "_index.md" ! -name "SKABELON.md" | sort
)

for i in "${!TRIP_FILES[@]}"; do
  slug="$(basename "${TRIP_FILES[$i]}" .md)"
  title="$(grep -m1 '^title = ' "${TRIP_FILES[$i]}" | sed -E 's/^title = "(.*)"/\1/' || true)"
  printf "   %d) %s (%s)\n" $((i + 1)) "${title:-$slug}" "$slug"
done
echo "   N) Opret en ny rejse"

echo ""
read -r -p "Dit valg [1-${#TRIP_FILES[@]} eller N]: " CHOICE

IS_NEW_TRIP=false
if [[ "$CHOICE" =~ ^[Nn]$ ]]; then
  IS_NEW_TRIP=true
  echo ""
  read -r -p "Rejsens titel (f.eks. Rom – Forår 2026): " TRIP_TITLE
  [[ -z "$TRIP_TITLE" ]] && { echo "❌ Titel må ikke være tom."; exit 1; }
  read -r -p "Sted (f.eks. Rom, Italien): " TRIP_LOCATION
  read -r -p "Kort beskrivelse til forsiden (1 sætning): " TRIP_DESC
  DEFAULT_SLUG="$(slugify "$TRIP_TITLE")"
  read -r -p "Filnavn (tryk bare Enter for '$DEFAULT_SLUG'): " INPUT_SLUG
  TRIP_SLUG="${INPUT_SLUG:-$DEFAULT_SLUG}"
  TRIP_SLUG="$(slugify "$TRIP_SLUG")"
  [[ -z "$TRIP_SLUG" ]] && { echo "❌ Ugyldigt slug."; exit 1; }
  TRIP_FILE="$REJSER_DIR/$TRIP_SLUG.md"
  if [[ -f "$TRIP_FILE" ]]; then
    echo "⚠️  $TRIP_FILE findes allerede — tilføjer i stedet til den eksisterende rejse."
    IS_NEW_TRIP=false
  fi
elif [[ "$CHOICE" =~ ^[0-9]+$ ]] && (( CHOICE >= 1 && CHOICE <= ${#TRIP_FILES[@]} )); then
  TRIP_FILE="${TRIP_FILES[$((CHOICE - 1))]}"
  TRIP_SLUG="$(basename "$TRIP_FILE" .md)"
else
  echo "❌ Ugyldigt valg."
  exit 1
fi

TRIP_IMG_DIR="$IMAGES_DIR/$TRIP_SLUG"
mkdir -p "$TRIP_IMG_DIR"

# 4. Find næste dag-nummer automatisk
NEXT_DAY=1
if [[ -f "$TRIP_FILE" ]]; then
  LAST_DAY="$(grep -oE '^## Dag [0-9]+' "$TRIP_FILE" | awk '{print $3}' | sort -n | tail -n1 || true)"
  if [[ -n "$LAST_DAY" ]]; then
    NEXT_DAY=$((LAST_DAY + 1))
  fi
fi

echo ""
read -r -p "Dagens overskrift [Dag $NEXT_DAY: ]: " DAY_HEADING
if [[ -z "$DAY_HEADING" ]]; then
  DAY_HEADING="Dag $NEXT_DAY"
elif [[ ! "$DAY_HEADING" =~ ^[Dd]ag[[:space:]]+[0-9]+ ]]; then
  DAY_HEADING="Dag $NEXT_DAY: $DAY_HEADING"
fi

# 5. Skriv dagens tekst
echo ""
echo "✍️  Skriv dagens tekst (flere linjer er OK)."
echo "    Skriv 'SLUT' på en ny linje når du er færdig:"
echo "------------------------------------------"
DAY_TEXT=""
while IFS= read -r LINE; do
  [[ "$LINE" == "SLUT" || "$LINE" == "slut" ]] && break
  DAY_TEXT+="$LINE"$'\n'
done

# 6. Kopiér/komprimér billeder og indsaml billedtekster
TODAY="$(date +%Y-%m-%d)"
DAY_PREFIX="$(printf 'dag%02d_%s' "$NEXT_DAY" "$TODAY")"
IMG_MARKDOWN=""
FIRST_IMG_WEB_PATH=""
COPIED_FILES=()
HAS_MAGICK=false
if command -v magick >/dev/null 2>&1; then
  HAS_MAGICK=true
elif command -v mogrify >/dev/null 2>&1; then
  HAS_MAGICK=true
fi

if (( ${#PHOTOS[@]} > 0 )); then
  echo ""
  if $HAS_MAGICK; then
    echo "🖼️  ImageMagick fundet — optimerer billeder lokalt (sparer mobildata)!"
  else
    echo "🖼️  Behandler billeder (GitHub Actions optimerer dem automatisk efter push)..."
  fi

  IDX=1
  for SRC in "${PHOTOS[@]}"; do
    BASE="$(basename "$SRC")"
    EXT="${BASE##*.}"
    EXT="$(printf '%s' "$EXT" | tr '[:upper:]' '[:lower:]')"
    [[ "$EXT" == "jpeg" ]] && EXT="jpg"

    # Find ledigt filnavn så vi aldrig overskriver eksisterende fotos
    while true; do
      DEST_NAME="$(printf '%s_%02d.%s' "$DAY_PREFIX" "$IDX" "$EXT")"
      DEST_PATH="$TRIP_IMG_DIR/$DEST_NAME"
      [[ ! -e "$DEST_PATH" ]] && break
      IDX=$((IDX + 1))
    done

    cp "$SRC" "$DEST_PATH"
    COPIED_FILES+=("$DEST_PATH")
    if command -v magick >/dev/null 2>&1; then
      magick "$DEST_PATH" -auto-orient -resize "1600x1600>" -quality 82 -strip "$DEST_PATH"
    elif command -v mogrify >/dev/null 2>&1; then
      mogrify -auto-orient -resize "1600x1600>" -quality 82 -strip "$DEST_PATH"
    fi

    WEB_PATH="/images/$TRIP_SLUG/$DEST_NAME"
    [[ -z "$FIRST_IMG_WEB_PATH" ]] && FIRST_IMG_WEB_PATH="$WEB_PATH"

    echo ""
    echo "   Billede $IDX: $BASE  ➜  $DEST_NAME"
    read -r -p "   Billedtekst (Enter = '$DAY_HEADING'): " CAPTION
    CAPTION="${CAPTION:-$DAY_HEADING}"
    IMG_MARKDOWN+=$'\n'"![${CAPTION}](${WEB_PATH})"$'\n'
    IDX=$((IDX + 1))
  done
fi

# 7. Byg nyt Markdown-afsnit
ENTRY=""
if $IS_NEW_TRIP; then
  ENTRY+="+++"$'\n'
  ENTRY+="title = \"${TRIP_TITLE}\""$'\n'
  ENTRY+="description = \"${TRIP_DESC:-Rejsedagbog fra ${TRIP_TITLE}.}\""$'\n'
  ENTRY+="date = ${TODAY}"$'\n'
  ENTRY+="[extra]"$'\n'
  ENTRY+="location = \"${TRIP_LOCATION:-${TRIP_TITLE}}\""$'\n'
  if [[ -n "$FIRST_IMG_WEB_PATH" ]]; then
    ENTRY+="cover_image = \"${FIRST_IMG_WEB_PATH}\""$'\n'
  fi
  ENTRY+="+++"$'\n'$'\n'
else
  ENTRY+=$'\n'"---"$'\n'$'\n'
fi

ENTRY+="## ${DAY_HEADING}"$'\n'$'\n'
if [[ -n "$DAY_TEXT" ]]; then
  ENTRY+="${DAY_TEXT}"
fi
if [[ -n "$IMG_MARKDOWN" ]]; then
  ENTRY+="${IMG_MARKDOWN}"
fi

# 8. Forhåndsvisning og bekræftelse
echo ""
echo "================ FORHÅNDSVISNING ================"
printf '%s\n' "$ENTRY"
echo "================================================="
echo "Fil: content/rejser/$TRIP_SLUG.md"
echo ""
read -r -p "🚀 Gem og udgiv på rejser.duckdns.org nu? [J/n]: " CONFIRM
if [[ "$CONFIRM" =~ ^[Nn]$ ]]; then
  for f in "${COPIED_FILES[@]}"; do
    rm -f "$f"
  done
  echo "❌ Annulleret — ingen ændringer gemt."
  exit 0
fi

# 9. Skriv fil, opdatér evt. midlertidigt forsidebillede, commit og push
printf '%s' "$ENTRY" >> "$TRIP_FILE"

if ! $IS_NEW_TRIP && [[ "$TRIP_SLUG" != "wien" && -n "$FIRST_IMG_WEB_PATH" ]]; then
  if grep -q '^cover_image = "/images/wien/33_schloss_belvedere\.jpg"' "$TRIP_FILE"; then
    sed -i "s|^cover_image = \"/images/wien/33_schloss_belvedere\.jpg\"|cover_image = \"${FIRST_IMG_WEB_PATH}\"|" "$TRIP_FILE"
    echo "🖼️  Opdaterede forsidebillede til ${FIRST_IMG_WEB_PATH}"
  elif ! grep -q '^cover_image = ' "$TRIP_FILE"; then
    sed -i "/^\[extra\]/a cover_image = \"${FIRST_IMG_WEB_PATH}\"" "$TRIP_FILE"
    echo "🖼️  Tilføjede forsidebillede: ${FIRST_IMG_WEB_PATH}"
  fi
fi

git add "$TRIP_FILE" "$TRIP_IMG_DIR"
git commit -m "Rejseblog: $TRIP_SLUG - $DAY_HEADING"
git push origin main

echo ""
echo "✅ Pushet til GitHub! Sitet opdateres på https://rejser.duckdns.org/ om ~15-30 sek."

# 10. Tilbyd at tømme indbakken
if (( ${#PHOTOS[@]} > 0 )); then
  echo ""
  read -r -p "🧹 Vil du fjerne de ${#PHOTOS[@]} billeder fra indbakken, så den er klar til i morgen? [J/n]: " CLEAN
  if [[ ! "$CLEAN" =~ ^[Nn]$ ]]; then
    for SRC in "${PHOTOS[@]}"; do
      rm -f "$SRC"
    done
    for d in "${EXISTING_INBOXES[@]}"; do
      find -L "$d" -mindepth 1 -type d -empty -delete 2>/dev/null || true
    done
    echo "✨ Indbakken er ryddet og klar til næste dag."
  fi
fi

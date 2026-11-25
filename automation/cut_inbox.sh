#!/bin/bash
# Dauerbereitschaft: launchd startet das alle 3 Minuten. Ohne neue Datei nur ein kurzer Blick in den Ordner – kostet keine Token.
# Grok gibt nur fertige Momente frei → hier wird nur geschnitten. Pro Moment eine eigene, kurze Claude-Sitzung.
# Postet nie etwas.
export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$PATH:/usr/bin:/bin:/usr/sbin:/sbin"
AUTO="$HOME/Clipping/automation"; STUDIO="$HOME/Clipping/studio"

CLIP="${CLIP_OVERRIDE:-$(find "$HOME/Library/CloudStorage" -maxdepth 3 -type d -name Clipping \( -path '*Meine Ablage*' -o -path '*My Drive*' \) 2>/dev/null | head -1)}"
if [ -z "$CLIP" ] || [ ! -d "$CLIP/eingang" ]; then
  echo "$(date "+%F %T") Drive-Ordner nicht gefunden. Diagnose: $(ls "$HOME/Library/CloudStorage/"*/ 2>&1 | tr "\n" " ")"; exit 0
fi
cd "$CLIP" || exit 1

# Neue oder angefangene Dateien? Sonst sofort still beenden
[ -n "$(find eingang -maxdepth 2 -name 'momente_*.jsonl' -not -path '*/erledigt/*' -print -quit 2>/dev/null)" ] || exit 0

LOCK="$AUTO/.lock"
if ! mkdir "$LOCK" 2>/dev/null; then exit 0; fi   # läuft schon
trap 'rmdir "$LOCK"' EXIT
command -v caffeinate >/dev/null && caffeinate -dims -w $$ &

mkdir -p eingang/erledigt eingang/in_arbeit arbeit scripts fertig abgelehnt log
cp -f "$AUTO/cut_inbox.sh" "$AUTO/cut_moment_prompt.md" scripts/ 2>/dev/null
# MAX_PRO_LAUF: auf GitHub höchstens N Clips pro Lauf (6-h-Grenze)
LOG="log/$(date +%F).md"; MAX="${MAX_PRO_LAUF:-999}"; GESCHNITTEN=0; FEHL="$AUTO/fehlversuche.txt"; touch "$FEHL"
say() { echo "$(date '+%F %T') $*"; echo "- $(date '+%H:%M') $*" >> "$LOG"; }

# Neue Dateien übernehmen (Grok kann währenddessen weitere ablegen – die holt der nächste Durchgang)
for f in eingang/momente_*.jsonl; do [ -e "$f" ] && mv "$f" eingang/in_arbeit/; done

for f in eingang/in_arbeit/momente_*.jsonl; do
  [ -e "$f" ] || continue
  say "Datei $(basename "$f")"
  offen=0
  while IFS= read -r line <&3; do
    [ -z "${line// }" ] && continue
    id=$(jq -r '.id // empty' <<<"$line" 2>/dev/null)
    if ! [[ "$id" =~ ^[A-Za-z0-9_-]+$ ]]; then say "⚠️ Zeile ohne gültige id übersprungen"; continue; fi
    [ -n "$(find fertig -name "$id.mp4" -print -quit)" ] && continue          # schon geschnitten
    if [ "$GESCHNITTEN" -ge "$MAX" ]; then offen=1; continue; fi              # Rest im nächsten Lauf
    [ -e "abgelehnt/$id.txt" ] && continue                                     # Notbremse hat gegriffen
    n=$(grep -cx "$id" "$FEHL"); if [ "$n" -ge 2 ]; then say "⚠️ $id nach 2 Fehlversuchen ausgelassen"; continue; fi

    url=$(jq -r '.vod_url // ""' <<<"$line"); s=$(jq -r '.start_s' <<<"$line"); e=$(jq -r '.end_s' <<<"$line")
    lang=$(jq -r '.language // "de"' <<<"$line"); [ "$lang" = en ] || lang=de
    if [[ "$url" =~ ^https://(www\.)?twitch\.tv/videos/[0-9]+$ ]]; then
      # Von der Box vorbereitetes Material (<id>.raw.mp4 + <id>.cam.tar mit geschärfter Cam, facecam.json, offset.txt) übernehmen – dann lädt/schärft der Mac nichts (prep.sh überspringt den Download, wenn raw.mp4 da ist)
      VR="eingang/vorbereitet/$id.raw.mp4"; VC="eingang/vorbereitet/$id.cam.tar"; AD="$HOME/Clipping/arbeit/$id"
      if [ -s "$VR" ] && [ -s "$VC" ] && [ ! -s "$AD/raw.mp4" ]; then
        mkdir -p "$AD"
        if tar -tf "$VC" >/dev/null 2>&1 </dev/null && tar -xf "$VC" -C "$AD" </dev/null && cp "$VR" "$AD/raw.tmp" </dev/null && mv "$AD/raw.tmp" "$AD/raw.mp4"; then
          say "📦 $id: Material von der Box übernommen"; mkdir -p eingang/vorbereitet/erledigt; mv "$VR" "$VC" eingang/vorbereitet/erledigt/ 2>/dev/null
        else rm -f "$AD/raw.tmp" "$AD/raw.mp4" "$AD/cam_up_vorb.mp4" "$AD/facecam.json"; say "⚠️ $id: Box-Paket defekt – lade selbst"; fi
      fi
      # Zeitlimit 20 Min (2026-11-25): ein eingefrorener Download hat die Automatik 2 Tage blockiert
      perl -e '$SIG{ALRM}=sub{kill "TERM",-$$; exit 124}; setpgrp(0,0); alarm shift; system @ARGV; exit($?>>8)' 1200 \
        bash "$STUDIO/tools/prep.sh" "$id" "$url" "$s" "$e" "$lang" </dev/null
      if [ ! -s "$HOME/Clipping/arbeit/$id/raw.mp4" ]; then echo "$id" >> "$FEHL"; offen=1; say "❌ $id Download hing oder scheiterte – übersprungen"; continue; fi
      [ -d "$STUDIO/whisper.cpp" ] && [ ! -s "$HOME/Clipping/arbeit/$id/captions.json" ] && node "$STUDIO/transcribe.mjs" "$HOME/Clipping/arbeit/$id" "$lang" </dev/null >/dev/null
      # Wortgenaue Zeiten per Forced Alignment (WhisperX) – Grundlage für Untertitel
      [ -s "$HOME/Clipping/arbeit/$id/captions_aligned.json" ] || "$HOME/Clipping/tools/whisperx-venv/bin/python" "$STUDIO/tools/transcribe_aligned.py" "$HOME/Clipping/arbeit/$id" "$lang" </dev/null >/dev/null 2>&1
    fi

    # Variante verteilen: jeder 4. Clip A (Voice-Intro), sonst B (Überschrift, blendet aus) – Mio 2026-11-19
    ZF="$AUTO/variante_zaehler.txt"; z=$(( $(cat "$ZF" 2>/dev/null || echo 0) + 1 )); echo $z > "$ZF"
    if [ $((z % 4)) = 0 ]; then VAR=A; else VAR=B; fi
    GESCHNITTEN=$((GESCHNITTEN+1)); say "✂️ schneide $id (Variante $VAR)"
    antwort=$( { cat "$AUTO/cut_moment_prompt.md"
                 printf '\n\n---\nArbeitsordner (CLIP): %s\nDatum für die Spec: %s\nVariante: %s\nMoment:\n%s\n' "$CLIP" "$(date +%F)" "$VAR" "$line"; } | \
      ${CLAUDE_TIMEOUT:+timeout $CLAUDE_TIMEOUT} claude -p --output-format stream-json --verbose --settings "$AUTO/settings.json" --permission-mode dontAsk \
        --add-dir "$HOME/Clipping" "$CLIP" 2>&1 | tee "$AUTO/letzter_lauf.jsonl" | jq -rR 'fromjson? | select(.type=="result") | .result // empty' )
    # Blockierte Befehle sichtbar machen (Diagnose)
    jq -rR 'fromjson? | select(.type=="result") | .permission_denials[]? | "   ⛔ blockiert: \(.tool_name) \(.tool_input.command // .tool_input.file_path // "")"' "$AUTO/letzter_lauf.jsonl" 2>/dev/null | head -10 | while read -r l; do say "$l"; done
    if [ -n "$(find fertig -name "$id.mp4" -print -quit)" ]; then say "✅ $id fertig – $(echo "$antwort" | tail -3 | tr '\n' ' ')"; [ -n "${NACH_CLIP:-}" ] && bash "$NACH_CLIP" "$id"
    elif [ -e "abgelehnt/$id.txt" ]; then say "🛑 $id Notbremse: $(head -1 "abgelehnt/$id.txt")"
    else echo "$id" >> "$FEHL"; offen=1; say "❌ $id kein Clip entstanden – $(echo "$antwort" | tail -2 | tr '\n' ' ')"; fi
  done 3< "$f"
  # Fertig, wenn nichts mehr offen ist (Fehlversuche werden beim nächsten Durchgang noch einmal probiert)
  [ "$offen" = 0 ] && mv "$f" eingang/erledigt/ && say "Datei $(basename "$f") erledigt"
done

# Rohmaterial 3 Tage aufheben (für Korrekturen nach Mios Feedback)
find "$HOME/Clipping/arbeit" -mindepth 1 -maxdepth 1 -type d -name 'twitch-*' -mtime +3 -exec rm -rf {} + 2>/dev/null

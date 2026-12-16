#!/bin/bash
# Dauerbereitschaft: launchd startet das alle 3 Minuten. Ohne neue Datei nur ein kurzer Blick in den Ordner – kostet keine Token.
# Grok gibt nur fertige Momente frei → hier wird nur geschnitten. Pro Moment eine eigene, kurze Claude-Sitzung.
# Postet nie etwas.
export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$PATH:/usr/bin:/bin:/usr/sbin:/sbin"
AUTO="$HOME/Clipping/automation"; STUDIO="$HOME/Clipping/studio"
# Langlebiger Login (1 Jahr) für den unbeaufsichtigten Betrieb – Mio legt ihn mit token_einrichten.sh an (2026-12-15)
[ -s "$HOME/.config/clipping/claude_token" ] && export CLAUDE_CODE_OAUTH_TOKEN="$(cat "$HOME/.config/clipping/claude_token")"

CLIP="${CLIP_OVERRIDE:-$(find "$HOME/Library/CloudStorage" -maxdepth 3 -type d -name Clipping \( -path '*Meine Ablage*' -o -path '*My Drive*' \) 2>/dev/null | head -1)}"
if [ -z "$CLIP" ] || [ ! -d "$CLIP/eingang" ]; then
  echo "$(date "+%F %T") Drive-Ordner nicht gefunden. Diagnose: $(ls "$HOME/Library/CloudStorage/"*/ 2>&1 | tr "\n" " ")"; exit 0
fi
cd "$CLIP" || exit 1

# Neue oder angefangene Dateien? Sonst sofort still beenden
# WoW-Zweig (2026-11-25): eigene Aufträge in eingang/wow/wow_auftrag_*.md – GTA-Logik unverändert
HAS_WOW=$(find eingang/wow -maxdepth 1 -name 'wow_auftrag_*.md' -print -quit 2>/dev/null)
[ -n "$(find eingang -maxdepth 2 -name 'momente_*.jsonl' -not -path '*/erledigt/*' -print -quit 2>/dev/null)" ] || [ -n "$HAS_WOW" ] || exit 0

LOCK="$AUTO/.lock"
if ! mkdir "$LOCK" 2>/dev/null; then exit 0; fi   # läuft schon
trap 'rmdir "$LOCK"' EXIT
command -v caffeinate >/dev/null && caffeinate -dims -w $$ &

mkdir -p eingang/erledigt eingang/in_arbeit arbeit scripts fertig abgelehnt log
cp -f "$AUTO/cut_inbox.sh" "$AUTO/cut_moment_prompt.md" scripts/ 2>/dev/null
# MAX_PRO_LAUF: auf GitHub höchstens N Clips pro Lauf (6-h-Grenze)
LOG="log/$(date +%F).md"; MAX="${MAX_PRO_LAUF:-999}"; GESCHNITTEN=0; FEHL="$AUTO/fehlversuche.txt"; touch "$FEHL"
say() { echo "$(date '+%F %T') $*"; echo "- $(date '+%H:%M') $*" >> "$LOG"; }
# Ende-/Abbruch-Schutz (2026-11-25, Anlass pietsmiet-5171): kaputte oder abgebrochene Clips kommen NICHT nach fertig/,
# sondern nach pruefen_ende/ (außerhalb von fertig/ → Posting-Routine sieht sie nicht, Moment wird erneut geschnitten).
CHECK="$STUDIO/tools/check_ende.py"; LIMITF="$AUTO/.limit_pause"; STOP=""
[ -n "$(find "$LIMITF" -mmin -30 2>/dev/null)" ] && STOP=1   # nach Nutzungslimit 30 Min keine neuen GTA-Schnitte
quarantaene() { mkdir -p pruefen_ende; local b; b="pruefen_ende/$(basename "$1" .mp4)_$(date +%m%d-%H%M)"
  mv "$1" "$b.mp4"; [ -e "${1%.mp4}.txt" ] && mv "${1%.mp4}.txt" "$b.txt"; echo "$2" > "$b.grund.txt"; }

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
    if [ -n "$STOP" ]; then offen=1; continue; fi                              # Nutzungslimit → später neu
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
      perl "$AUTO/mit_zeitlimit.pl" 1200 \
        bash "$STUDIO/tools/prep.sh" "$id" "$url" "$s" "$e" "$lang" </dev/null
      if [ ! -s "$HOME/Clipping/arbeit/$id/raw.mp4" ]; then echo "$id" >> "$FEHL"; offen=1; say "❌ $id Download hing oder scheiterte – übersprungen"; continue; fi
      # Lücken im Rohmaterial (fehlende HLS-Segmente → Standbild + Stille, Transkript zeitversetzt): einmal neu laden (2026-11-25)
      RD="$HOME/Clipping/arbeit/$id"
      if ! python3 "$CHECK" raw "$RD/raw.mp4" > "$RD/raw_check.txt" 2>&1 </dev/null && [ ! -e "$RD/raw_luecken_alt.mp4" ]; then
        say "⚠️ $id: Rohmaterial mit Lücken – lade einmal neu ($(head -1 "$RD/raw_check.txt" | cut -c1-200))"
        mv "$RD/raw.mp4" "$RD/raw_luecken_alt.mp4"; rm -f "$RD/audio16k.wav" "$RD/captions.json" "$RD/captions_aligned.json" "$RD/transcript.txt" "$RD/transcript_aligned.txt" "$RD/sheet.jpg"
        perl "$AUTO/mit_zeitlimit.pl" 1200 \
          bash "$STUDIO/tools/prep.sh" "$id" "$url" "$s" "$e" "$lang" </dev/null
        [ -s "$RD/raw.mp4" ] || mv "$RD/raw_luecken_alt.mp4" "$RD/raw.mp4"
        python3 "$CHECK" raw "$RD/raw.mp4" > "$RD/raw_check.txt" 2>&1 </dev/null
      fi
      [ -d "$STUDIO/whisper.cpp" ] && [ ! -s "$HOME/Clipping/arbeit/$id/captions.json" ] && node "$STUDIO/transcribe.mjs" "$HOME/Clipping/arbeit/$id" "$lang" </dev/null >/dev/null
      # Wortgenaue Zeiten per Forced Alignment (WhisperX) – Grundlage für Untertitel
      [ -s "$HOME/Clipping/arbeit/$id/captions_aligned.json" ] || "$HOME/Clipping/tools/whisperx-venv/bin/python" "$STUDIO/tools/transcribe_aligned.py" "$HOME/Clipping/arbeit/$id" "$lang" </dev/null >/dev/null 2>&1
    fi

    # Variante verteilen: jeder 4. Clip A (Voice-Intro), sonst B (Überschrift, blendet aus) – Mio 2026-11-19
    ZF="$AUTO/variante_zaehler.txt"; z=$(( $(cat "$ZF" 2>/dev/null || echo 0) + 1 )); echo $z > "$ZF"
    if [ $((z % 4)) = 0 ]; then VAR=A; else VAR=B; fi
    GESCHNITTEN=$((GESCHNITTEN+1)); say "✂️ schneide $id (Variante $VAR)"
    AD2="$HOME/Clipping/arbeit/$id"; HINW=""
    grep -q '^PROBLEM' "$AD2/raw_check.txt" 2>/dev/null && HINW="${HINW}Automatik: $(head -1 "$AD2/raw_check.txt") – dort Standbild und kein Ton; Transkript/audio16k.wav sind ab der ersten Lücke zeitversetzt. Segmente nur vor der ersten Lücke, sonst ablehnen (technisch kaputt). "
    [ -s "$AD2/qc_ende.txt" ] && HINW="${HINW}Automatik: Der letzte Versuch fiel durch den Ende-Check: $(head -c 600 "$AD2/qc_ende.txt" | tr '\n' ' ')"
    antwort=$( { cat "$AUTO/cut_moment_prompt.md"
                 printf '\n\n---\nArbeitsordner (CLIP): %s\nDatum für die Spec: %s\nVariante: %s\nMoment:\n%s\n' "$CLIP" "$(date +%F)" "$VAR" "$line"
                 [ -n "$HINW" ] && printf 'Hinweis der Automatik (Fakten aus der Prüfung, beachten): %s\n' "$HINW"; } | \
      ${CLAUDE_TIMEOUT:+timeout $CLAUDE_TIMEOUT} claude -p --output-format stream-json --verbose --settings "$AUTO/settings.json" --permission-mode dontAsk \
        --add-dir "$HOME/Clipping" "$CLIP" 2>&1 | tee "$AUTO/letzter_lauf.jsonl" | jq -rR 'fromjson? | select(.type=="result") | .result // empty' )
    # Blockierte Befehle sichtbar machen (Diagnose)
    jq -rR 'fromjson? | select(.type=="result") | .permission_denials[]? | "   ⛔ blockiert: \(.tool_name) \(.tool_input.command // .tool_input.file_path // "")"' "$AUTO/letzter_lauf.jsonl" 2>/dev/null | head -10 | while read -r l; do say "$l"; done
    # Abbruch/Nutzungslimit erkennen (2026-11-25): ein abgebrochener Lauf gilt nie als fertig
    RES=$(jq -cR 'fromjson? | select(.type=="result")' "$AUTO/letzter_lauf.jsonl" 2>/dev/null | tail -1); ABBRUCH=""; LIMIT=""
    if [ -z "$RES" ]; then ABBRUCH="kein Ergebnis (Lauf abgebrochen)"
    elif [ "$(jq -r '.is_error // false' <<<"$RES")" = true ] || [ "$(jq -r '.subtype // "success"' <<<"$RES")" != success ]; then ABBRUCH="Lauf mit Fehler beendet ($(jq -r '.subtype // ""' <<<"$RES"))"; fi
    if [ -n "$ABBRUCH" ] && { jq -r '.result // ""' <<<"$RES"; tail -n 20 "$AUTO/letzter_lauf.jsonl"; } 2>/dev/null | grep -qiE 'usage limit|rate[ _-]?limit|limit reached|hit your limit|5-hour limit|session limit|weekly limit|resets [0-9a-z]|credit balance|overloaded'; then
      LIMIT=1; ABBRUCH="Claude-Nutzungslimit"; touch "$LIMITF"; STOP=1; fi
    FM=$(find fertig -name "$id.mp4" -print -quit)
    if [ -n "$FM" ] && [ -n "$ABBRUCH" ]; then quarantaene "$FM" "$ABBRUCH"; FM=""; say "⚠️ $id: Clip lag in fertig/, aber $ABBRUCH – nach pruefen_ende/ verschoben"; fi
    if [ -n "$FM" ] && ! python3 "$CHECK" clip "$FM" > "$AD2/qc_final.txt" 2>&1 </dev/null; then
      if grep -q '^PROBLEM' "$AD2/qc_final.txt"; then cp "$AD2/qc_final.txt" "$AD2/qc_ende.txt"; quarantaene "$FM" "$(head -2 "$AD2/qc_final.txt")"; FM=""
        say "⚠️ $id Ende-Check durchgefallen ($(head -1 "$AD2/qc_final.txt" | sed 's/.*mp4: //' | cut -c1-160)) – nach pruefen_ende/, wird neu geschnitten"; fi
    fi
    if [ -n "$FM" ]; then say "✅ $id fertig – $(echo "$antwort" | tail -3 | tr '\n' ' ')"; [ -n "${NACH_CLIP:-}" ] && bash "$NACH_CLIP" "$id"
    elif [ -e "abgelehnt/$id.txt" ]; then say "🛑 $id Notbremse: $(head -1 "abgelehnt/$id.txt")"
    elif [ -n "$LIMIT" ]; then offen=1; say "⏸️ $id: Claude-Nutzungslimit – Moment bleibt offen und wird nach der Pause neu geschnitten (kein Fehlversuch)"
    elif echo "$antwort" | grep -q "Failed to authenticate\|Invalid bearer token\|OAuth token has expired"; then
      # Login abgelaufen (2026-12-15): kein Fehlversuch zählen, Moment bleibt offen, Lauf sofort beenden
      say "🔑 Claude-Login abgelaufen – nichts geschnitten. Mio: ~/Clipping/automation/token_einrichten.sh ausführen"; exit 0
    else echo "$id" >> "$FEHL"; offen=1; say "❌ $id kein Clip entstanden${ABBRUCH:+ ($ABBRUCH)} – $(echo "$antwort" | tail -2 | tr '\n' ' ')"; fi
  done 3< "$f"
  # Fertig, wenn nichts mehr offen ist (Fehlversuche werden beim nächsten Durchgang noch einmal probiert)
  [ "$offen" = 0 ] && mv "$f" eingang/erledigt/ && say "Datei $(basename "$f") erledigt"
done

# ===== WoW-Zweig (2026-11-25, Mio): separater Ablauf, eigener Prompt, kein GTA-Check =====
# Aufträge: $CLIP/eingang/wow/wow_auftrag_<name>.md · Material/Arbeit/Ausgabe: ~/Clipping/wow/
# Rücktransfer: fertige MP4 + .txt zusätzlich nach $CLIP/wow_fertig/ (Drive), dort holt die Box sie ab.
WOW="$HOME/Clipping/wow"
if [ -d eingang/wow ]; then
  mkdir -p eingang/wow/erledigt wow_fertig "$WOW/fertig" "$WOW/arbeit" "$WOW/abgelehnt"
  for wa in eingang/wow/wow_auftrag_*.md; do
    [ -e "$wa" ] || continue
    wn=$(basename "$wa" .md); wn=${wn#wow_auftrag_}
    if ! [[ "$wn" =~ ^[A-Za-z0-9_-]+$ ]]; then say "⚠️ WoW-Auftrag mit ungültigem Namen übersprungen"; continue; fi
    if [ -s "$WOW/fertig/$wn.mp4" ]; then
      cp -f "$WOW/fertig/$wn.mp4" wow_fertig/ </dev/null; [ -e "$WOW/fertig/$wn.txt" ] && cp -f "$WOW/fertig/$wn.txt" wow_fertig/ </dev/null
      mv "$wa" eingang/wow/erledigt/; continue
    fi
    [ -e "$WOW/abgelehnt/$wn.txt" ] && { say "🛑 WoW $wn abgelehnt: $(head -1 "$WOW/abgelehnt/$wn.txt")"; mv "$wa" eingang/wow/erledigt/; continue; }
    n=$(grep -cx "wow-$wn" "$FEHL"); if [ "$n" -ge 2 ]; then say "⚠️ WoW $wn nach 2 Fehlversuchen ausgelassen"; continue; fi
    say "✂️ schneide WoW $wn"
    antwort=$( { cat "$AUTO/cut_wow_prompt.md"
                 printf '\n\n---\nArbeitsordner (CLIP): %s\nDatum: %s\nName: %s\nAuftrag:\n' "$CLIP" "$(date +%F)" "$wn"; cat "$wa"; } | \
      ${CLAUDE_TIMEOUT:+timeout $CLAUDE_TIMEOUT} claude -p --output-format stream-json --verbose --settings "$AUTO/settings.json" --permission-mode dontAsk \
        --add-dir "$HOME/Clipping" "$CLIP" 2>&1 | tee "$AUTO/letzter_lauf_wow.jsonl" | jq -rR 'fromjson? | select(.type=="result") | .result // empty' )
    jq -rR 'fromjson? | select(.type=="result") | .permission_denials[]? | "   ⛔ blockiert: \(.tool_name) \(.tool_input.command // .tool_input.file_path // "")"' "$AUTO/letzter_lauf_wow.jsonl" 2>/dev/null | head -10 | while read -r l; do say "$l"; done
    if [ -s "$WOW/fertig/$wn.mp4" ]; then
      cp -f "$WOW/fertig/$wn.mp4" wow_fertig/ </dev/null; [ -e "$WOW/fertig/$wn.txt" ] && cp -f "$WOW/fertig/$wn.txt" wow_fertig/ </dev/null
      mv "$wa" eingang/wow/erledigt/; say "✅ WoW $wn fertig – $(echo "$antwort" | tail -3 | tr '\n' ' ')"
    elif [ -e "$WOW/abgelehnt/$wn.txt" ]; then mv "$wa" eingang/wow/erledigt/; say "🛑 WoW $wn abgelehnt: $(head -1 "$WOW/abgelehnt/$wn.txt")"
    else echo "wow-$wn" >> "$FEHL"; say "❌ WoW $wn kein Clip – $(echo "$antwort" | tail -2 | tr '\n' ' ')"; fi
  done
fi
# ===== Ende WoW-Zweig =====

# Rohmaterial 3 Tage aufheben (für Korrekturen nach Mios Feedback)
find "$HOME/Clipping/arbeit" -mindepth 1 -maxdepth 1 -type d -name 'twitch-*' -mtime +3 -exec rm -rf {} + 2>/dev/null

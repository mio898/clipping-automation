#!/bin/bash
# Richtet einen langlebigen Claude-Login (1 Jahr) für die Clipping-Automatik ein.
# Version 2 (2026-12-16): Code wird automatisch übernommen – kein Kopieren mehr nötig.
echo "Gleich öffnet sich der Browser – dort mit deinem Claude-Konto bestätigen und den Code hier einfügen, falls gefragt."
echo "Den langen Code am Ende musst du NICHT kopieren – das Skript übernimmt ihn selbst."; echo
mkdir -p "$HOME/.config/clipping"; chmod 700 "$HOME/.config/clipping"; umask 077
MITSCHNITT="$(mktemp "$HOME/.config/clipping/mitschnitt.XXXXXX")"
script -q "$MITSCHNITT" claude setup-token
T="$(perl -0777 -ne 's/\e\[[0-9;?]*[A-Za-z]//g; s/\e\][^\a]*\a//g; if (/valid for 1 year\):(.*?)Store this token/s) { $t=$1; $t =~ s/\s+//g; print $1 if $t =~ /(sk-ant-oat01-[A-Za-z0-9_\-]+)/ }' "$MITSCHNITT")"
rm -f "$MITSCHNITT"
case "$T" in sk-ant-oat01-??????????*) ;; *) echo; echo "❌ Code konnte nicht übernommen werden. Bitte Claude Bescheid sagen."; exit 1;; esac
printf '%s' "$T" > "$HOME/.config/clipping/claude_token"; chmod 600 "$HOME/.config/clipping/claude_token"
echo; echo "✅ Gespeichert. Die Clipping-Automatik schneidet ab dem nächsten Durchlauf wieder (spätestens in 3 Minuten)."

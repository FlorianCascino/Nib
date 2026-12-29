#!/usr/bin/env bash
# Tries Pilot's scripts for Word, PowerPoint and Excel in the real apps, on a Mac.
#
#   scripts/office-check.sh            # all three
#   scripts/office-check.sh word       # one
#
# Works only in a new, empty document, never saves, and skips an app that has something
# open already. macOS asks once whether this terminal may control each app.
set -uo pipefail
cd "$(dirname "$0")/.."
SOURCE=Nib/Modules/Pilot/Mac/OfficeScripts.swift
WORK=$(mktemp -d "${TMPDIR:-/tmp}/nib-office.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

part() { awk -v name="$1" '$0 ~ "private static let " name " = #\"\"\"" {on=1; next} on && /"""#/ {exit} on' "$SOURCE"; }

# Stops after so many seconds; macOS has no `timeout`.
within() {
  local seconds=$1; shift
  "$@" & local pid=$!
  ( sleep "$seconds"; kill "$pid" 2>/dev/null ) >/dev/null 2>&1 & local guard=$!
  wait "$pid"; local code=$?
  kill "$guard" 2>/dev/null; wait "$guard" 2>/dev/null
  return $code
}

APP=""; NAME=""; THINGS=""; ONE=""; SCRIPT=""; MINE=""; BAD=0
say() { within 40 osascript "$SCRIPT" "$@" 2>&1; }
front() { within 15 osascript -e "tell application \"$NAME\" to get name of $ONE" 2>/dev/null; }
# try <what> <order…>: only while the document in front is still the one made here.
try() {
  if [ "$(front)" != "$MINE" ]; then echo "   STOP: another document is in front"; return 1; fi
  local started=$(perl -MTime::HiRes=time -e 'print time'); local result; result=$(say "$@"); local code=$?
  local took=$(perl -MTime::HiRes=time -e "printf '%.2f', time - $started")
  if [ $code -eq 0 ]; then echo "   ok   $took  $* → $result"; else echo "   BAD  $took  $* → $result"; BAD=$((BAD + 1)); fi
}
# How many times undo it takes to get back to where it was.
back() {
  local before; before=$(say read); try "$@" || return
  local n; for n in 1 2 3 4 5 6 7 8 9 10 11 12; do
    [ "$(front)" = "$MINE" ] || { echo "   STOP: another document is in front"; return; }
    say undo 1 >/dev/null
    if [ "$(say read)" = "$before" ]; then echo "        undo × $n"; return; fi
  done
  echo "        undo: not back after 12"
}

begin() {
  APP=$1; NAME=$2; THINGS=$3; ONE=$4; SCRIPT="$WORK/$APP.scpt"
  echo; echo "━━ $NAME"
  { part common; part "$APP"; } > "$WORK/$APP.applescript"
  if ! osacompile -o "$SCRIPT" "$WORK/$APP.applescript" 2> "$WORK/errors"; then echo "   DOESN'T COMPILE: $(cat "$WORK/errors")"; BAD=$((BAD + 1)); return 1; fi
  echo "   compiles"
  WAS_RUNNING=$(pgrep -x "$NAME" >/dev/null && echo yes || echo no)
  if [ "$WAS_RUNNING" = yes ]; then
    local count; count=$(within 60 osascript -e "tell application \"$NAME\" to count of $THINGS" 2>&1)
    if [ "$count" != 0 ]; then echo "   SKIPPED: $count open already (or no permission yet)"; return 1; fi
  else
    open -gb "$5"; sleep 8
  fi
  # A copy of a file instead of a new document, for a Mac where the app won't make one.
  if [ -n "${NIB_CHECK_FILE:-}" ]; then open -b "$5" "$NIB_CHECK_FILE"; sleep 15; fi
  local made; [ -n "${NIB_CHECK_FILE:-}" ] || made=$(within 90 osascript "$SCRIPT" new 2>&1) || { echo "   NO NEW DOCUMENT: $made"; BAD=$((BAD + 1)); return 1; }
  sleep 1; MINE=$(front); echo "   new: “${MINE}”"; [ -n "$MINE" ]
}
end() {
  [ "$(front)" = "$MINE" ] && within 20 osascript -e "tell application \"$NAME\" to close $ONE saving no" >/dev/null 2>&1
  if [ "$WAS_RUNNING" = no ] && [ "$(osascript -e "tell application \"$NAME\" to count of $THINGS" 2>/dev/null)" = 0 ]; then osascript -e "tell application \"$NAME\" to quit" >/dev/null 2>&1; fi
}

word() {
  begin word "Microsoft Word" documents "active document" com.microsoft.Word || return
  try heading "0 1" "Voorstel klantportaal"; try add end "De klantenservice krijgt 900 telefoontjes per week." "Ruim de helft gaat over bestellingen."
  try heading "end 1" "Aanpak"; try heading "end 1" "Planning"; try add 4 "We werken in drie stappen: “kijken”, maken en meten."
  try bullets 5 "Eerst kijken" "Dan maken"; try table 7 "Wie | Wat" "Anna | Budget" "Tom | Planning"
  say read | sed 's/^/        /'
  back text 2 "Per week bellen er 900 klanten."; back add 2 "Een alinea." "Nog een."; back style "3 heading2"; back comment 2 "Waar komt dit getal vandaan?"; back replace "" week maand; back delete 3; back heading "2 2" "Tussenkop"; back bullets 2 "Een" "Twee"; back table 2 "A | B" "1 | 2"; back contents 0; back track on
  try go heading Aanpak; try size 18; try size up; try font "" Georgia; try colour "selection red"; try align center; try style "selection quote"; try "break" here; try go end; try go start; try go "page 1"; try add here "Op de plek van de cursor."
  try count words; try count pages; try count characters; try contents 0; try contents update; try track accept; try track off
  say read | sed 's/^/        /'
  end
}

powerpoint() {
  begin powerpoint "Microsoft PowerPoint" presentations "active presentation" com.microsoft.Powerpoint || return
  try cover 0 "Kwartaalcijfers" "Q4 2026"; try slide end "De omzet groeide met 54%" "Twee nieuwe klanten in de zorg" "Kosten bleven gelijk"; try slide end "Vooruitblik" "Website in februari"; try slide 1 "Agenda" "Cijfers" "Vooruitblik"
  say read | sed 's/^/        /'
  back title 2 "Programma"; back body 2 "Een" "Twee"; back add 2 "Drie"; back notes 2 "Vertel eerst waarom."; back text 2.1 "Anders"; back slide end "Nieuw" "Punt een" "Punt twee"; back table 4 "Wie | Wat" "Anna | Budget"; back replace "" Website Site; back move "4 2"; back copy 2; back delete 2; back delete 2.2; back cover 0 "Titel" "Onder"
  try notes 2 "Dit zeg ik erbij."; try go 1; try go next; try go last; try go previous; try count slides; try hide this; try move "this end"; try table last "Wie | Wat" "Anna | Budget"
  say read | sed 's/^/        /'
  end
}

excel() {
  begin excel "Microsoft Excel" workbooks "active workbook" com.microsoft.Excel || return
  local first; first=$(within 15 osascript -e 'tell application "Microsoft Excel" to get name of active sheet')
  try rows A1 "Maand | Omzet | Kosten | Status" "Januari | 12000 | 9000 | Open" "Februari | 15000.5 | 9500 | Dicht" "Maart | 9000 | 8800 | Open" "April | 21000 | 12000 | Open"
  try cell E1 Winst; try fill E2:E5 "=B2-C2"; try cell G1 "2026-12-31"; try cell G2 "12%"; try cell G3 "'0612345678"
  say read | sed 's/^/        /'
  try snapshot; try calc "" "=SUM(B2:B5)"; try calc "" "=INDEX(A2:A5,MATCH(MAX(B2:B5),B2:B5,0))"; try calc "" "=SUM(B2:B5)*1000"; try count "B2:B5 AVERAGE"; try count "? SUM" Omzet
  try go B2; try total "above SUM B6"; try count "selection SUM"; try sort "B down"; try sort "? up" Maand; try filter D Open; try filter "?" ">100" Omzet; try filter off
  try format "B2:B6 euro"; try format "? euro" Kosten; try format "1:1 header"; try format "G2 percent"; try mark "E2:E5 red" "<3000"; try mark "D2:D5 green" "Open"; try mark "A1 yellow" all
  try insert "row 3"; try delete "row 3"; try insert "column C"; try delete "column C"; try delete "column ?" Status; try freeze row; try width; try chart "column A1:B5" "Omzet per maand"; try chart "pie selection"
  try go H1; try "fill" F2:F5 "=IF(E2>4000,\"goed\",\"matig\")"; try go F2; try fill down; try replace "" goed prima; try table; try sheet "" Overzicht; try sheet name Totaal; try sheet new Extra; try sheet "" Totaal
  say read | sed 's/^/        /'
  local saved="$WORK/sheet.txt"; try sheet "" "$first"; say snapshot > "$saved"; try cell A2 "Anders"; try sort "B up"; try restore "$saved"
  say snapshot > "$saved.after"; if cmp -s "$saved" "$saved.after"; then echo "        restored exactly"; else echo "        restore differs"; for one in "$saved" "$saved.after"; do tr '\035\036\037' '^\n|' < "$one" | sed 's/^/          /'; done; fi
  end
}

for one in ${@:-word powerpoint excel}; do "$one"; done
echo; echo "$BAD went wrong"

# Tries Nib's scripts in one real Office app on this throwaway Mac, without an account.
pic() { screencapture -x /tmp/p.png; sips -Z 1000 -s format jpeg -s formatOptions 40 /tmp/p.png --out /tmp/shot.jpg >/dev/null && echo "PIC $(base64 -i /tmp/shot.jpg | tr -d '\n')" | fold -w 4000; }
case $1 in word) NAME="Microsoft Word"; ID=com.microsoft.Word;; excel) NAME="Microsoft Excel"; ID=com.microsoft.Excel;; powerpoint) NAME="Microsoft PowerPoint"; ID=com.microsoft.Powerpoint;; esac
defaults write $ID kSubUIAppCompletedFirstRunSetup1507 -bool true
for place in com.microsoft.office; do
  for key in kFREIntelligenceServicesConsentV2Key kFREEnterpriseTelemetryInfoKey HasUserSeenFREDialog HasUserSeenEnterpriseFREDialog DefaultsToLocalOpenSave; do defaults write $place $key -bool true; done
  for key in OfficeAutoSignIn ShowWhatsNewOnLaunch OfficeExperiencesAnalyzingContentPreference OfficeExperiencesDownloadingContentPreference ConnectedOfficeExperiencesPreference OptionalConnectedExperiencesPreference; do defaults write $place $key -bool false; done
  defaults write $place DiagnosticDataTypePreference -string ZeroDiagnosticData
done
defaults write com.microsoft.autoupdate2 AcknowledgedDataCollectionPolicy RequiredDataOnly
defaults write com.microsoft.autoupdate2 HowToCheck Manual
pkill -f "Microsoft AutoUpdate"
DB="$HOME/Library/Application Support/com.apple.TCC/TCC.db"
for client in /bin/bash /usr/bin/osascript /opt/hca/hosted-compute-agent /opt/hca/start_hca.sh /usr/local/opt/runner/provisioner/provisioner /usr/local/opt/runner/runprovisioner.sh; do
  sqlite3 "$DB" "insert or replace into access (service,client,client_type,auth_value,auth_reason,auth_version,indirect_object_identifier_type,indirect_object_identifier,flags) values ('kTCCServiceAppleEvents','$client',1,2,3,1,0,'$ID',0)" || true
done

echo "━━ every mistake in the script"
part() { awk -v name="$1" '$0 ~ "private static let " name " = #\"\"\"" {on=1; next} on && /"""#/ {exit} on' Nib/Modules/Pilot/Mac/OfficeScripts.swift; }
{ part common; part $1; } > /tmp/try.applescript
for n in $(seq 1 25); do
  osacompile -o /tmp/try.scpt /tmp/try.applescript 2> /tmp/err && { echo "compiles after $((n - 1)) lines left out"; break; }
  cat /tmp/err; line=$(sed -nE 's/.*applescript:([0-9]+): .*/\1/p' /tmp/err | head -1); [ -n "$line" ] || break
  [ "$line" = "$old" ] && break; old=$line
  sed -n "${line}p" /tmp/try.applescript; sed -i '' "${line}s/^/--/" /tmp/try.applescript
done

echo "━━ first start"
open -b $ID; sleep 20; pkill -f "Microsoft AutoUpdate"; sleep 1
ui() { perl -e 'alarm shift; exec @ARGV' 60 osascript - "$NAME" "$1" <<'A'
on walk(e, d, wanted)
  set out to ""
  tell application "System Events"
    set r to "?"
    set t to ""
    try
      set r to role of e
    end try
    try
      set t to (name of e) as text
    end try
    if t is "missing value" or t is "" then
      try
        set t to (description of e) as text
      end try
    end if
    if wanted is "" then set out to d & r & " “" & t & "”" & linefeed
    if r is "AXButton" or r is "AXRadioButton" or r is "AXCheckBox" then
      if wanted is not "" and t contains wanted then
        click e
        return "PRESSED " & t
      end if
    end if
    if (count of d) < 16 then
      set kids to {}
      try
        set kids to UI elements of e
      end try
      repeat with k in kids
        set more to my walk(k, d & "  ", wanted)
        if more starts with "PRESSED" then return more
        set out to out & more
      end repeat
    end if
  end tell
  return out
end walk
on run argv
  set out to ""
  tell application "System Events" to tell process (item 1 of argv)
    set frontmost to true
    set ws to windows
  end tell
  repeat with w in ws
    tell application "System Events" to set n to name of w
    if n is not "Open new and recent files" then
      set more to my walk(w, "", item 2 of argv)
      if more starts with "PRESSED" then return more
      set out to out & more
    end if
  end repeat
  return out
end run
A
}
at() { osascript -e "tell application \"System Events\" to tell process \"$NAME\"" -e 'set w to first window whose name is not "Open new and recent files"' -e 'set {x, y} to position of w' -e 'set {a, b} to size of w' -e "click at {x + (a * $1) as integer, y + (b * $2) as integer}" -e 'end tell' 2>&1 | head -2; }
for word in Next "don't send" Accept Done Close; do echo "$word: $(ui "$word" | tail -1 | cut -c1-200)"; sleep 2; done; ui "" | head -40; pic
case $1 in
  word) printf '' > /tmp/leeg.txt; textutil -convert docx -output /tmp/leeg.docx /tmp/leeg.txt; export NIB_CHECK_FILE=/tmp/leeg.docx;;
  powerpoint) cp scripts/probe/leeg.pptx /tmp/leeg.pptx; export NIB_CHECK_FILE=/tmp/leeg.pptx;;
esac
bash scripts/office-check.sh $1 > /tmp/out.txt 2>&1 & check=$!
for n in 1 2 3 4 5 6; do sleep 25; kill -0 $check 2>/dev/null && pic; done; wait $check
cat /tmp/out.txt
pic

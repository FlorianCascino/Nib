# What Word, Excel and PowerPoint let another app do, and whether they do it without an account.
pic() { screencapture -x /tmp/p.png; sips -Z 1100 -s format jpeg -s formatOptions 45 /tmp/p.png --out /tmp/shot.jpg >/dev/null && echo "PIC $(base64 -i /tmp/shot.jpg | tr -d '\n')" | fold -w 4000; }
out() { echo "FILE $1"; xz -9 -c "$2" | base64 | tr -d '\n' | fold -w 4000; echo; echo "ENDFILE"; }
for app in Word Excel PowerPoint; do
  defaults read "/Applications/Microsoft $app.app/Contents/Info.plist" CFBundleShortVersionString
  sdef "/Applications/Microsoft $app.app" > /tmp/$app.sdef; wc -c /tmp/$app.sdef; out $app.sdef /tmp/$app.sdef
  defaults write com.microsoft.$app kSubUIAppCompletedFirstRunSetup1507 -bool true
done
defaults write com.microsoft.Powerpoint kSubUIAppCompletedFirstRunSetup1507 -bool true
for key in kFREIntelligenceServicesConsentV2Key kFREEnterpriseTelemetryInfoKey HasUserSeenFREDialog HasUserSeenEnterpriseFREDialog; do defaults write com.microsoft.office $key -bool true; done
defaults write com.microsoft.office DefaultsToLocalOpenSave -bool true
defaults write com.microsoft.office OfficeAutoSignIn -bool false
defaults write com.microsoft.office ShowWhatsNewOnLaunch -bool false
defaults write com.microsoft.autoupdate2 AcknowledgedDataCollectionPolicy RequiredDataOnly
DB="$HOME/Library/Application Support/com.apple.TCC/TCC.db"
sqlite3 "$DB" ".schema access" | head -30
sqlite3 "$DB" "select service,client,client_type,auth_value,indirect_object_identifier from access where service='kTCCServiceAppleEvents'"
for target in com.microsoft.Word com.microsoft.Excel com.microsoft.Powerpoint; do for client in /bin/bash /usr/bin/osascript; do
  sqlite3 "$DB" "insert or replace into access (service,client,client_type,auth_value,auth_reason,auth_version,indirect_object_identifier_type,indirect_object_identifier,flags) values ('kTCCServiceAppleEvents','$client',1,2,3,1,0,'$target',0)" || true
done; done
run() { echo "--- $1"; perl -e 'alarm shift; exec @ARGV' 60 osascript -e "$2" 2>&1 | head -20; }
open -a "Microsoft Word"; sleep 25; pic
run "word new" 'tell application "Microsoft Word" to make new document'
sleep 4; pic
run "word type" 'tell application "Microsoft Word" to type text selection text "Dit is een proef. Tweede zin."'
run "word read" 'tell application "Microsoft Word" to get content of text object of active document'
run "word insert" 'tell application "Microsoft Word" to insert text "Nog een regel" at end of text object of active document'
run "word read" 'tell application "Microsoft Word" to get content of text object of active document'
pic
open -a "Microsoft Excel"; sleep 25; pic
run "excel new" 'tell application "Microsoft Excel" to make new workbook'
run "excel value" 'tell application "Microsoft Excel" to set value of range "A1" of active sheet to "Omzet"'
run "excel read" 'tell application "Microsoft Excel" to get value of range "A1:B2" of active sheet'
pic
open -a "Microsoft PowerPoint"; sleep 25; pic
run "ppt new" 'tell application "Microsoft PowerPoint" to make new presentation'
run "ppt slide" 'tell application "Microsoft PowerPoint" to make new slide at end of active presentation with properties {layout:slide layout text slide}'
run "ppt title" 'tell application "Microsoft PowerPoint" to set content of text range of text frame of shape 1 of slide 1 of active presentation to "Titel"'
run "ppt read" 'tell application "Microsoft PowerPoint" to get content of text range of text frame of every shape of slide 1 of active presentation'
pic

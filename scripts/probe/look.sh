# Tries Nib's scripts in the real Office apps on this throwaway Mac, without an account.
pic() { screencapture -x /tmp/p.png; sips -Z 1000 -s format jpeg -s formatOptions 40 /tmp/p.png --out /tmp/shot.jpg >/dev/null && echo "PIC $(base64 -i /tmp/shot.jpg | tr -d '\n')" | fold -w 4000; }
for app in Word Excel Powerpoint; do defaults write com.microsoft.$app kSubUIAppCompletedFirstRunSetup1507 -bool true; done
for key in kFREIntelligenceServicesConsentV2Key kFREEnterpriseTelemetryInfoKey HasUserSeenFREDialog HasUserSeenEnterpriseFREDialog DefaultsToLocalOpenSave; do defaults write com.microsoft.office $key -bool true; done
defaults write com.microsoft.office OfficeAutoSignIn -bool false
defaults write com.microsoft.office ShowWhatsNewOnLaunch -bool false
defaults write com.microsoft.autoupdate2 AcknowledgedDataCollectionPolicy RequiredDataOnly
DB="$HOME/Library/Application Support/com.apple.TCC/TCC.db"
for target in com.microsoft.Word com.microsoft.Excel com.microsoft.Powerpoint; do for client in /bin/bash /usr/bin/osascript /opt/hca/hosted-compute-agent /opt/hca/start_hca.sh /usr/local/opt/runner/provisioner/provisioner /usr/local/opt/runner/runprovisioner.sh; do
  sqlite3 "$DB" "insert or replace into access (service,client,client_type,auth_value,auth_reason,auth_version,indirect_object_identifier_type,indirect_object_identifier,flags) values ('kTCCServiceAppleEvents','$client',1,2,3,1,0,'$target',0)" || true
done; done
for app in word powerpoint excel; do bash scripts/office-check.sh $app > /tmp/out-$app.txt 2>&1 & done
for n in 1 2 3; do sleep 50; pic; done
wait
cat /tmp/out-word.txt /tmp/out-powerpoint.txt /tmp/out-excel.txt
pic

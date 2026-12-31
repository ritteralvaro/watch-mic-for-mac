#!/bin/zsh
# Espera o relógio parear (até 60 min) e instala o app nele.
cd "$(dirname "$0")/.."
. ./ajustes.sh
achar() {
  xcrun devicectl list devices --timeout 10 -q -j build/aparelhos.json >/dev/null 2>&1
  python3 -c '
import json
for d in json.load(open("build/aparelhos.json"))["result"]["devices"]:
    if d.get("hardwareProperties",{}).get("platform")=="watchOS" and d.get("connectionProperties",{}).get("pairingState")=="paired":
        print(d["hardwareProperties"]["udid"], d["hardwareProperties"].get("productType"), d.get("deviceProperties",{}).get("osVersionNumber"), d.get("deviceProperties",{}).get("developerModeStatus")); break' 2>/dev/null
}
echo "Looking for your Apple Watch. Keep it on your wrist, unlocked, on the same Wi-Fi. Developer Mode must be on."
FIM=$((SECONDS + 3600))
while [ $SECONDS -lt $FIM ]; do
  R=$(achar); [ -n "$R" ] && break; sleep 5
done
[ -z "$R" ] && { echo "No paired Apple Watch in 60 minutes."; exit 1; }
echo "Watch: ${R#* }"; UDID=${R%% *}
echo $UDID > .relogio
for t in 1 2 3 4 5; do
  ./gerar-config.sh
  xcodebuild -project MicRelogio.xcodeproj -scheme MicRelogio -destination "id=$UDID" -destination-timeout 900 -derivedDataPath build/dd DEVELOPMENT_TEAM=$EQUIPE PRODUCT_BUNDLE_IDENTIFIER=$ID -allowProvisioningUpdates -allowProvisioningDeviceRegistration build > build/instalar.log 2>&1 \
  && xcrun devicectl device install app --timeout 180 --device $UDID build/dd/Build/Products/Debug-watchos/MicRelogio.app >> build/instalar.log 2>&1 \
  && { echo "Installed on the watch."; exit 0; }
  echo "Try $t failed:"; grep -iE "error" build/instalar.log | sort -u | head -4; sleep 15
done
exit 1

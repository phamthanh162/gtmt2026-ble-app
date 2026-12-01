import os
import plistlib
import xml.etree.ElementTree as ET

# 1. Configure iOS Info.plist
plist_path = "ios/Runner/Info.plist"
if os.path.exists(plist_path):
    with open(plist_path, "rb") as f:
        plist = plistlib.load(f)
    plist["NSBluetoothAlwaysUsageDescription"] = "Ung dung can quyen Bluetooth LE de quet goi quang ba cam bien va dinh vi trong nha."
    plist["NSBluetoothPeripheralUsageDescription"] = "Ung dung can quyen Bluetooth LE de quet thiet bi EFR32xG21."
    with open(plist_path, "wb") as f:
        plistlib.dump(plist, f)
    print("Updated ios/Runner/Info.plist")

# 2. Configure AndroidManifest.xml
manifest_path = "android/app/src/main/AndroidManifest.xml"
if os.path.exists(manifest_path):
    with open(manifest_path, "r", encoding="utf-8") as f:
        xml_txt = f.read()
    perms = [
        '<uses-permission android:name="android.permission.BLUETOOTH_SCAN" android:usesPermissionFlags="neverForLocation" />',
        '<uses-permission android:name="android.permission.BLUETOOTH_CONNECT" />',
        '<uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" />',
        '<uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION" />',
        '<uses-feature android:name="android.hardware.bluetooth_le" android:required="true" />',
    ]
    insert_block = "\n    ".join(p for p in perms if p.split('"')[1] not in xml_txt)
    if insert_block:
        xml_txt = xml_txt.replace("<application", f"    {insert_block}\n    <application", 1)
        with open(manifest_path, "w", encoding="utf-8") as f:
            f.write(xml_txt)
    print("Updated android/app/src/main/AndroidManifest.xml")

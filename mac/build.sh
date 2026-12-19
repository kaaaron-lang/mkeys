#!/bin/bash
# Builds Mkeys.app and Mkeys.dmg. Needs the Xcode command line tools.
# SIGN_ID set: signed with that identity. Unset: ad hoc (permissions must be granted again after each rebuild).
set -e
cd "$(dirname "$0")"
APP="Mkeys.app"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
clang ${MKEYS_DEFS:-} -fobjc-arc -O2 -Wall -mmacosx-version-min=11.0 -arch arm64 -arch x86_64 \
  -framework Cocoa -framework IOKit -framework Carbon -framework ServiceManagement -framework QuartzCore -framework CoreText -framework Security -lz \
  main.m Fx.m Update.m Usage.m Account.m Firmware.m -o "$APP/Contents/MacOS/Mkeys"
strip -x "$APP/Contents/MacOS/Mkeys"
cp Info.plist "$APP/Contents/Info.plist"
cp ../gen/vialgen.py ../data/words.gz ../data/syl.txt "$APP/Contents/Resources/"
mkdir -p "$APP/Contents/Resources/fx"; cp fx/*.png fx/LICENSE*.txt "$APP/Contents/Resources/fx/"
# icon
I=build-icon.iconset; rm -rf "$I"; mkdir "$I"
for n in 16 32 128 256 512; do sips -z $n $n icon-1024.png --out "$I/icon_${n}x${n}.png" >/dev/null; sips -z $((n*2)) $((n*2)) icon-1024.png --out "$I/icon_${n}x${n}@2x.png" >/dev/null; done
iconutil -c icns "$I" -o "$APP/Contents/Resources/AppIcon.icns"; rm -rf "$I"
codesign --force -s "${SIGN_ID:--}" "$APP"
codesign -d -r- "$APP" 2>&1 | tail -1
du -sh "$APP"
# dmg with an Applications link
D=build-dmg; rm -rf "$D" Mkeys.dmg; mkdir "$D"; cp -R "$APP" "$D/"; ln -s /Applications "$D/Applications"
hdiutil create -volname "Mkeys" -srcfolder "$D" -ov -format UDZO Mkeys.dmg >/dev/null; rm -rf "$D"
ls -la Mkeys.dmg

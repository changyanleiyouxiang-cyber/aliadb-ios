#!/bin/bash
set -e
cd "$(dirname "$0")"
which xcodegen >/dev/null 2>&1 || brew install xcodegen
xcodegen generate --spec project.yml
rm -rf build
xcodebuild -project AliADB.xcodeproj -scheme AliADB -configuration Release -sdk iphoneos \
  -destination 'generic/platform=iOS' -archivePath build/AliADB.xcarchive \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
mkdir -p build/Payload
cp -R build/AliADB.xcarchive/Products/Applications/AliADB.app build/Payload/AliADB.app
cd build && zip -qry AliADB.ipa Payload
echo "output: $(pwd)/AliADB.ipa"

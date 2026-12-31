#!/bin/zsh
# build.sh        builds and signs build/Hands-free.app
# build.sh test   builds and runs the tests (no camera used)
set -e
here=${0:A:h}; out=$here/build
target=arm64-apple-macos13.0
mkdir -p $out
if [[ $1 == test ]]; then
  extra=(); [[ -f $here/Tests/Recorded.swift ]] && extra=(-D RECORDED $here/Tests/Recorded.swift)
  swiftc -target $target $extra ${(@)${(@f)"$(ls $here/Sources/*.swift)"}:#*/main.swift} $here/Tests/MadeUpHand.swift $here/Tests/main.swift -o $out/tests
  exec $out/tests $out/indicator.png
fi
app=$out/Hands-free.app
mkdir -p $app/Contents/MacOS
swiftc -O -target $target $here/Sources/*.swift -o $app/Contents/MacOS/Hands-free
cp $here/Info.plist $app/Contents/Info.plist
# Basic ("ad hoc") signing needs no certificate, but macOS may ask for permissions again after each rebuild.
# To sign with a certificate of your own, put the command in sign-local.sh, which git ignores.
if [[ -x $here/sign-local.sh ]]; then
  $here/sign-local.sh $app $here/Hands-free.entitlements
else
  codesign --force --sign - --entitlements $here/Hands-free.entitlements $app
fi

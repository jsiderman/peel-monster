#!/bin/zsh
set -eu
cd "$(dirname "$0")"
tempDir=$(mktemp -d)
trap 'rm -f "$tempDir/Check"; rmdir "$tempDir"' EXIT
swiftc -O Sources/{Sheet,Print,CutLine,Separation,Packing}.swift Tests/Check.swift -o "$tempDir/Check"
"$tempDir/Check"

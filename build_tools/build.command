#!/bin/zsh
set -eu
cd "${0:A:h:h}"
/usr/bin/python3 -B build.py --platform macos --arch all
/usr/bin/open "$PWD/dist"

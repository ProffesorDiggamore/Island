#!/bin/zsh
# Double-click to build Island, install it to /Applications, and launch it.
cd "$(dirname "$0")"
if ! command -v swiftc >/dev/null 2>&1; then
  echo "Island needs Apple's Command Line Tools. Installing them now…"
  xcode-select --install
  read -r "?When the install finishes, double-click start.command again. Press Return to close."
  exit 1
fi
./build.sh --install || read -r "?Build failed — scroll up for the reason. Press Return to close."

#!/bin/bash
set -euo pipefail
library_root="$(cd "$(dirname "$0")/.." && pwd)"
python3 "$library_root/Scripts/harness-update.py" install
bash "$library_root/Prototypes/StandaloneLinux/scripts/build-ish.sh"
python3 "$library_root/LibraryDemo/scripts/generate-project.py"
echo 'Open LibraryDemo/LibraryDemo.xcodeproj. The app consumes the local Swift package.'

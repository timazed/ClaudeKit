#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../../.." && pwd)"
exec bash "$root/Scripts/bootstrap-library.sh"

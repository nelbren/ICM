#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/icm-pf.sh"
[[ $EUID == 0 ]] || { echo "Se requiere sudo" >&2; exit 1; }
release_rules

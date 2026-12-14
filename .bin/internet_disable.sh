#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/icm-pf.sh"

policy=/etc/icm-utm.uuid
mode=apply
case ${1:-} in
    --preview|--refresh) mode=$1; shift ;;
esac
if [[ $# != 1 && ! ( $mode == --preview && $# == 2 ) ]]; then
    echo "Uso: $0 [--preview] IP_ICMd [UUID_solo_para_vista_previa]" >&2
    exit 1
fi
uuid=${2:-}
if [[ -z $uuid && -f $policy ]]; then
    [[ $(stat -f '%u:%Lp' "$policy") == 0:644 ]] || {
        echo "Se requiere $policy de root con permisos 644" >&2; exit 1
    }
    uuid=$(cat "$policy")
fi

if [[ $mode == --preview ]]; then
    candidate=$(rules "$1" "$uuid")
    echo "$candidate"
    pfctl -nf - <<< "$candidate"
    exit
fi
[[ $EUID == 0 ]] || { echo "Se requiere sudo" >&2; exit 1; }
ipv4 "$1" || { echo "IPv4 de ICMd inválida" >&2; exit 1; }
apply_rules "$1" "$uuid" "$mode"

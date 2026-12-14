#!/bin/bash
set -eu
[[ $# == 2 ]] || { echo "Uso: $0 IP_ICMd INICIO|REVISAR|FIN" >&2; exit 1; }
dir=$(dirname "$0")
case "$2" in
    INICIO) exec "$dir/internet_disable.sh" "$1" ;;
    REVISAR) exec "$dir/internet_disable.sh" --refresh "$1" ;;
    FIN) exec "$dir/internet_enable.sh" ;;
    *) echo "Acción desconocida: $2" >&2; exit 1 ;;
esac

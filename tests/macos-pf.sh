#!/bin/bash
# Pruebas de contrato con datos simulados. PF solo analiza la sintaxis.
set -euo pipefail
cd "$(dirname "$0")/.."
source .bin/icm-pf.sh
uuid=AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE
running_uuid=$uuid
vm=192.0.2.71
server=198.51.100.4
mode=host
extra=
members=
bridge=bridge72
ps() {
    echo "/Applications/UTM.app/Contents/XPCServices/QEMULauncher -device e1000,mac=0A:01:00:02:AB:CD,netdev=net0 -netdev vmnet-$mode,id=net0 -uuid $running_uuid $extra"
}
arp() { echo "? ($vm) at a:1:0:2:ab:cd on bridge72 ifscope [bridge]"; }
ifconfig() {
    echo "member: vmenet8 flags=3"
    echo "0a:01:00:02:ab:cd Vlan1 vmenet8 1100"
    echo "$members"
}
route_interface() {
    if [[ $1 == "$server" ]]; then echo "${iface_test:-en3}"; else echo "$bridge"; fi
}
strict=$(rules "$server" "")
base="pass quick on lo0 all
pass out quick on en3 inet proto tcp from self to $server port 8080 keep state"
deny='block drop out quick inet proto tcp to 1.1.1.1 port 443 label "ICM_PROBE"
block drop quick all'
[[ $strict == "$base
$deny" ]] || exit 1
[[ $(iface_test=lo0 rules "$server" "") == "${strict/en3/lo0}" ]] || exit 1
check_strict() {
    [[ $(rules "$server" "$1" 2>/dev/null) == "$strict" ]] || exit 1
}
check_vm() {
    local result
    result=$(rules "$server" "$uuid")
    [[ $result == "$base
pass out quick on bridge72 inet proto tcp from self to $vm port 22 keep state
$deny" ]] || exit 1
    /sbin/pfctl -nf - <<< "$result"
}
check_vm
vm=192.0.2.72
check_vm
check_strict 00000000-BBBB-CCCC-DDDD-EEEEEEEEEEEE
mode=shared check_strict "$uuid"
mode=bridged check_strict "$uuid"
extra='-netdev user,id=net1' check_strict "$uuid"
members='member: en1' check_strict "$uuid"
members='member: vmenet9' check_strict "$uuid"
bridge=utun3 check_strict "$uuid"
vm='' check_strict "$uuid"
if rules '1.2.3.4 pass all' "" 2>/dev/null; then exit 1; fi
if rules '256.1.2.3' "" 2>/dev/null; then exit 1; fi
echo 'OK: reglas base, SSH dinámico, identidad, aislamiento, ruta y validación IPv4.'

# No llamar al PF real para las operaciones con privilegios.
state=$(mktemp -d)
trap 'rm -f "$state/log.out" "$state/version2" "$state/log" "$state/mock" "$state/active" "$state/token" "$state/rules"; rmdir "$state"' EXIT
touch "$state/mock"
packets=0
probe=blocked
nc() {
    [[ $* == '-4 -n -z -G 2 -w 2 1.1.1.1 443' ]] || return 0
    if [[ $probe == open ]]; then return 0; fi
    if [[ $probe == blocked ]]; then packets=$((packets+1)); fi
    return 1
}
# La salida de consultas debe seguir disponible y los errores deben propagarse.
pfctl() {
    echo 'Status: Enabled'
    echo 'No ALTQ support in kernel' >&2
    echo 'ALTQ related functions disabled' >&2
    echo 'pfctl: Use of -f option, could result in flushing of rules' >&2
    echo 'present in the main ruleset added by the system at startup.' >&2
    echo 'See /etc/pf.conf for further details.' >&2
    echo '133 states cleared' >&2
    echo 'diagnóstico adicional' >&2
    return "$1"
}
output=$(icm_pfctl 0 2>"$state/log")
[[ $output == 'Status: Enabled' && $(cat "$state/log") == 'diagnóstico adicional' ]]
result=0
icm_pfctl 7 >/dev/null 2>"$state/log" || result=$?
[[ $result == 7 ]]
grep -Fx 'diagnóstico adicional' "$state/log" >/dev/null
: > "$state/log"

pfctl() {
    printf "%s\n" "$*" >> "$state/log"
    case "$*" in
        -sr) echo 'anchor "com.apple/*" all' ;;
        '-s info') echo 'Status: Enabled' ;;
        -E) echo 'Token : 12345' >&2 ;;
        "-a $anchor -s labels") echo "ICM_PROBE 10 $packets 0 0 0 $packets 0" ;;
        "-a com.apple/zzz.ICM -F rules") : > "$state/mock" ;;
        "-a $anchor -sr") cat "$state/mock" ;;
        "-a $anchor -f -") cat > "$state/mock" ;;
        "-a $anchor -F rules") : > "$state/mock" ;;
        '-nf -'|'-F states'|'-X 12345'|"-k 0.0.0.0/0 -k $vm") return 0 ;;
        *) echo "Operación inesperada: $*" >&2; return 1 ;;
    esac
}
apply_rules "$server" "$uuid" apply >"$state/log.out"
[[ ! -s $state/log.out ]]
apply_rules "$server" "$uuid" --refresh
mode=shared
apply_rules "$server" "$uuid" --refresh
[[ $(cat "$state/mock") == "$strict" ]] || exit 1
release_rules
release_rules
[[ ! -s $state/mock && ! -e $state/token ]] || exit 1
[[ $(grep -c '^-E$' "$state/log") == 1 ]] || exit 1
[[ $(grep -c '^-F states$' "$state/log") == 1 ]] || exit 1
[[ $(grep -c '^-k ' "$state/log") == 1 ]] || exit 1
[[ $(grep -c '^-X 12345$' "$state/log") == 1 ]] || exit 1
echo 'OK: activación, revisión, revocación y retirada simuladas.'

[[ $anchor == com.apple/000.ICM && $packets == 2 ]] || exit 1
for probe in open unchanged; do
    if (set -e; apply_rules "$server" "" apply) 2>/dev/null; then exit 1; fi
    [[ ! -s $state/active && ! -s $state/rules ]] || exit 1
    release_rules
done
echo 12345 > "$state/token"
release_rules
grep -Fx -- '-a com.apple/zzz.ICM -F rules' "$state/log" >/dev/null
echo 'OK: salida abierta, bloqueo sin confirmar y retirada heredada.'

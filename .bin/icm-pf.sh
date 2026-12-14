#!/bin/bash
# Funciones compartidas por los comandos de PF de macOS.
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH LC_ALL=C
anchor=com.apple/000.ICM
legacy_anchor=com.apple/zzz.ICM
state=/var/run/icm-pf

# El descriptor 3 conserva stdout para las consultas y solo captura stderr.
icm_pfctl() {
    local diagnostics line result=0
    diagnostics=$(pfctl "$@" 2>&1 >&3) || result=$?
    [[ -n $diagnostics ]] || return "$result"
    if (( result != 0 )); then
        printf '%s\n' "$diagnostics" >&2
        return "$result"
    fi
    while IFS= read -r line; do
        case "$line" in
            'No ALTQ support in kernel'|'ALTQ related functions disabled'|\
            'pfctl: Use of -f option, could result in flushing of rules'|\
            'present in the main ruleset added by the system at startup.'|\
            'See /etc/pf.conf for further details.'|'') continue ;;
        esac
        [[ $line =~ ^[0-9]+[[:space:]]states[[:space:]]cleared$ ]] && continue
        printf '%s\n' "$line" >&2
    done <<< "$diagnostics"
} 3>&1

ipv4() {
    local octet
    [[ $1 =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || return 1
    for octet in ${1//./ }; do
        [[ $octet == 0 || $octet != 0* ]] && ((octet <= 255)) || return 1
    done
    (( ${1%%.*} > 0 && ${1%%.*} < 224 ))
}

route_interface() {
    route -n get "$1" | awk '/interface:/ {print $2}'
}

# Un solo adaptador vmnet-host en la VM QEMU en ejecución.
active_mac() {
    ps -axww -o command= | awk -v uuid="$1" '
    /^\/Applications\/UTM[.]app\/.*\/QEMULauncher / {
        found = adapters = host = cards = other = 0
        for (i=1; i<=NF; i++) {
            if ($i=="-uuid" && toupper($(i+1))==toupper(uuid)) found=1
            if ($i=="-netdev") {
                adapters++
                if ($(i+1) ~ /^vmnet-host,/ && $(i+1) ~ /,id=net0(,|$)/) host++
            }
            if ($i=="-nic" || $i=="-net") other++
            if ($i ~ /,mac=.*[, ]netdev=net0(,|$)/) {
                split($i, parts, ",mac=")
                split(parts[2], addr, ",")
                mac=tolower(addr[1])
                cards++
            }
        }
        if (found) {
            matches++
            if (adapters==1 && host==1 && cards==1 && !other) result=mac
        }
    }
    END {if (matches==1 && result!="") print result; else exit 1}'
}

# arp puede omitir los ceros iniciales de cada octeto.
virtual_peer() {
    local mac peer ip vm_bridge
    [[ $1 =~ ^[[:xdigit:]]{8}(-[[:xdigit:]]{4}){3}-[[:xdigit:]]{12}$ ]] || return 1
    mac=$(active_mac "$1") || return 1
    [[ $mac =~ ^[[:xdigit:]]{2}(:[[:xdigit:]]{2}){5}$ ]] || return 1
    peer=$(arp -an | awk -v mac="$mac" '
        function norm(s, a,i,r) {
            if (split(tolower(s),a,":")!=6) return ""
            for (i=1;i<=6;i++) r=r (length(a[i])==1?"0":"") a[i]
            return r
        }
        $3=="at" && norm($4)==norm(mac) && $5=="on" && $6~/^bridge[0-9]+$/ {
            gsub(/[()]/,"",$2); print $2,$6
        }') || return 1
    [[ $peer =~ ^[0-9.]+\ bridge[0-9]+$ ]] || return 1
    read -r ip vm_bridge <<< "$peer"
    ipv4 "$ip" && [[ $(route_interface "$ip") == "$vm_bridge" ]] || return 1
    ifconfig "$vm_bridge" | awk -v mac="$mac" '
        $1=="member:" {members++; port=$2}
        tolower($1)==mac && $2=="Vlan1" {learned=$3}
        END {exit !(members==1 && port~/^vmenet[0-9]+$/ && learned==port)}' || return 1
    echo "$vm_bridge $ip"
}

rules() {
    local ip=$1 uuid=$2 iface peer
    ipv4 "$ip" || { echo "IPv4 de ICMd inválida" >&2; return 1; }
    iface=$(route_interface "$ip") || return 1
    [[ $iface =~ ^(en[0-9]+|lo0)$ ]] || {
        echo "Ruta a ICMd no autorizada: $iface" >&2; return 1
    }
    echo 'pass quick on lo0 all'
    echo "pass out quick on $iface inet proto tcp from self to $ip port 8080 keep state"
    if [[ -n $uuid ]]; then
        if peer=$(virtual_peer "$uuid"); then
            echo "pass out quick on ${peer% *} inet proto tcp from self to ${peer#* } port 22 keep state"
        else
            echo "SSH omitido: comprueba UUID, Host Only, puente exclusivo y ARP de la VM." >&2
        fi
    fi
    probe_rules
}

# Una conexión fallida por sí sola también podría indicar falta de ruta.
probe_rules() {
    echo 'block drop out quick inet proto tcp to 1.1.1.1 port 443 label "ICM_PROBE"'
    echo 'block drop quick all'
}

probe_packets() {
    icm_pfctl -a "$anchor" -s labels | awk '
        $1=="ICM_PROBE" && $3~/^[0-9]+$/ {print $3; found++}
        END {exit found!=1}'
}

verify_block() {
    local before after
    before=$(probe_packets) || return 1
    if nc -4 -n -z -G 2 -w 2 1.1.1.1 443; then
        echo "❌ PF permitió una conexión externa a 1.1.1.1:443." >&2
        return 1
    fi
    after=$(probe_packets) || return 1
    if ((after <= before)); then
        echo "❌ PF no registró el bloqueo de prueba. Comprueba la ruta y las anclas." >&2
        return 1
    fi
}

apply_rules() {
    local candidate current token status old_vm
    umask 077
    # Nunca recargar pf.conf ni activar un ancla que PF no evalúa.
    icm_pfctl -sr | grep -F 'anchor "com.apple/*"' >/dev/null || {
        echo "PF no tiene activa el ancla com.apple/*" >&2; exit 1
    }
    mkdir -p "$state"
    if [[ $3 == --refresh && ! -s $state/token ]]; then
        echo "ICM ya no tiene una sesión de PF" >&2; exit 1
    fi

    if [[ -s $state/token && ! -f $state/version2 ]]; then
        echo "Ejecuta INTERNET_ENABLE para retirar la sesión anterior de ICM." >&2
        exit 1
    fi
    # Si se pierde la ruta, retirar todas las excepciones de salida.
    if ! candidate=$(rules "$1" "$2"); then
        candidate='pass quick on lo0 all'$'\n'"$(probe_rules)"
    fi
    current=
    if [[ -s $state/active ]]; then
        current=$(icm_pfctl -a "$anchor" -sr) || current=
    fi
    if [[ -s $state/token && -s $state/rules && -n $current &&
          $(cat "$state/rules") == "$candidate" && $(cat "$state/active") == "$current" ]] &&
          icm_pfctl -s info | grep '^Status: Enabled' >/dev/null; then
        if [[ $3 != --refresh ]]; then verify_block || return 1; fi
        return 0
    fi

    icm_pfctl -nf - <<< "$candidate"
    if [[ ! -s $state/token ]]; then
        touch "$state/version2"
        status=$(pfctl -E 2>&1) || { echo "$status" >&2; exit 1; }
        token=$(awk '/Token/ {print $NF}' <<< "$status")
        [[ $token =~ ^[0-9]+$ ]] || { echo "PF no devolvió token" >&2; exit 1; }
        echo "$token" > "$state/token"
    fi
    icm_pfctl -a "$anchor" -f - <<< "$candidate"
    icm_pfctl -s info | grep '^Status: Enabled' >/dev/null
    # Las conexiones preexistentes podrían eludir las nuevas restricciones.
    if [[ -s $state/rules && -s $state/active && $(cat "$state/active") == "$current" &&
          $(head -n 2 "$state/rules") == "$(head -n 2 <<< "$candidate")" ]]; then
        # Al retirar SSH, cerrar solo las conexiones hacia la VM anterior.
        old_vm=$(awk '/port 22 / {print $12}' "$state/rules")
        if [[ -n $old_vm ]]; then
            ipv4 "$old_vm" || return 1
            icm_pfctl -k 0.0.0.0/0 -k "$old_vm"
        fi
    else
        icm_pfctl -F states
    fi
    verify_block || return 1
    icm_pfctl -a "$anchor" -sr > "$state/active"
    [[ -s $state/active ]] || return 1
    echo "$candidate" > "$state/rules"
}

release_rules() {
    local token
    if [[ ! -s $state/token ]]; then
        echo "No hay una sesión de PF de ICM que retirar."
        return 0
    fi
    token=$(cat "$state/token")
    [[ $token =~ ^[0-9]+$ ]] || return 1
    local target=$anchor
    if [[ ! -f $state/version2 ]]; then target=$legacy_anchor; fi
    icm_pfctl -a "$target" -F rules
    icm_pfctl -X "$token"
    rm -f "$state/token" "$state/version2" "$state/rules" "$state/active"
    echo "Se retiraron las reglas de ICM."
}

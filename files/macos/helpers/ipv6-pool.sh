#!/usr/bin/env bash
# Manage the explicit IPv6 aliases macOS needs because it has no IP_FREEBIND.
set -euo pipefail

die() { printf 'ipv6-pool: %s\n' "$*" >&2; exit 1; }

expand_ipv6() {
    local input="${1%%%*}" left="" right="" missing=0
    input="${input%%/*}"
    local -a left_groups=() right_groups=() groups=()
    if [[ "$input" == *"::"* ]]; then
        left="${input%%::*}"
        right="${input#*::}"
        [[ "$right" == "$input" ]] && right=""
        [[ -n "$left" ]] && IFS=':' read -r -a left_groups <<< "$left"
        [[ -n "$right" ]] && IFS=':' read -r -a right_groups <<< "$right"
        missing=$((8 - ${#left_groups[@]} - ${#right_groups[@]}))
        ((missing >= 0)) || return 1
        groups=("${left_groups[@]}")
        for ((i = 0; i < missing; i++)); do groups+=("0"); done
        groups+=("${right_groups[@]}")
    else
        IFS=':' read -r -a groups <<< "$input"
    fi
    ((${#groups[@]} == 8)) || return 1
    local group
    for group in "${groups[@]}"; do
        [[ "$group" =~ ^[0-9A-Fa-f]{1,4}$ ]] || return 1
        printf '%x\n' "0x$group"
    done
}


compress_groups() {
    local -a groups=("$@") out_left=() out_right=()
    local best_start=-1 best_len=0 cur_start=-1 cur_len=0 i group
    for ((i = 0; i <= 8; i++)); do
        group="sentinel"
        ((i < 8)) && group="${groups[$i]}"
        if [[ "$group" == "0" ]]; then
            ((cur_start < 0)) && cur_start=$i
            cur_len=$((cur_len + 1))
        else
            if ((cur_len > best_len)); then
                best_start=$cur_start
                best_len=$cur_len
            fi
            cur_start=-1
            cur_len=0
        fi
    done
    if ((best_len < 2)); then
        local IFS=':'
        printf '%s\n' "${groups[*]}"
        return 0
    fi
    for ((i = 0; i < best_start; i++)); do out_left+=("${groups[$i]}"); done
    for ((i = best_start + best_len; i < 8; i++)); do out_right+=("${groups[$i]}"); done
    local left="" right=""
    if ((${#out_left[@]})); then
        local IFS=':'
        left="${out_left[*]}"
    fi
    if ((${#out_right[@]})); then
        local IFS=':'
        right="${out_right[*]}"
    fi
    printf '%s::%s\n' "$left" "$right"
}

render() {
    local iface="$1" prefix="$2" count="$3" out_bits="${4:-64}" addr bits group
    [[ "$iface" =~ ^[A-Za-z0-9_.-]+$ ]] || die "invalid interface: $iface"
    [[ "$count" =~ ^[0-9]+$ ]] && ((count >= 1 && count <= 512)) || die "count must be 1-512"
    [[ "$out_bits" =~ ^[0-9]+$ ]] && ((out_bits >= 48 && out_bits <= 128)) || die "bits must be 48-128"
    addr="${prefix%%/*}"
    bits="${prefix#*/}"
    [[ "$bits" == "64" ]] || die "macOS installer expects a /64 prefix, got $prefix"
    local -a groups=()
    while IFS= read -r group; do groups+=("$group"); done < <(expand_ipv6 "$addr")
    ((${#groups[@]} == 8)) || die "invalid IPv6 prefix: $prefix"
    local base="${groups[0]}:${groups[1]}:${groups[2]}:${groups[3]}"
    for ((i = 1; i <= count; i++)); do
        addr="$(compress_groups "${groups[0]}" "${groups[1]}" "${groups[2]}" "${groups[3]}" 0 0 f75 "$(printf '%x' "$i")")"
        printf '%s\t%s\t%s\n' "$iface" "$addr" "$out_bits"
    done
}

detect() {
    local iface
    local -a local_groups=()
    iface="$(route -n get -inet6 default 2>/dev/null | awk '/interface:/{print $2; exit}')"
    [[ -n "$iface" ]] || iface="$(route -n get default 2>/dev/null | awk '/interface:/{print $2; exit}')"
    [[ -n "$iface" ]] || return 1
    while read -r _ addr _ bits _; do
        [[ "$bits" == "64" ]] || continue
        local_groups=()
        while IFS= read -r group; do local_groups+=("$group"); done < <(expand_ipv6 "$addr")
        ((${#local_groups[@]} == 8)) || continue
        [[ "${local_groups[0]}" =~ ^[23][0-9a-f]{0,3}$ ]] || continue
        printf '%s\t%s:%s:%s:%s::/64\n' "$iface" "${local_groups[0]}" "${local_groups[1]}" "${local_groups[2]}" "${local_groups[3]}"
        return 0
    done < <(ifconfig "$iface" inet6 2>/dev/null)
    return 1
}

apply_once() {
    local file="$1" iface addr bits failed=0
    while IFS=$'\t' read -r iface addr bits; do
        [[ -n "$iface" ]] || continue
        if ifconfig "$iface" inet6 2>/dev/null | grep -Fq "inet6 $addr "; then
            continue
        fi
        ifconfig "$iface" inet6 "$addr" prefixlen "$bits" alias 2>/dev/null || failed=1
    done < "$file"
    ((failed == 0))
}

apply() {
    local file="$1"
    [[ -f "$file" ]] || die "pool file not found: $file"
    for _ in $(seq 1 120); do
        apply_once "$file" && return 0
        sleep 1
    done
    apply_once "$file" || die "IPv6 aliases could not be assigned"
}

remove() {
    local file="$1" iface addr bits
    [[ -f "$file" ]] || return 0
    while IFS=$'\t' read -r iface addr bits; do
        [[ -n "$iface" ]] || continue
        ifconfig "$iface" inet6 "$addr" delete 2>/dev/null || true
    done < "$file"
}

ready() {
    local file="$1" iface addr bits missing=0
    [[ -f "$file" ]] || die "pool file not found: $file"
    while IFS=$'\t' read -r iface addr bits; do
        [[ -n "$iface" ]] || continue
        if ! ifconfig "$iface" inet6 2>/dev/null | grep -Fq "inet6 $addr "; then
            missing=$((missing + 1))
        fi
    done < "$file"
    ((missing == 0))
}

case "${1:-}" in
    render) shift; (($# == 3 || $# == 4)) || die "usage: render IFACE PREFIX COUNT [BITS]"; render "$@" ;;
    detect) detect ;;
    apply) (($# == 2)) || die "usage: apply FILE"; apply "$2" ;;
    remove) (($# == 2)) || die "usage: remove FILE"; remove "$2" ;;
    wait)
        (($# == 2)) || die "usage: wait FILE"
        for _ in $(seq 1 180); do ready "$2" && exit 0; sleep 1; done
        die "IPv6 aliases did not appear" ;;
    *) die "usage: render|detect|apply|remove|wait" ;;
esac

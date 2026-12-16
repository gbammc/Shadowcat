#!/usr/bin/env bash
# The link printed at the end contains your proxy key. Keep it private.
set -euo pipefail
export LC_ALL=C
umask 077

die() { echo "$*" >&2; exit 1; }

usage() {
    printf 'Usage:\n  bash %s --remote <user@host> [--update] <public IPv4>\n  sudo bash %s [--update] <public IPv4>\n' "$0" "$0"
}

deploy_remote() {
    (( $# >= 2 )) || { usage >&2; exit 1; }
    local target=$1
    shift
    local update_flag=""
    if [[ $1 == --update ]]; then update_flag=--update; shift; fi
    (( $# == 1 )) || { usage >&2; exit 1; }
    (( EUID != 0 )) || die "Run remote mode without sudo; sudo runs on the server."
    [[ -n $target && $target != -* && $target != *[[:space:]]* ]] || die "Invalid SSH destination."

    local public_ipv4=$1 octet
    local -a octets
    [[ $public_ipv4 =~ ^(0|[1-9][0-9]{0,2})(\.(0|[1-9][0-9]{0,2})){3}$ ]] || die "Expected a public IPv4 address."
    IFS=. read -r -a octets <<<"$public_ipv4"
    for octet in "${octets[@]}"; do
        (( octet <= 255 )) || die "Expected a public IPv4 address."
    done

    local payload remote_command
    payload=$(base64 <"${BASH_SOURCE[0]}" | tr -d '\r\n')
    remote_command=$(cat <<REMOTE
set -eu
umask 077
script=\$(mktemp)
trap 'rm -f -- "\$script"' 0
printf '%s' '$payload' | base64 -d >"\$script"
sudo bash "\$script" $update_flag '$public_ipv4'
REMOTE
    )
    exec ssh -t -o StrictHostKeyChecking=ask -- "$target" "$remote_command"
}

case ${1:-} in
    -h|--help) usage; exit 0 ;;
    --remote) shift; deploy_remote "$@" ;;
esac

if [[ $(uname -s) != Linux ]]; then
    usage >&2
    die "Use --remote from your Mac, without sudo."
fi

update=0
if [[ ${1:-} == --update ]]; then update=1; shift; fi
(( $# == 1 )) || { usage >&2; exit 1; }
host=$1
[[ $EUID -eq 0 ]] || die "Run with sudo on the Ubuntu server."
[[ -d /run/systemd/system ]] || die "This script needs a running systemd."
for cmd in apt-get dpkg-deb python3 ss systemctl flock; do
    command -v "$cmd" >/dev/null || die "Missing command: $cmd"
done
python3 -c 'import ipaddress,sys; ipaddress.IPv4Address(sys.argv[1])' "$host"

port=8388
dir=/opt/sing-box-karing
service=sing-box-karing.service
unit=/etc/systemd/system/$service
marker="Managed by deploy-sing-box.sh v1"
exec 9>/run/sing-box-karing-install.lock
flock -n 9 || die "Another deployment is running."
if [[ -e $dir || -L $dir ]]; then
    [[ ! -L $dir && -f $dir/.owner && $(cat "$dir/.owner") == "$marker" ]] ||
        die "Existing $dir belongs to another installation."
fi
loaded=$(systemctl show -p FragmentPath --value "$service" 2>/dev/null) || loaded=""
if [[ -n $loaded && $loaded != "$unit" ]]; then die "Existing unit: $loaded"; fi
if [[ -e $unit || -L $unit ]]; then
    [[ ! -L $unit && -f $unit && $(head -n 1 "$unit") == "# $marker" ]] ||
        die "Existing $unit belongs to another installation."
fi
if ! systemctl is-active --quiet "$service"; then
    [[ -z $(ss -H -lntu "sport = :$port") ]] || die "TCP or UDP $port is occupied."
fi

[[ -d /opt ]] || install -d -m 0755 /opt
work=$(mktemp -d /opt/.sing-box-karing.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
if [[ ! -d $dir ]]; then
    mkdir -m 0755 "$work/new"
    echo "$marker" > "$work/new/.owner"
    mv -T "$work/new" "$dir"
fi
if [[ ! -x $dir/sing-box || $update == 1 ]]; then
    # Only the official repository and its own signed index are used for download.
    # Use a private APT index to leave the host's sources and package state intact.
    command -v curl >/dev/null || die "Install curl and ca-certificates with apt, then rerun."
    chmod 0711 "$work"
    repo=$work/repository
    install -d -m 0755 "$repo" "$repo/lists"
    install -d -m 0700 -o _apt "$repo/download"
    curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 https://sing-box.app/gpg.key -o "$repo/key.asc"
    cat >"$repo/official.sources" <<REPO
Types: deb
URIs: https://deb.sagernet.org/
Suites: *
Components: *
Signed-By: $repo/key.asc
REPO
    chmod 0644 "$repo/key.asc" "$repo/official.sources"
    apt=(apt-get -o "Dir::Etc::sourcelist=$repo/official.sources" -o Dir::Etc::sourceparts=- -o "Dir::State::lists=$repo/lists" -o Dir::Cache::pkgcache= -o Dir::Cache::srcpkgcache= -o Acquire::Retries=2)
    (
        umask 022
        "${apt[@]}" update && cd "$repo/download" && "${apt[@]}" download sing-box
    )
    dpkg-deb -x "$repo"/download/sing-box_*.deb "$work/pkg"
    install -m 0755 "$work/pkg/usr/bin/sing-box" "$dir/.sing-box.new"
fi

if [[ ! -f $dir/server.json ]]; then
    python3 - "$work/server.json" "$port" <<'PY'
import base64, json, secrets, sys
key = base64.b64encode(secrets.token_bytes(16)).decode()
config = {
    "log": {"level": "warn"},
    "inbounds": [{"type": "shadowsocks", "listen": "0.0.0.0",
                  "listen_port": int(sys.argv[2]), "method": "2022-blake3-aes-128-gcm",
                  "password": key}]
}
with open(sys.argv[1], "x") as f:
    json.dump(config, f, indent=2)
    f.write("\n")
PY
    mv "$work/server.json" "$dir/server.json"
fi
changed=0
if [[ -x $dir/.sing-box.new ]]; then
    "$dir/.sing-box.new" check -c "$dir/server.json"
    mv -fT "$dir/.sing-box.new" "$dir/sing-box"
    changed=1
else
    "$dir/sing-box" check -c "$dir/server.json"
fi

# systemd >= 247 can pass a root-only file to an unprivileged service as a credential.
version=$(systemctl --version)
read -r _ major _ <<<"$version"
cfg="$dir/server.json"
creds=""
if (( major >= 247 )); then
    cfg="%d/server.json"
    creds=$'DynamicUser=yes\nLoadCredential=server.json:'"$dir/server.json"
fi
cat >"$work/unit" <<UNIT
# $marker
[Unit]
Description=sing-box Shadowsocks for Karing
After=network.target
[Service]
$creds
ExecStart=$dir/sing-box run -c $cfg
Restart=on-failure
RestartSec=3
NoNewPrivileges=yes
CapabilityBoundingSet=
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
[Install]
WantedBy=multi-user.target
UNIT
if ! cmp -s "$work/unit" "$unit"; then
    install -m 0644 "$work/unit" "$unit"
    changed=1
fi
systemctl daemon-reload
# Recover an update interrupted after the atomic rename but before restart.
running=$(systemctl show -p MainPID --value "$service" 2>/dev/null) || running=0
if [[ $running =~ ^[1-9][0-9]*$ && ! /proc/$running/exe -ef $dir/sing-box ]]; then changed=1; fi
if (( changed )); then systemctl restart "$service"; else systemctl start "$service"; fi

ready=0
for attempt in {1..25}; do
    pid=$(systemctl show -p MainPID --value "$service")
    if [[ $pid =~ ^[1-9][0-9]*$ ]] && ss -H -ltnp "sport = :$port" | grep -F "pid=$pid," >/dev/null &&
       ss -H -lunp "sport = :$port" | grep -F "pid=$pid," >/dev/null; then ready=1; break; fi
    sleep 0.2
done
(( ready )) || die "Listeners not ready. Inspect: sudo journalctl -u $service -n 40"
systemctl enable "$service"
if command -v ufw >/dev/null; then
    ufw_state=$(ufw status)
    if [[ $ufw_state == "Status: active"* ]]; then
        ufw allow "$port/tcp"
        ufw allow "$port/udp"
    fi
fi
printf 'Service ready on this host (TCP + UDP %s). Check the cloud firewall separately.\n' "$port"
python3 - "$dir/server.json" "$host" <<'PY'
import json, sys
from urllib.parse import quote
with open(sys.argv[1]) as f:
    node = json.load(f)["inbounds"][0]
auth = quote(node["method"], safe="") + ":" + quote(node["password"], safe="")
print(f"ss://{auth}@{sys.argv[2]}:{node['listen_port']}#sing-box")
PY

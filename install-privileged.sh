#!/bin/bash
# One-time privileged setup so future VPN connects need NO password.
# Run once:
#   sudo GP_SERVERS="prod=vpn.example.com,fallback=vpn-fallback.example.com" ./install-privileged.sh
# (or GP_SERVER=vpn.example.com for a single gateway). Every listed gateway is
# baked into the helper's allowlist; re-run this to add or remove one.
#
# To add gateways later without re-running this, also trust their domain:
#   sudo GP_SERVERS="$GP_SERVERS" GP_SERVER_DOMAINS=example.com ./install-privileged.sh
# The helper then accepts any hostname under example.com, so a new gateway
# only needs adding to GP_SERVERS.
#
# Installs:
#   /usr/local/sbin/gp-tunnel        root-owned tunnel helper (hardcoded flags)
#   /usr/local/sbin/gp-vpnc-script   root-owned copy of vpnc-script
#   /usr/local/sbin/gp-hipreport.sh  root-owned copy of openconnect's hipreport.sh
#   /etc/sudoers.d/gp-tunnel         NOPASSWD rule scoped to gp-tunnel only
set -euo pipefail

[ "$(id -u)" -eq 0 ] || { echo "Please run with sudo: sudo $0" >&2; exit 1; }

REAL_USER="${SUDO_USER:-$(logname 2>/dev/null || echo root)}"
SRC="$(cd "$(dirname "$0")" && pwd)"

# shellcheck source=gp-servers.sh
. "$SRC/gp-servers.sh"
HOSTS="$(gp_server_hosts)" || exit 1
DOMAINS="$(gp_server_domains)" || exit 1
VPNC_SRC="/opt/homebrew/etc/vpnc/vpnc-script"
OC="/opt/homebrew/bin/openconnect"

[ -x "$OC" ] || { echo "openconnect not found at $OC" >&2; exit 1; }
[ -f "$SRC/gp-tunnel" ] || { echo "gp-tunnel not found next to installer" >&2; exit 1; }

mkdir -p /usr/local/sbin

echo "[*] Installing root-owned tunnel helper (gateways: $HOSTS${DOMAINS:+; plus any host under $DOMAINS})..."
sed -e "s/__GP_SERVERS__/$HOSTS/" -e "s/__GP_SERVER_DOMAINS__/$DOMAINS/" \
  "$SRC/gp-tunnel" > "$SRC/.gp-tunnel.tmp"
install -o root -g wheel -m 0755 "$SRC/.gp-tunnel.tmp" /usr/local/sbin/gp-tunnel
rm -f "$SRC/.gp-tunnel.tmp"

# Prefer our patched copy (guards the noisy networksetup DNS fallback); else stock.
if [ -f "$SRC/gp-vpnc-script" ]; then
  echo "[*] Installing root-owned patched vpnc-script..."
  install -o root -g wheel -m 0755 "$SRC/gp-vpnc-script" /usr/local/sbin/gp-vpnc-script
elif [ -f "$VPNC_SRC" ]; then
  echo "[*] Installing root-owned vpnc-script copy (stock)..."
  install -o root -g wheel -m 0755 "$VPNC_SRC" /usr/local/sbin/gp-vpnc-script
else
  echo "[!] No vpnc-script found; openconnect default script will be used."
fi

# openconnect ships hipreport.sh. Copy it rather than pointing the helper at it:
# everything under /opt/homebrew is user-writable, and the helper runs it as root.
HIP_SRC="/opt/homebrew/opt/openconnect/libexec/openconnect/hipreport.sh"
if [ -f "$HIP_SRC" ]; then
  echo "[*] Installing root-owned copy of openconnect's HIP report script..."
  install -o root -g wheel -m 0755 "$HIP_SRC" /usr/local/sbin/gp-hipreport.sh
else
  echo "[i] openconnect's hipreport.sh not found at $HIP_SRC; HIP report will not be submitted."
fi

echo "[*] Installing scoped NOPASSWD sudoers rule for $REAL_USER..."
RULE="/etc/sudoers.d/gp-tunnel"
TMP="$(mktemp)"
printf '%s ALL=(root) NOPASSWD: /usr/local/sbin/gp-tunnel\n' "$REAL_USER" > "$TMP"
# validate BEFORE installing so we never leave a broken sudoers file
if visudo -cf "$TMP" >/dev/null 2>&1; then
  install -o root -g wheel -m 0440 "$TMP" "$RULE"
  rm -f "$TMP"
  echo "[✓] Done. '$REAL_USER' can now bring up the tunnel with no password."
else
  rm -f "$TMP"
  echo "[!] sudoers validation failed; nothing installed for sudo." >&2
  exit 1
fi

#!/bin/bash
# Signs Hangar.app so macOS remembers its Accessibility (and other TCC) grant
# across rebuilds.
#
# Why this exists: macOS ties a permission grant to the app's code signature.
# An ad-hoc signature (`codesign -s -`) changes on every build, so each rebuild
# looks like a brand-new app and macOS forgets you ever allowed it — you'd have
# to re-grant Accessibility every time. Signing with a stable self-signed
# identity gives the app a designated requirement that stays constant across
# rebuilds (it pins the bundle id + the certificate, not the per-build hash), so
# you grant Accessibility once and it sticks.
#
# The identity is a self-signed code-signing certificate kept in a dedicated
# keychain (it holds no secrets and never leaves this machine). It's created on
# first run and reused after. Set HANGAR_ADHOC=1 to skip all of this and sign
# ad-hoc instead (grants will reset each build).
#
# Usage: scripts/sign.sh path/to/Hangar.app
set -euo pipefail

APP="${1:?usage: sign.sh <app>}"
IDENTITY="Hangar Local Dev"
KEYCHAIN="$HOME/Library/Keychains/hangar-signing.keychain-db"
KEYCHAIN_PW="hangar"   # dev-only keychain; the cert it holds is not a secret

# Sign the bundle with $1 ("-" for ad-hoc). We copy it to a local temp dir and
# sign there because the project may live in an iCloud/file-provider folder
# (e.g. ~/Documents) whose sync daemon keeps re-adding extended attributes, which
# makes codesign fail with "resource fork, Finder information, or similar
# detritus not allowed". We strip attributes on the local copy, sign it, then
# put the finished bundle back.
sign_with() {
  local who="$1" tmp target
  tmp="$(mktemp -d)"; target="$tmp/$(basename "$APP")"
  ditto "$APP" "$target"
  xattr -cr "$target" 2>/dev/null || true
  if codesign --force --sign "$who" --identifier local.hangar.launcher "$target" 2>/dev/null; then
    rm -rf "$APP"; ditto "$target" "$APP"; rm -rf "$tmp"; return 0
  fi
  rm -rf "$tmp"; return 1
}

adhoc() {
  sign_with - || true
  echo "Signed ad-hoc (macOS will ask for Accessibility again after each rebuild)."
}

if [ "${HANGAR_ADHOC:-0}" = "1" ] || ! command -v openssl >/dev/null 2>&1; then
  adhoc; exit 0
fi

# Create the self-signed identity once.
if ! security find-identity "$KEYCHAIN" 2>/dev/null | grep -qF "\"$IDENTITY\""; then
  echo "Creating a reusable signing identity ('$IDENTITY') so Accessibility sticks…"
  tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
  cat > "$tmp/cert.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = v3
prompt = no
[dn]
CN = $IDENTITY
[v3]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF
  if ! openssl req -x509 -newkey rsa:2048 -keyout "$tmp/key.pem" -out "$tmp/cert.pem" \
        -days 3650 -nodes -config "$tmp/cert.cnf" >/dev/null 2>&1; then
    echo "openssl could not create a certificate; falling back." >&2; adhoc; exit 0
  fi
  # -legacy is needed for OpenSSL 3's PKCS#12; LibreSSL rejects the flag, so retry without.
  openssl pkcs12 -export -legacy -out "$tmp/id.p12" -inkey "$tmp/key.pem" -in "$tmp/cert.pem" \
        -passout "pass:$KEYCHAIN_PW" -name "$IDENTITY" >/dev/null 2>&1 \
    || openssl pkcs12 -export -out "$tmp/id.p12" -inkey "$tmp/key.pem" -in "$tmp/cert.pem" \
        -passout "pass:$KEYCHAIN_PW" -name "$IDENTITY" >/dev/null 2>&1 \
    || { echo "Could not package the certificate; falling back." >&2; adhoc; exit 0; }

  security create-keychain -p "$KEYCHAIN_PW" "$KEYCHAIN" 2>/dev/null || true
  security unlock-keychain -p "$KEYCHAIN_PW" "$KEYCHAIN"
  security set-keychain-settings "$KEYCHAIN"   # no auto-lock out from under codesign
  if ! security import "$tmp/id.p12" -k "$KEYCHAIN" -P "$KEYCHAIN_PW" -T /usr/bin/codesign >/dev/null 2>&1; then
    echo "Could not import the certificate; falling back." >&2; adhoc; exit 0
  fi
  # Let codesign use the key without an interactive prompt.
  security set-key-partition-list -S apple-tool:,apple: -s -k "$KEYCHAIN_PW" "$KEYCHAIN" >/dev/null 2>&1 || true
fi

# codesign finds an identity by name through the keychain search list, so make
# sure our keychain is on it (without dropping the ones already there).
existing="$(security list-keychains -d user | sed -e 's/^[[:space:]]*"//' -e 's/"[[:space:]]*$//')"
if ! printf '%s\n' "$existing" | grep -qxF "$KEYCHAIN"; then
  # shellcheck disable=SC2086
  security list-keychains -d user -s $existing "$KEYCHAIN"
fi
security unlock-keychain -p "$KEYCHAIN_PW" "$KEYCHAIN" 2>/dev/null || true

if sign_with "$IDENTITY"; then
  echo "Signed with '$IDENTITY' (Accessibility grant will persist across rebuilds)."
else
  echo "Signing with '$IDENTITY' failed; falling back." >&2; adhoc
fi

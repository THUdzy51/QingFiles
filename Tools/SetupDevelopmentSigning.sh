#!/bin/bash
set -euo pipefail
umask 077

profile_dir="$HOME/Library/Application Support/QingFiles/Development"
profile="$profile_dir/signing-identity"
certificate_name="QingFiles Local Development"
keychain="$(/usr/bin/security default-keychain -d user | /usr/bin/sed 's/^[[:space:]]*"//; s/"[[:space:]]*$//')"
mkdir -p "$profile_dir"

has_identity() {
    /usr/bin/security find-identity -v -p codesigning |
        /usr/bin/awk -v fingerprint="$1" '$2 == fingerprint { found = 1 } END { exit !found }'
}

if [[ -f "$profile" ]]; then
    IFS= read -r fingerprint < "$profile"
    if ! has_identity "$fingerprint"; then
        printf 'The saved QingFiles signing identity is unavailable. Unlock its keychain or restore that identity before updating.\n' >&2
        exit 1
    fi
    printf 'Using existing QingFiles development identity %s\n' "$fingerprint"
    exit 0
fi

scratch="$(mktemp -d "${TMPDIR:-/tmp}/qingfiles-signing.XXXXXXXX")"
trap 'rm -r -- "$scratch"' EXIT
existing="$(/usr/bin/security find-certificate -a -c "$certificate_name" -Z "$keychain" 2>/dev/null |
    /usr/bin/awk '/SHA-1 hash:/ { print $3 }' || true)"
if [[ "$existing" == *$'\n'* ]]; then
    printf 'Several QingFiles development certificates exist. Select the intended certificate before saving a signing profile.\n' >&2
    exit 1
fi

if [[ -n "$existing" ]]; then
    /usr/bin/security find-certificate -c "$certificate_name" -p "$keychain" > "$scratch/certificate.pem"
else
    cat > "$scratch/certificate.conf" <<'CONFIG'
[req]
prompt = no
distinguished_name = subject
x509_extensions = signing
[subject]
CN = QingFiles Local Development
O = QingFiles Local Development
[signing]
basicConstraints = critical,CA:TRUE,pathlen:0
keyUsage = critical,digitalSignature,keyCertSign
extendedKeyUsage = critical,codeSigning
CONFIG
    /usr/bin/openssl req -new -x509 -newkey rsa:3072 -nodes -sha256 -days 3650 \
        -config "$scratch/certificate.conf" -keyout "$scratch/private-key.pem" \
        -out "$scratch/certificate.pem" 2> "$scratch/generation.log"
    # The temporary directory is private. Import the key into the user's keychain,
    # allowing codesign to use it, then remove the temporary key material on exit.
    /usr/bin/openssl rsa -in "$scratch/private-key.pem" -out "$scratch/signing-key.pem" 2> "$scratch/conversion.log"
    /usr/bin/security import "$scratch/signing-key.pem" -k "$keychain" -f openssl \
        -t priv -T /usr/bin/codesign
    /usr/bin/security add-certificates -k "$keychain" "$scratch/certificate.pem"
fi

fingerprint="$(/usr/bin/openssl x509 -in "$scratch/certificate.pem" -noout -fingerprint -sha1 |
    /usr/bin/sed 's/.*=//; s/://g' | /usr/bin/tr 'a-f' 'A-F')"
if ! has_identity "$fingerprint"; then
    # Trust this certificate for code signing in the current user's trust store.
    /usr/bin/security add-trusted-cert -r trustRoot -p codeSign -k "$keychain" "$scratch/certificate.pem"
fi
if ! has_identity "$fingerprint"; then
    printf 'The development certificate has no usable signing key. Check its keychain access before building.\n' >&2
    exit 1
fi
printf '%s\n' "$fingerprint" > "$scratch/signing-identity"
mv "$scratch/signing-identity" "$profile"
printf 'Saved QingFiles development identity %s\n' "$fingerprint"

#!/bin/sh
# Regenerates src/testkit/tls_certs_tests.blood: a throwaway Ed25519 test CA and a leaf certificate
# for mx.example.test, used only by the fake STARTTLS server in tests. Needs OpenSSL 3.4+.
# The key is test-only and protects nothing.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
out="$here/src/testkit/tls_certs_tests.blood"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"

from=20261201000000Z
until=20461201000000Z
openssl genpkey -algorithm ed25519 -out root.key
openssl req -x509 -key root.key -out root.pem -subj "/CN=email-verifier test root" \
  -not_before "$from" -not_after "$until" \
  -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign" \
  -addext "subjectKeyIdentifier=hash"
openssl genpkey -algorithm ed25519 -out leaf.key
openssl req -new -key leaf.key -subj "/CN=mx.example.test" -out leaf.csr
cat > leaf.ext <<'EOF'
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature
extendedKeyUsage=serverAuth
subjectAltName=DNS:mx.example.test
authorityKeyIdentifier=keyid
EOF
openssl x509 -req -in leaf.csr -CA root.pem -CAkey root.key -CAcreateserial -out leaf.pem \
  -not_before "$from" -not_after "$until" -extfile leaf.ext

hex_der() { openssl x509 -in "$1" -outform DER | od -An -v -tx1 | tr -d ' \n'; }
# The last 32 bytes of an Ed25519 PKCS#8 key are the raw private key.
key_hex=$(openssl pkey -in leaf.key -outform DER | tail -c 32 | od -An -v -tx1 | tr -d ' \n')

cat > "$out" <<EOF
/// Test-only TLS material for the fake STARTTLS server, made by tools/gen_test_certs.sh:
/// an Ed25519 CA and a leaf for mx.example.test, valid from 2026-12-01 to 2046-12-01.
/// The key protects nothing; don't trust this CA anywhere else.
namespace email_verifier.testkit

/// The test CA certificate, DER as hex.
pub const TEST_ROOT_DER: str = "$(hex_der root.pem)"
/// The mx.example.test leaf certificate, DER as hex.
pub const TEST_LEAF_DER: str = "$(hex_der leaf.pem)"
/// The leaf's raw Ed25519 private key, as hex.
pub const TEST_LEAF_KEY: str = "$key_hex"
/// The name on the leaf certificate.
pub const TEST_TLS_HOST: str = "mx.example.test"
EOF
echo "wrote $out"

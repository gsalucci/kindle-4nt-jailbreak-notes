#!/bin/bash
# Sign a Kindle Kindlet (.azw2 / JAR) so fw 2.x-4.x accepts it.
#
# THE RULE: jarsigner MUST be JDK 8.
# JDK >= 9 emits PKCS#7 with signed attributes (contentType/signingTime/
# CMSAlgorithmProtection); the fw4 Kindlet verifier only understands bare
# PKCS#7 -> "This item is not signed by an authorized developer".
#
# Success check: META-INF/*.RSA is ~1338-1370 bytes and
#   openssl asn1parse -inform DER -in sig.p7 | grep -c contentType   -> 0
set -euo pipefail

JAR=${1:?usage: sign-kindlet.sh <file.azw2> [keystore] [alias ...]}
KS=${2:-$HOME/Sources/kindle-jb/artifacts/developer.keystore}
shift 2 2>/dev/null || true
ALIASES=${*:-dntest ditest dktest}

docker run --rm \
  -v "$(cd "$(dirname "$JAR")" && pwd)":/w -w /w \
  -v "$(cd "$(dirname "$KS")" && pwd)":/ksdir:ro \
  -e ALIASES="$ALIASES" \
  eclipse-temurin:8-jdk bash -c '
    set -e
    f="$(basename "'"$(basename "$JAR")"'")"
    ks="/ksdir/$(basename "'"$(basename "$KS")"'")"
    jarsigner -help >/dev/null 2>&1   # sanity
    zip -q -d "$f" "META-INF/*.SF" "META-INF/*.RSA" "META-INF/*.DSA" 2>/dev/null || true
    for a in $ALIASES; do
      jarsigner -keystore "$ks" -storetype JKS -storepass password -keypass password \
                -digestalg SHA-256 -sigalg SHA256withRSA -sigfile ${a^^} "$f" "$a"
    done
    unzip -p "$f" META-INF/${ALIASES%% *}.SF 2>/dev/null | head -3 || true
    for s in $(unzip -Z1 "$f" | grep "\.RSA$"); do
      unzip -p "$f" "$s" > /tmp/s.p7
      echo "$s: $(wc -c < /tmp/s.p7) bytes, signed-attrs=$(openssl asn1parse -inform DER -in /tmp/s.p7 | grep -c contentType || true)"
    done
  '

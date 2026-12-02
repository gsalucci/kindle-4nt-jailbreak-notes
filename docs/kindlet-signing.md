# Kindle 4 (fw 4.x) app signing — why re-signed Kindlets fail, and how to do it right

This is the part that is missing from every guide I found. It cost hours of chasing the wrong
things (certificates, digests, keystore paths), so here is the whole picture, verified on a
**Kindle 4 NT `D01100`, firmware 4.1.4** (Java "Kindlet" Active Content).

---

## TL;DR

| Rule | Detail |
|---|---|
| Signer must be **JDK 8** | JDK ≥ 9 `jarsigner` emits PKCS#7 **with signed attributes** (`contentType`, `signingTime`, `CMSAlgorithmProtection`, `messageDigest`). The fw‑4.x verifier only understands **bare PKCS#7** (signature computed directly over the `.SF`). |
| Digests must be **SHA‑256** | `-digestalg SHA-256`. SHA‑1 JAR digests are rejected outright by this firmware's Java. |
| Cert must be **in the store** | `/var/local/java/keystore/developer.keystore`, JKS. Read **at boot**. |
| Cert should be `sha256WithRSA` | SHA‑1-signed certificates also fail. RSA‑2048 is fine (Amazon's own 2025 certs are RSA‑2048). |
| Keep the store **immutable** | `chattr +i`, otherwise the framework reverts your copy. |

Symptom of a violation is always the same, unhelpful message:
**"This item is not signed by an authorized developer."**

---

## How to tell a good signature from a bad one (offline, no device needed)

```bash
unzip -p app.azw2 META-INF/<SIG>.RSA > sig.p7
wc -c < sig.p7                                   # GOOD: ~1338-1370 B   BAD (JDK>=9): ~1500-1530 B
openssl asn1parse -inform DER -in sig.p7 | grep -c contentType   # GOOD: 0   BAD: 1+
unzip -p app.azw2 META-INF/<SIG>.SF | head -5    # expect SHA-256-Digest-Manifest
```

Reference (an official NiLuJe KUAL build): `.RSA` = **1370 B**, `contentType` count **0**,
`.SF` = 5195 B, `Created-By: 1.8.0_442 (Temurin)`.

---

## Working recipe

```bash
# one-time: a JDK 8 signer (any vendor works; Temurin 8 tested)
docker run --rm -v "$PWD":/w -w /w -v /path/to/developer.keystore:/ks.jks:ro eclipse-temurin:8-jdk bash -c '
  cp app.azw2 work.jar
  # drop existing signatures, but keep the app content and MANIFEST untouched
  zip -q -d work.jar "META-INF/*.SF" "META-INF/*.RSA" "META-INF/*.DSA" || true

  jarsigner -keystore /ks.jks -storetype JKS -storepass password -keypass password \
            -digestalg SHA-256 -sigalg SHA256withRSA -sigfile DNTEST work.jar dntest
  # repeat for whatever other aliases you want to present (ditest, dktest, or your own CA)
  mv work.jar app.azw2
'
```

A convenience wrapper lives at [`../scripts/sign-kindlet.sh`](../scripts/sign-kindlet.sh).

Do **not** rebuild the `MANIFEST.MF`. If the app content is unchanged, its digests are already
correct; `jarsigner` only rewrites it if you ask it to re-manifest. If you must, verify that the
manifest still lists every entry (`grep -c '^Name:'`) and keeps required attributes
(`Main-Class`, `Kindlet-Id`, `Kindlet-Permissions`, …).

---

## Where trust actually comes from

```
/var/local/java/keystore/developer.keystore     JKS, read at boot, chattr +i advised
    -> aliases: ditest, dktest, dntest  (PrivateKeyEntry, RSA-2048, sha256WithRSA, valid 2000-2099)

/var/local/java/keystore/{application.keystore, developer-application.keystore}
    -> derived by the framework, not user-managed; leave alone

/etc/uks/pubdevkey01.pem
    -> UPDATE-package (.bin) keys only — irrelevant for Kindlets
```

Only the **certificates** need to be trusted; having the matching private keys is a bonus
(it is what lets us sign at all). Official 2014-era certs expired **2025‑04‑17**; the 2025
`DevCerts` package replaces the store wholesale, which is why anything signed with a 2014 key
stops working on a device whose clock has moved past that date.

---

## Trusting a personal CA

**Verdict: does not work on fw 4.1.4** — kept here so nobody repeats it.

The steps below were executed exactly (RSA‑2048, `sha256WithRSA`, long validity, merged with the
2025 store, `chattr +i`, reboot, jar signed with bare PKCS#7 from JDK 8). The Kindlet still refuses
to launch. Two extra facts found along the way:

* `/var/local/java/keystore/developer-application.keystore` is a **JCEKS** holding one *sealed
  object per app id* (`kual`, …). The framework pins the signer of an app when it first accepts it.
  Deleting those entries and relaunching (to force re-registration) does **not** make a new cert
  acceptable.
* Therefore the trust decision is effectively "signed by the certs Amazon shipped"; sign with
  `dntest`/`ditest`/`dktest` (private keys are inside the shipped keystore) and treat a personal
  CA as unsupported without patching the framework.

Original experiment, for the record:

```bash
# 1. generate: RSA-2048, SHA-256 self-signature, long validity
keytool -genkeypair -keystore developer.keystore -storetype JKS \
        -storepass password -keypass password -alias mozedev \
        -keyalg RSA -keysize 2048 -sigalg SHA256withRSA -validity 36500 \
        -dname "CN=my-device-signer, OU=kindle, O=home, C=IT"

# 2. install (rootfs is read-only until remounted)
mount -o remount,rw /
KSD=/var/local/java/keystore
chattr -i $KSD/developer.keystore
cp developer.keystore $KSD/developer.keystore
chmod 644 $KSD/developer.keystore
chattr +i $KSD/developer.keystore
sync          # then reboot: the store is read at boot

# 3. sign with that alias (JDK 8!), see recipe above
```

Keep a copy of the previous store (`keystore.stock`) and a stock-signed launcher somewhere —
a bad store with no reboot-safe shell is how you lose KUAL access.

---

## Things that do **not** matter (all disproved here)

* which specific Amazon alias you use (`dntest` vs `ditest` vs `dktest`) — single-signer jars work
* signature file naming (`DNTEST.RSA` vs `MOZEDEV.RSA`) — the verifier reads all blocks
* keystore entry type (trustedCertEntry vs PrivateKeyEntry) — trust is by certificate
* `/etc/uks` — update packages, not Kindlets
* `appreg.db` — content registry (documents), not signature trust
* jar entry order / timestamps / `Created-By` version string — a jar differing from stock only by
  those still validated once PKCS#7 was bare

## Ordered checklist when a Kindlet won't launch

1. `.RSA` size and `contentType` count (JDK 8 vs JDK ≥ 9) ← this is the cause ~90 % of the time
2. `.SF` says `SHA-256-Digest-Manifest`
3. signer cert present in `/var/local/java/keystore/developer.keystore`
4. cert validity at the **device's** clock, not yours (Kindle 4 has no NTP unless WiFi is up)
5. rebooted after changing the store
6. `chattr +i` set (otherwise it silently reverts)

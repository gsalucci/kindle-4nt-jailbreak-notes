# Kindle 4 NT (D01100) — jailbreak, root shell, KOReader, and self-signed Kindlets

Field notes from taking a 2011 **Kindle 4 Non-Touch** (model `D01100`, firmware `4.1.4`,
kernel `2.6.31-rt11-lab126`, armv7l, 256 MB RAM, 2 GB flash, no touch, **no audio hardware**)
from "manufacturer firmware" to:

* jailbroken with the dev keystore installed
* **root shell over WiFi** (dropbear 2024.86, cross-compiled static, survives reboot)
* **KUAL** launcher running an `.azw2` **signed with a personal CA**
* **KOReader** for EPUB/PDF (the stock reader can't open EPUB)
* books transferred over SSH

Everything here was verified on real hardware. Where the popular guides are stale or wrong,
that is called out explicitly — several of them cost me hours.

> **Scope**: your own device. Jailbreaking a Kindle you own is legal in most jurisdictions;
> redistributing Amazon's keys or firmware is not. No Amazon private keys are published here.

---

## 0. Identify the device first

```bash
lsusb | grep -i 1949           # Lab126 / Amazon
lsblk -o NAME,SIZE,FSTYPE,LABEL,MODEL
```

Kindle 4 NT shows up as USB mass storage, `1.4G`, `LABEL=Kindle`, vendor `Kindle`,
model `Internal Storage`. Serial prefixes for the K4 family: `B00E`, `B023`, `9023`.

| Field | Value on this device |
|---|---|
| Model | `D01100` (K4 NT, 4th gen, 2011) |
| Firmware | `001-H303_yoshi-354363` = **4.1.4** (last ever released for K4) |
| Kernel | `2.6.31-rt11-lab126` |
| Rootfs | `/dev/root` ext3 **read-only** |
| Writable | `/var/local` (ext3, 31 MB) and `/mnt/us` (userstore, `fuse.fsp`) |
| Yet another gotcha | root's `HOME` is **`/tmp/root`**, not `/mnt/us` |

```bash
udisksctl mount -b /dev/sda1   # no sudo needed
```

---

## 1. Jailbreak (K4 NT = the *legacy* diags path)

K4 does **not** use LanguageBreak / WinterBreak / SpringBreak / Sanctuary, and there is no
`update_*.bin` jailbreak for it. It needs the diags-mode installer.

1. Download NiLuJe's `kindle-k4-jailbreak-1.8.N.zip`
   (MobileRead thread `showthread.php?t=191158`, attachment `attachmentid=141180`).
2. Copy to the **root of the userstore**: `data.tar.gz`, `ENABLE_DIAGS`, `diagnostic_logs/`.
   `sync`, unmount.
3. On the device: `MENU` → `Settings` → `MENU` → `Restart`. It boots into **Diagnostics**.
4. Diags is a plain text menu; 5-way up/down moves, center selects:
   `D) Exit, Reboot or Disable Diags` → `R) Reboot System` → `Q) To continue` →
   press **left** on the 5-way (`FW Left`).
5. ~20 s, splash, reboot. Success marker: a library item **`You are Jailbroken`**.

Docs: <https://kindlemodding.org/jailbreaking/Legacy/K4-Jailbreak/>

Payload is trivial (`/var/local/payload/{jailbreak.keystore,jailbreak.pem}`); it installs a
developer key into `/etc/uks`. Uninstaller: `Update_jailbreak_1.8.N_uninstall.bin`.

---

## 2. KUAL + the 2025 dev certs

The classic trap: the jailbreak ships **2014** dev certs, whose certificates **expired
2025‑04‑17**. Any launcher signed with them fails with
*"This item is not signed by an authorised developer"* once the device clock passes that date.

Install the official **DevCerts 2025** package, then the matching KUAL build:

* `Update_mkk-20250419-k4-ALL_keystore-install.bin` → copy to the userstore root →
  `MENU` → `Settings` → `MENU` → `Update Your Kindle`
* `KUAL-KDK-1.0.azw2` (from `KUAL-v2.7.37-gfcb45b5-20250419.tar.xz`) → `documents/`

The keystore lands at `/var/local/java/keystore/developer.keystore` (stock 2025 set: three
`PrivateKeyEntry` aliases `ditest`, `dktest`, `dntest`, JKS, ~6.6 KB). It is read **at boot**,
so reboot after changing it. Make it immutable or the framework can revert it:

```bash
chattr +i /var/local/java/keystore/developer.keystore
```

Gotchas:
* K4 needs the **KDK‑1.0 azw2**. PEKI / KUALBooklet / `KUAL.sh`+`KUAL.jar` are fw‑5+ only.
* KUAL menu items are JSON extensions under `/mnt/us/extensions/<id>/`; they run **as root**.
  That is the cheapest way to run privileged code without touch input.
* If KUAL dies: put the stock `.azw2` back, and check `/mnt/us/developer/KUAL/work/`.

---

## 3. Root shell over WiFi

Two options. The old USBNetwork package works but its `start-stop-daemon -q` hides every
failure, and its **host keys must sit next to the binary** or dropbear exits with
`No hostkeys available`. If you want something modern, cross-compile it yourself — it is a
15-minute build and it supports ED25519, curve25519, chacha20 and aes‑gcm, so stock OpenSSH
clients connect with **no legacy flags**.

```bash
# build (musl cross toolchain, must NOT be static-pie: 2.6.31 accepts the socket
# but never sends an SSH banner with a PIE binary)
docker build -t kindle-xbuild - <<'EOF'
FROM debian:12
RUN apt-get update -qq && apt-get install -y -qq build-essential wget xz-utils ca-certificates
RUN wget -q https://musl.cc/arm-linux-musleabihf-cross.tgz -O /tmp/m.tgz && tar xzf /tmp/m.tgz -C /opt
ENV PATH=/opt/arm-linux-musleabihf-cross/bin:$PATH
EOF
docker run --rm -v "$PWD":/build -w /build kindle-xbuild bash -c '
  wget -q -O db.tgz https://github.com/mkj/dropbear/archive/refs/tags/DROPBEAR_2024.86.tar.gz
  mkdir -p src && tar xzf db.tgz -C src --strip-components=1 && cd src
  ./configure --host=arm-linux-musleabihf --disable-zlib --disable-lastlog --disable-utmp \
              --disable-utmpx --disable-wtmp --disable-wtmpx --enable-static \
              CC=arm-linux-musleabihf-gcc \
              CFLAGS="-O2 -Os -static -fno-pie -no-pie" LDFLAGS="-static -no-pie"
  make PROGRAMS="dropbear dropbearkey dbclient scp" -j4'
```

Deploy to `/var/local/moze/{bin,etc}`, generate an ED25519 host key with `dropbearkey -t ed25519`,
and remember three things that break it:

1. **`HOME` for root is `/tmp/root`** → `authorized_keys` must be
   `/tmp/root/.ssh/authorized_keys` (copy it there at boot; userstore is not ready early).
2. **iptables `INPUT` policy is DROP** with only `:22` allowed:
   `iptables -I INPUT 1 -p tcp --dport 22 -j ACCEPT`.
3. Kindle sleeps aggressively and drops WiFi; wake it with a keypress.

Boot hook (`/etc/init.d/mozesshd` + `rc5.d/S98mozesshd`) waits for `wlan0` to have an address,
then starts the daemon. Verified: SSH reachable ~57 s after a reboot.

Boot the read-only rootfs writable before writing to `/etc`:

```bash
mount -o remount,rw /
```

---

## 4. Reader + books

The stock 4.x reader does not open EPUB. **KOReader** does (EPUB, PDF, CBZ, DJVU), and the
pre‑K5 build is still maintained:

```bash
curl -LO https://github.com/koreader/koreader/releases/download/v2026.07.1/koreader-kindle-legacy-v2026.07.1.zip
unzip koreader-kindle-legacy-*.zip -d /run/media/$USER/Kindle/    # -> koreader/ + extensions/koreader/
```

Copy books straight over SSH (`scp` works once `scp` exists on the device — ship
`dropbearmulti`'s `scp`, or use `tar cf - books | ssh root@kindle 'tar xf - -C /mnt/us/documents'`).

*Audio*: K4 NT has **no speaker, no jack, no Bluetooth** — audiobooks are impossible on this
model, no matter what is installed. Don't waste time on it.

---

## 5. Signing your own Kindlets (the useful part)

See **[docs/kindlet-signing.md](docs/kindlet-signing.md)** — the short version:

> **The fw‑4.x Kindlet verifier only accepts bare PKCS#7. Any JDK ≥ 9 `jarsigner` adds signed
> attributes (`contentType`, `signingTime`, `CMSAlgorithmProtection`) and the device then says
> *"not signed by an authorized developer"*, no matter how correct your keys and digests are.
> Sign with a JDK 8 `jarsigner`.**

Success signature block is ~1370 B with **zero** `contentType` nodes; JDK ≥9 gives ~1525 B with
them. That single difference is invisible in every guide I found.

Because the 2025 dev keystore contains the **private keys** for `ditest/dktest/dntest`, you can
sign Kindlets yourself without any Amazon secret — that is the working, verified path.

**A personal CA is not possible on fw 4.1.4** (tested): adding your own RSA‑2048
`sha256WithRSA` cert to the store, `chattr +i`, rebooting, and signing with bare PKCS#7 still
fails. The device additionally **pins the signer per app** in a JCEKS file
(`/var/local/java/keystore/developer-application.keystore`, one sealed entry per app id);
deleting those pins and relaunching does not change the outcome. Verification therefore reduces
to "signed by the certs Amazon shipped" — use those keys.

Working helper: [`scripts/sign-kindlet.sh`](scripts/sign-kindlet.sh).

---

## 6. Docs index

| Doc | Contents |
|---|---|
| [docs/deviations-from-official-guides.md](docs/deviations-from-official-guides.md) | every place the official K4 guides are wrong/incomplete: diags quirks, 2025 certs, MRPI/K4, our failed hand-built `.bin` updates, busybox 1.7.2 gaps, filesystem traps |
| [docs/ssh.md](docs/ssh.md) | root shell end to end: USBNetwork failure modes, cross-compiled dropbear 2024.86, the `static-pie` no-banner bug, `HOME=/tmp/root`, iptables `:22`, boot hook, `scp`/`sftp`, WiFi/sleep caveats |
| [docs/kindlet-signing.md](docs/kindlet-signing.md) | fw‑4 Kindlet verification: JDK‑8-only bare PKCS#7, SHA‑256 digests, success checks, trust-store map, per-app signer pinning, personal-CA verdict |
| [docs/ecosystem-2026.md](docs/ecosystem-2026.md) | launchers / alternative OS / readers that actually exist for this hardware in 2026, ranked |
| [scripts/sign-kindlet.sh](scripts/sign-kindlet.sh) | JDK‑8 signing wrapper with self-check |

---

## 7. Gotchas that cost the most time

| Symptom | Cause |
|---|---|
| `not signed by a developer` | signer cert not in the *current* keystore (2014 certs expired 2025‑04‑17) |
| `not signed by an authorized developer` | JDK ≥9 PKCS#7 signed attributes, or SHA‑1 JAR digests |
| dropbear `No hostkeys available` | host keys must live next to the binary (`.../etc/dropbear_*_host_key`) |
| TCP accepted, **no SSH banner** | `static-pie` binary on kernel 2.6.31 → rebuild `-no-pie` |
| `telnetd: applet not found`, `chpasswd: applet not found`, `grep -E` unsupported | busybox **1.7.2** |
| 0-byte file after "writing" it | inlined a >8 KB base64 blob into a remote `sh -s`; busybox truncates the line |
| keystore changes vanish | framework restores it; `chattr -i` → copy → `chmod 644` → `chattr +i` |
| `Update Your Kindle` greys out | stray `*.bin` / `update.bin.tmp.partial` on the userstore |
| reboot loop after poking `/etc/init.d` | remove the hook via diags/USB; keep a stock KUAL copy |

---

## 8. Sources

* kindlemodding wiki — K4 jailbreak, KUAL, hotfix: <https://kindlemodding.org/jailbreaking/Legacy/K4-Jailbreak/>
* MobileRead — K4 jailbreak thread: `mobileread.com/forums/showthread.php?t=191158`
* MobileRead wiki — `Kindle4NTHacking`, `Kindlet_Developer_HowTo`, `USBNetwork`
* NiLuJe — MKK / DevCerts (2025) and `kindle-usbnetwork` sources
* KOReader releases: <https://github.com/koreader/koreader/releases>
* kual-dx-fix (keystore immutability trick): <https://github.com/9retirement6irk/kual-dx-fix>

Licensed CC BY‑4.0 for the text. Commands are provided as-is; a wrong rootfs write on a Kindle
can brick it, and diags/USB recovery is your only net.

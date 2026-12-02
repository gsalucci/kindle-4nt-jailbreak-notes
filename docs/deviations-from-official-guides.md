# Deviations from the official guides (and why)

Every item below is something the official docs either omit, get wrong for the K4 NT, or that
silently fails. Ordered by how much time it cost.

---

## 1. Jailbreak: K4 NT needs the diags route, and it is not "one zip and restart"

Official page: <https://kindlemodding.org/jailbreaking/Legacy/K4-Jailbreak/>

Deviations / clarifications:

* The installer is **NiLuJe `kindle-k4-jailbreak-1.8.N`** (MobileRead `t=191158`, attachment
  `141180`). Files to copy: `data.tar.gz`, `ENABLE_DIAGS`, `diagnostic_logs/` — the last one looks
  pointless (0-byte `device_info.xml`) but the diags export expects it.
* The diags menu is **text only**. The letters are labels, not keys: up/down moves, center selects.
  The final prompt says "use **FW Left**" — that means press the *left edge* of the 5-way. Pressing
  center there does nothing, which reads like a hang.
* Firmware is **4.1.4 max** for this model; there is no newer firmware, so the "hotfix" (which
  exists to survive OTA updates) is unnecessary. Guides still tell you to install it.
* A stale `DONT_HALT_ON_REPAIR` in the userstore root is an Amazon fsck-halt suppressor, not a
  jailbreak artifact. Harmless.
* The jailbreak only installs a developer key — it does not give you a shell, KUAL, or ads removal.
  People expect otherwise.

---

## 2. KUAL: the official page omits the 2025 dev certs, which is the whole problem

Official page: <https://kindlemodding.org/jailbreaking/Legacy/post-jailbreak/installing-kual-mrpi/>

What it does not say:

* The jailbreak ships **2014** dev certs. Those certificates **expired 2025‑04‑17**. On a device
  whose clock is past that date, everything signed with them fails with
  *"This item is not signed by an authorized developer"*. You must install
  `Update_mkk-20250419-k4-ALL_keystore-install.bin` (DevCerts 2025) **first**.
* K4 needs the **KDK‑1.0** `.azw2`. PEKI is written for "K5 and newer"; its `KUALBooklet.jar` route
  cannot work on a device without the Booklet mechanism.
* The Keystore is read **at boot** — no reboot, no effect.
* Make it immutable, or the framework can revert your copy:

  ```bash
  chattr +i /var/local/java/keystore/developer.keystore
  ```

* MRPI is **pointless on a K4**: the legacy `kual-mrinstaller` archive ships per-device bins for
  **K3/K5/PW2 only** (verified by listing it). Install `.bin` packages by copying to the userstore
  root and `Settings → Update Your Kindle`.
* MKK (Mobile Kindlet Kit) is *not* needed for KUAL. It installs the same keystore the jailbreak
  already installed; signing needs no extra jars.

---

## 3. "Just re-sign it with jarsigner" — false, and the real rule is bizarre

See [`kindlet-signing.md`](kindlet-signing.md). One line: **JDK ≥ 9 `jarsigner` adds PKCS#7 signed
attributes that the fw‑4 Kindlet verifier does not understand.** Use JDK 8, `-digestalg SHA-256
-sigalg SHA256withRSA`. Detection: `.RSA` ≈ 1370 B with **0** `contentType` nodes.

Additional undocumented behaviour: `/var/local/java/keystore/developer-application.keystore` is a
**JCEKS with one sealed entry per app id** (`kual`, …) — the signer gets pinned when an app is first
accepted. Replacing a launcher with a jar signed by a *different* cert fails silently even if that
cert is in the trust store. Deleting the pins and relaunching does not change that; the device still
only accepts the certs Amazon shipped.

---

## 4. `update_*.bin` packages: mine were accepted, then discarded

Attempted: build a signed `ota2` package with `kindletool` (`create ota2 -d k4`), sign with the
update key the jailbreak installs (`/etc/uks/pubdevkey01.pem`, matching RSA‑1024 private key is in
the jailbreak zip), containing an `install-legacy.sh` + payload.

Observed:

* `Settings → Update Your Kindle` shows progress and reboots — "accepted"
* the `.bin` is deleted from the userstore like a successful update
* **nothing was installed** (`/var/local/moze` never appeared, no logs), repeatedly

Meanwhile NiLuJe's own DevCerts `.bin` (same envelope, same key) installs fine. So the acceptance
checkbox is not the whole story; something in the hand-built package (filelist/metadata/`gandalf`
verification scaffolding) fails later. Rootfs is `ro`, `/var/local` is writable, so it is not a
permission issue at the destination.

Let me repeat **what did not work**: signing the update with the trusted key is not sufficient for a
hand-rolled `kindletool` package to be executed. Do not plan a bootstrap around it; use the
userstore + KUAL (which runs extensions as root) instead.

---

## 5. Shell reality: busybox 1.7.2

The stock userland is **busybox 1.7.2** (2019 build). Missing or different:

| You expect | Reality |
|---|---|
| `grep -E` | invalid option (only `-e`, or use `grep` twice) |
| `chpasswd` | applet missing → edit `/etc/shadow` with `awk` and a precomputed hash |
| `udhcpc` | applet missing → use the stock stack, don't script DHCP |
| `telnetd` | applet missing → telnet fallback is impossible |
| `od`, `strings`, `hexdump` | missing → pipe to the host for inspection |
| `base64` | present, **but** see below |

And the one that bit hardest: **do not inline a large base64 blob into a remote `sh -s`.** busybox
`sh` truncates the very long line, `base64 -d` then yields an empty file — silently. That is how a
trust store became **0 bytes**, which looks like a bricked launcher. Move binaries with `scp`,
`tar` over ssh, or `wget`; verify with `md5sum` on both ends.

---

## 6. Filesystem/framework gotchas

* `/` is ext3 **read-only**; `mount -o remount,rw /` before touching `/etc` or `/usr/bin`.
* `/var/local` (mmcblk0p3, 31 MB) is the only persistent writable ext3. `/mnt/us` is `fuse.fsp`,
  so deleted-but-open files linger as `.fuse_hidden*` until a reboot.
* `framework restart` on a K4 is effectively a **reboot** — surprising when you are mid-script (and
  it kills your SSH session).
* The Kindle sleeps and drops WiFi; SSH appears "broken" until you press a key.
* No audio hardware at all (no speaker, jack, BT): audiobooks/TTS are impossible on this model.
* KOReader: take the **`koreader-kindle-legacy`** release (pre‑K5 target). The modern
  `koreader-kindle` build targets fw 5+. Stock 4.x reader cannot open EPUB.
* Book transfer that always works, no `scp` needed:
  `tar cf - . | ssh root@kindle 'tar xf - -C /mnt/us/documents/Books'`

---

## 7. What the official guides get right (so you keep it)

* The diags jailbreak itself, its file list and the `D→R→Q→left` sequence
* `KUAL-KDK-1.0.azw2` for K4, in `documents/`
* the 2025 DevCerts package name and the `Update Your Kindle` install method
* "the jailbreak only opens the door" — it really does nothing else

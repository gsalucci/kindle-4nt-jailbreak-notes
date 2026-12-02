# What actually exists for a K4 NT in 2026 (and what doesn't)

Short version: the old-Kindle ecosystem is **frozen but not dead**. For a non-touch K4
(fw 4.1.4, kernel 2.6.31, 256 MB RAM, ~31 MB writable rootfs), the working stack is
**KUAL KDK‑1.0 + DevCerts‑20250419 + KOReader (kindle-legacy)**. Almost everything marketed as
"modern Kindle homebrew" is fw 5+ only.

## Launchers

| Option | K4 fw 4.x? | Notes |
|---|---|---|
| **KUAL `KUAL-KDK-1.0.azw2`** | **yes** | v2.7.37 (2025‑04‑19) rebuilt against DevCerts 2025. Drop the azw2 in `documents/`. Extensions in `/mnt/us/extensions/<id>/` run **as root**. The only sane launcher for this device. |
| PEKI (Penguins' Epic KUAL Installer) | no | writes `KUALBooklet.jar` + appreg rows = Booklet mechanism, fw 5+. |
| kual-next | no | explicitly "firmware 5.16.3 or newer". |
| KPM / KUALA / kindle-dash | no | fw 5+ tooling. |
| Launchpad | partial | works, but only as a key-macro daemon; no menus, no status. Not a KUAL replacement. |

KUAL failure modes worth knowing: a stale `KUALBooklet.jar` (fw5 build) shadowing the azw2 causes
"Main class instantiation threw a RuntimeException"; a *signature* problem shows as
"not signed by an authorized developer" (see [`kindlet-signing.md`](kindlet-signing.md)).

## Alternative OS / environments

| Option | Viability on K4 |
|---|---|
| **Alpine chroot** (`schuhumi/alpine_kindle`) | designed for fw 5.x Kindles with more RAM; on 256 MB / 31 MB writable it is impractical, and it still needs KUAL to launch. |
| Debian/AnyLinux chroots | same constraints; historically K3-era projects, unmaintained. |
| KOLinux / custom kernels | not for K4 NT; no maintained images. |
| USB-Ethernet + your own tooling | what this repo does: dropbear static + KUAL extensions. Lowest risk, best payoff. |

## Readers / apps

| App | Runs on fw 4.x? | Install | Status |
|---|---|---|---|
| **KOReader (`kindle-legacy`)** | **yes** | unzip release → `/mnt/us/koreader` + `extensions/koreader` | maintained, releases ~monthly |
| Cool Reader / cr3 | sometimes | KUAL extension, old binaries | stale |
| FBReader | no (fw5+ builds) | — | stale |
| kPDF / Kindle PDF View | yes (native-era) | KUAL extension | abandoned |
| KindleTerm / kterm | fw5+ mostly | — | abandoned |
| Kindle Explorer | fw5+ | — | abandoned |

Audio: **none** — the K4 NT has no speaker, no 3.5 mm jack and no Bluetooth. Nothing to install.

## Practical recommendation

1. KUAL KDK‑1.0 + DevCerts 2025 → the only launcher worth having.
2. KOReader legacy → the only maintained reader.
3. Root SSH (own dropbear build, see [`ssh.md`](ssh.md)) → how you actually manage the device.
4. Write KUAL extensions in shell (they run as root) instead of dreaming about a modern OS.
5. Don't chase: PEKI, kual-next, KPM, Alpine/Debian chroots, audiobook players, custom kernels.

Sources: kindlemodding.org (jailbreak/KUAL pages), MobileRead "Kindle Developer's Corner",
KOReader releases, `KindleModding/PEKI`, `thiagokokada/kual-next`, `9retirement6irk/kual-dx-fix`.

# Root SSH on a Kindle 4 NT — everything that had to be fixed

Result: `ssh root@<kindle-ip>` from a **stock OpenSSH 10 client, no legacy flags**, key auth,
survives reboot. Kernel is `2.6.31-rt11-lab126`, glibc-era rootfs, armv7l.

There are two ways to get there. The packaged route is quick but brittle; the self-built route is
what I ended up keeping.

---

## Route A — USBNetwork package (quick, but silently broken)

`kindle-usbnetwork-0.57.N-k4`-style packages install `/mnt/us/usbnet/{bin,etc}` plus an
`/etc/init.d/usbnet` hook.

Problems encountered, all with **no error output**:

1. `usbnetwork` starts sshd through `start-stop-daemon -q`. Any failure is swallowed: the log says
   `starting sshd`, `netstat` shows nothing. Do not trust that message.
2. **Host keys must sit next to the binary.** `dropbearmulti` is compiled with default key paths
   under its own directory, so it dies with:

   ```
   Failed reading '/mnt/us/usbnet/etc/dropbear_dss_host_key', disabling RSA
   Premature exit: No hostkeys available
   ```

   The shipped `config` does not include them. Copy `dropbear_{rsa,dss}_host_key` into
   `/mnt/us/usbnet/etc/`, `chmod 644`, and sshd starts.
3. Its dropbear is **0.53.1** — it offers `ssh-dss` host keys and
   `diffie-hellman-group1/14-sha1` only. Modern OpenSSH refuses:

   ```
   Unable to negotiate ... no matching host key type found. Their offer: ssh-dss
   ```

   Workarounds are ugly: an old client (`openssh` ≤ 9.7 in a container, or PuTTY/plink), or delete
   the DSS host key so it offers RSA. This is why I built my own.

---

## Route B — cross-compile dropbear 2024.86 (what stayed)

```bash
docker build -t kindle-xbuild - <<'EOF'
FROM debian:12
RUN apt-get update -qq && apt-get install -y -qq build-essential wget xz-utils ca-certificates
RUN wget -q https://musl.cc/arm-linux-musleabihf-cross.tgz -O /tmp/m.tgz && tar xzf /tmp/m.tgz -C /opt
ENV PATH=/opt/arm-linux-musleabihf-cross/bin:$PATH
EOF
```

```bash
docker run --rm -v "$PWD":/build -w /build kindle-xbuild bash -c '
  wget -q -O db.tgz https://github.com/mkj/dropbear/archive/refs/tags/DROPBEAR_2024.86.tar.gz
  mkdir -p src && tar xzf db.tgz -C src --strip-components=1 && cd src
  ./configure --host=arm-linux-musleabihf --disable-zlib \
      --disable-lastlog --disable-utmp --disable-utmpx --disable-wtmp --disable-wtmpx \
      --enable-static CC=arm-linux-musleabihf-gcc \
      CFLAGS="-O2 -Os -static -fno-pie -no-pie" LDFLAGS="-static -no-pie"
  make PROGRAMS="dropbear dropbearkey dbclient scp" -j4'
```

### Fix 1 — never build `static-pie`

With the default PIE linking the binary **opens the TCP listener but never sends an SSH banner**:
`nc` connects, `ssh` hangs, no log line, no error. `bind()` works, so `netstat` looks healthy.
Rebuild with `-fno-pie -no-pie`; it must report:

```
ELF 32-bit LSB executable, ARM, EABI5 ... statically linked
```

(not `pie executable ... static-pie linked`).

### Fix 2 — root's `HOME` is not `/mnt/us`

On this firmware `/etc/passwd` has:

```
root:x:0:0:root:/tmp/root:/bin/sh
```

So dropbear looks for `/tmp/root/.ssh/authorized_keys`. `/tmp` is volatile → copy the keys there
at boot (the boot hook does it). Symptom if you get this wrong: password auth works, key auth is
silently refused (`Permission denied (publickey,password)`).

### Fix 3 — iptables only allows `:22`

```
Chain INPUT (policy DROP)
ACCEPT tcp -- 0.0.0.0/0 0.0.0.0/0 tcp dpt:22
```

A test server on `:2222`/`:2223` is unreachable from the LAN even though it is listening. Insert a
rule (and re-add it at boot — the list is not persisted):

```bash
/usr/sbin/iptables -I INPUT 1 -p tcp --dport 22 -j ACCEPT
```

### Fix 4 — host keys, 2048-bit RSA + ED25519

The 2010-era keys (1024-bit RSA / DSS) work but keep clients on legacy paths. Generate fresh ones
on-device:

```bash
/var/local/moze/bin/dropbearkey -t ed25519 -f /var/local/moze/etc/dropbear_ed25519_host_key
/var/local/moze/bin/dropbearkey -t rsa -s 2048 -f /var/local/moze/etc/dropbear_rsa2_host_key
```

### Fix 5 — the daemon must wait for `wlan0`

rc5 runs before WiFi has a DHCP lease. The hook polls for an address (up to ~2 min) **in the
background**, then starts sshd. `wlan0` observed with a lease ~20–40 s after boot.

### Fix 6 — `scp` needs a remote `scp`

Modern clients use the SFTP subsystem, but `scp -O` (legacy protocol) runs `scp -t` **on the
device**. There is no `scp` in the stock rootfs → `sh: scp: not found`. Ship dropbear's own:

```bash
ln -fs /var/local/moze/bin/scp /usr/bin/scp
```

(`sftp` works via `/usr/libexec/sftp-server` → dropbearmulti's `sftp-server`.)

### Fix 7 — the framework owns the screen; the daemon must not fight it

Do not try to launch ncurses tools without a pty; and do not expect the Kindle UI and SSH-side
`fbgrab`-style tools to cooperate. Keep the daemon headless.

---

## Final layout on the device

```
/var/local/moze/bin/{dropbear-new,dropbearkey-new,dbclient,scp,sftp-server}   # static, armv7
/var/local/moze/etc/dropbear_{ed25519,rsa2,dss,rsa}_host_key
/var/local/moze/sshd.log
/etc/init.d/mozesshd         # waits for wlan0, fixes iptables, refreshes /tmp/root/.ssh, starts sshd
/etc/rc5.d/S98mozesshd
```

`/` is ext3 **read-only**; `mount -o remount,rw /` before writing to `/etc`.

Verification after reboot:

```bash
printf '' | nc -w2 <kindle-ip> 22 | head -1     # SSH-2.0-dropbear_2024.86
ssh root@<kindle-ip> 'uname -a; uptime'
```

SSH reachable **57 s** after a reboot in the tested configuration.

---

## WiFi caveats that are not SSH's fault

* The K4 drops WiFi when it sleeps. Wake it (keypress) or prevent sleep with
  `lipc-set-prop com.lab126.powerd preventScreenSaver 1`.
* `wpa_supplicant` on this firmware is old (WPA2‑PSK only, no SAE/WPA3, no PMF). Mixed WPA2/WPA3
  APs usually still work, WPA3-only ones never will.
* Do **not** kill `wifid` to "fix" WiFi: it is the stock stack that gets the DHCP lease. Doing so
  is what broke WiFi in this project for a while.
* `udhcpc` is not in the stock busybox — do not script it.

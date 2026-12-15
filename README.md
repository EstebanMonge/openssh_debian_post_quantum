# Post-Quantum Ready OpenSSH Builds for Debian LTS & ELTS

Some **Debian distributions** — including both **Long Term Support (LTS)** and **Extended Long Term Support (ELTS)** releases — still rely on **older versions of OpenSSH**.  

Starting with **OpenSSH 10**, the foundation introduced an **explicit banner** that notifies users when the server daemon lacks **post-quantum cryptography (PQC)** protection. The message is the following:
```** WARNING: connection is not using a post-quantum key exchange algorithm.
** This session may be vulnerable to "store now, decrypt later" attacks.
** The server may need to be upgraded. See https://openssh.com/pq.html
```

This repository provides **custom OpenSSH builds for Debian** that:
- **Avoid** displaying the new PQC warning banner.  
- **Maintain compatibility** with **LTS and ELTS** Debian releases.  
- **Include post-quantum cryptography support**, bringing modern protection to your old neighborhood friend. 🛠️💻

---
## ⚠️ Disclaimer

This is a personal project, shared as it is in case it helps someone. It comes
with **no warranty and no support**: use it at your own risk, and test it on a
non-production machine first. You are responsible for your servers, including
keeping the packages you build up to date: apt does not update them, so rebuild
them when OpenSSH, OpenSSL or nginx publish security fixes. Issues and pull
requests are welcome, but there is no promise of a reply or a fix.

The long-term fix is to upgrade to a current Debian release, which includes
post-quantum key exchange for OpenSSH and OpenSSL.

---
## 💭 A Thought

Here I can only remember that old cartoon *Animaniacs* with the segment: **“Good Idea, Bad Idea.”**

- **Good idea:** Encourage users to adopt stronger cryptographic algorithms.  
- **Bad idea:** Encourage attackers to target weak servers.  

I believe this is **not the best approach**, because vendors usually **backport security patches** to the older supported versions.  
By simply patching servers “for sport” or just to **comply with a policy without proper feedback**, you may end up giving **attackers a clear signal** about which servers are potentially vulnerable. 🚨  

But I think that strategy worked… **this repository is a proof of that.**

---
## 🧩 Features
- Built for **legacy Debian environments** (LTS and ELTS).  
- **No PQC banner**, for a cleaner login experience.  
- **Full PQC protection** integrated where possible.  
- Same configuration and service management as upstream OpenSSH.

---

## ⚙️ Supported Debian Versions
- Debian 9 “Stretch” (ELTS)  
- Debian 10 “Buster” (ELTS)  
- Debian 11 “Bullseye” (LTS)  
- (Additional support may be added later.)

---

## 📦 Installation

Build the packages with `./script.sh` (set `SIGN_KEY='Name <mail>'` to sign them).

On Debian 9, 10 and 11 the script also builds an `openssl3` package (OpenSSL 3.5
LTS in `/usr/local`), and OpenSSH uses it instead of the old OpenSSL of those
releases. It does not replace Debian's `openssl`/`libssl` packages, but running
`openssl` in a shell will use the new `/usr/local/bin/openssl`.

The Debian version and architecture are detected automatically. When it finishes,
the script prints the exact `sudo apt install ...` command for your system. Run
it, and then:

```bash
# Point ssh.service to /usr/local/sbin/sshd (systemd drop-in).
# Keep your current session open while testing.
sudo ./patch_systemd.sh
# Undo: sudo ./patch_systemd.sh --revert
```

`patch_systemd.sh` also points the `Subsystem sftp` line of `/etc/ssh/sshd_config`
at the `/usr/local` `sftp-server`, if it uses Debian's default path. The file is
backed up first as `/etc/ssh/sshd_config.bak.<timestamp>.<random>`. `--revert`
changes only that line back, so your later edits are kept: run it **before**
removing the `openssh` package, or SFTP will stop working.

### nginx

OpenSSH is not the only service without post-quantum protection: HTTPS needs it
too, and it needs OpenSSL 3.5 inside nginx. `nginx.sh` builds the latest stable
nginx as an `nginx-pq` package, linked against the `openssl3` package. It offers
the post-quantum key exchange `X25519MLKEM768` to browsers, which current
Chrome, Firefox, Edge and Safari use; older clients fall back to the usual one.

Run `./script.sh` first, then `./nginx.sh` (it also installs `openssl3-dev`, the
OpenSSL headers: install that package only on build machines). Then, on a server
with Debian's nginx installed:

```bash
sudo apt install ./openssl3_*.deb ./nginx-pq_*.deb
# Point nginx.service to /usr/local/sbin/nginx (systemd drop-in)
sudo ./patch_nginx.sh
# Undo: sudo ./patch_nginx.sh --revert
```

`patch_nginx.sh` uses your existing configuration, sites and certificates. It
changes two things in `/etc/nginx/nginx.conf`, after backing it up:
- It turns off Debian's module files (`modules-enabled`): Debian's modules cannot
  be loaded by the new nginx, so the same features (geoip, image_filter, xslt,
  stream, mail) are built into it.
- It adds TLS 1.3 to `ssl_protocols`: post-quantum key exchange only exists in
  TLS 1.3, which Debian 9 and 10 leave out by default. If a site or certbot sets
  its own `ssl_protocols` without TLSv1.3, the script lists it: add it there.

Nothing is changed if the new nginx rejects the configuration, for example
because a site uses a module that `nginx-pq` does not include (on Debian 9 and 10:
auth-pam, dav-ext, echo, upstream-fair, subs-filter). If it does not start,
everything is switched back. nginx is restarted, so open connections are closed.

On Debian 9, Debian's own nginx does not know TLS 1.3: before `--revert`, remove
`TLSv1.3` from the `ssl_protocols` lines you added it to (`--revert` refuses to
run until then, and nothing is changed).

⚠️ With OpenSSL 3, TLS 1.0 and 1.1 no longer work: very old clients (such as
Android 4.3 or Internet Explorer 10) cannot connect anymore.

Check a server with:

```bash
/usr/local/bin/openssl s_client -connect example.org:443 </dev/null 2>&1 | grep -i 'group'
```

It should print `Negotiated TLS1.3 group: X25519MLKEM768`.

### Build for all versions on one machine

`./build_all.sh` builds all the packages (OpenSSH, OpenSSL and nginx) for
Debian 9, 10 and 11 on a newer Debian (such as 13), and leaves them in
`output/debian9`, `output/debian10` and `output/debian11`. It asks for your
`sudo` password once and needs no arguments.

Each version is built in a chroot, a plain directory with a minimal installation
of that Debian. They are created in `/srv/chroot/openssh-debian*` the first time
and reused later; delete them whenever you want. Packages are built for the
architecture of the build machine and are not signed.

### Notes

Upgrading the `openssh` package restarts `ssh` automatically if `patch_systemd.sh`
is in use. Established sessions are not closed.

`openssl3` can be built for amd64, arm64, i386 and armhf.

⚠️ apt does not update the packages built here: keep `/usr/local` up to date by
rebuilding with `script.sh` (for OpenSSL fixes, only the `openssl3` package needs
a rebuild) and `nginx.sh`.

Debian's own openssh and nginx packages are not put on hold: their upgrades do not
remove the systemd drop-ins, and restarting the services keeps using
`/usr/local`. If an upgrade asks about `sshd_config` or `nginx.conf`, keep your
version. Earlier versions of `patch_systemd.sh` held the openssh packages;
`--revert` releases them, or run
`sudo apt-mark unhold openssh-server openssh-client openssh-sftp-server`.

⚠️ **`/etc/hosts.allow` and `/etc/hosts.deny` stop working for SSH.** Debian
patches TCP wrappers support into its own `sshd`, but upstream OpenSSH removed it
in 6.7, so the `sshd` built here **silently ignores** both files. If you restrict
SSH access with them (including tools that write to `hosts.deny`, such as
DenyHosts), those restrictions are lost as soon as you run `patch_systemd.sh`.

Check for existing rules **before** switching:

```bash
grep -vE '^[[:space:]]*(#|$)' /etc/hosts.allow /etc/hosts.deny
```

Move any rule that applies to `sshd` (including `ALL`) to your firewall
(nftables/iptables) or to `/etc/ssh/sshd_config`, for example
`AllowUsers *@192.0.2.0/24`.

---
## 🍺 License

[Beerware](LICENSE), with a coffee: do whatever you want with these scripts. If we
meet some day and you think they were worth it, buy me a beer or a coffee. ☕

They come with no warranty: see the Disclaimer section above and [LICENSE](LICENSE).
OpenSSH, OpenSSL and nginx keep their own licenses.

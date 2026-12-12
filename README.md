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
# Point ssh.service to /usr/local/sbin/sshd (systemd drop-in) and freeze
# Debian's openssh packages. Keep your current session open while testing.
sudo ./patch_systemd.sh
# Undo: sudo ./patch_systemd.sh --revert
```

`patch_systemd.sh` also points the `Subsystem sftp` line of `/etc/ssh/sshd_config`
at the `/usr/local` `sftp-server`, if it uses Debian's default path. The file is
backed up first as `/etc/ssh/sshd_config.bak.<timestamp>.<random>`. `--revert`
changes only that line back, so your later edits are kept: run it **before**
removing the `openssh` package, or SFTP will stop working.

### Build for all versions on one machine

`./build_all.sh` builds the packages for Debian 9, 10 and 11 on a newer Debian
(such as 13), and leaves them in `output/debian9`, `output/debian10` and
`output/debian11`. It asks for your `sudo` password once and needs no arguments.

Each version is built in a chroot, a plain directory with a minimal installation
of that Debian. They are created in `/srv/chroot/openssh-debian*` the first time
and reused later; delete them whenever you want. Packages are built for the
architecture of the build machine and are not signed.

### Notes

Upgrading the `openssh` package restarts `ssh` automatically if `patch_systemd.sh`
is in use. Established sessions are not closed.

`openssl3` can be built for amd64, arm64, i386 and armhf.

⚠️ `patch_systemd.sh` puts Debian's openssh packages on hold: apt will no longer
install their security updates. Keep `/usr/local` up to date by rebuilding with
`script.sh` (for OpenSSL fixes, only the `openssl3` package needs a rebuild).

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

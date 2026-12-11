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

OpenSSH 10.2 needs OpenSSL >= 1.1.1. On Debian 9 (OpenSSL 1.1.0) the script also
builds an `openssl3` package (OpenSSL 3.5 LTS in `/usr/local`) that does not
replace Debian's `openssl`/`libssl` packages.

```bash
# Debian 9 (Stretch)
sudo apt install ./openssl3_${openssl_version}-1_amd64.deb ./openssh_${version}-1_amd64.deb
# Debian 10 (Buster) and Debian 11 (Bullseye)
sudo apt install ./openssh_${version}-1_amd64.deb

# Point ssh.service to /usr/local/sbin/sshd (systemd drop-in) and freeze
# Debian's openssh packages. Keep your current session open while testing.
sudo ./patch_systemd.sh
# Undo: sudo ./patch_systemd.sh --revert
```

⚠️ `patch_systemd.sh` puts Debian's openssh packages on hold: apt will no longer
install their security updates. Keep `/usr/local` up to date by rebuilding with
`script.sh` (for OpenSSL fixes, only the `openssl3` package needs a rebuild).

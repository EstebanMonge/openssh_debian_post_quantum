#!/bin/bash
# Point Debian's ssh.service at the OpenSSH installed in /usr/local using a
# systemd drop-in. Nothing owned by the openssh-server package is modified,
# so the change survives package upgrades.
#
#   ./patch_systemd.sh           apply
#   ./patch_systemd.sh --revert  go back to /usr/sbin/sshd
set -euo pipefail

dropin_dir=/etc/systemd/system/ssh.service.d
dropin=${dropin_dir}/usr-local-sshd.conf
sshd=/usr/local/sbin/sshd

if [[ $(id -u) -ne 0 ]]; then
	echo "You need administrator privileges or run this script as root" >&2
	exit 1
fi

# Debian openssh packages present on this system (held while patched).
held_pkgs=()
for p in openssh-server openssh-client openssh-sftp-server; do
	if dpkg-query -W -f='${Status}' "${p}" 2>/dev/null | grep -q 'install ok installed'; then
		held_pkgs+=("${p}")
	fi
done

if [[ ${1:-} == --revert ]]; then
	if (( ${#held_pkgs[@]} )); then
		apt-mark unhold "${held_pkgs[@]}"
	fi
	rm -f "${dropin}"
	rmdir --ignore-fail-on-non-empty "${dropin_dir}" 2>/dev/null || true
	systemctl daemon-reload
	systemctl restart ssh
	echo "Reverted: ssh.service uses /usr/sbin/sshd again"
	exit 0
fi

[[ -x ${sshd} ]] || { echo "${sshd} not found: install the package first" >&2; exit 1; }

# Privilege separation directory compiled into the /usr/local build.
mkdir -p /var/empty
chown root:root /var/empty
chmod 755 /var/empty

# Refuse to switch if the new sshd rejects the current config: a failed
# restart here can lock you out of a remote machine.
if ! "${sshd}" -t; then
	echo "${sshd} -t failed with /etc/ssh/sshd_config; not switching" >&2
	exit 1
fi

mkdir -p "${dropin_dir}"
# Quoted 'EOF': $SSHD_OPTS and $MAINPID must reach systemd literally.
# Empty assignments clear the values inherited from ssh.service.
cat > "${dropin}" << 'EOF'
[Service]
ExecStartPre=
ExecStartPre=/usr/local/sbin/sshd -t
ExecStart=
ExecStart=/usr/local/sbin/sshd -D $SSHD_OPTS
ExecReload=
ExecReload=/usr/local/sbin/sshd -t
ExecReload=/bin/kill -HUP $MAINPID
EOF

# Freeze the Debian openssh packages so apt does not touch the setup.
if (( ${#held_pkgs[@]} )); then
	apt-mark hold "${held_pkgs[@]}"
fi

systemctl daemon-reload
systemctl restart ssh
systemctl --no-pager status ssh | head -n 5

cat >&2 << EOF

************************************************************************
** WARNING: Debian OpenSSH package updates are now FROZEN (apt-mark hold):
**   ${held_pkgs[*]:-none installed}
** apt will NOT install security updates for these packages anymore.
** The running sshd is /usr/local/sbin/sshd: you must update it yourself
** by rebuilding the package with script.sh (OpenSSH and OpenSSL).
** To undo everything:  $0 --revert
************************************************************************
EOF
echo
echo "Keep your current session open and test a NEW login before logging out."
echo "Check PQ kex with: ssh -v <host> 2>&1 | grep 'kex: algorithm'"

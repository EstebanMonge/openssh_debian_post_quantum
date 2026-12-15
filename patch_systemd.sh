#!/bin/bash
# Point Debian's ssh.service at the OpenSSH installed in /usr/local using a
# systemd drop-in, so the change survives package upgrades. The "Subsystem sftp"
# line in /etc/ssh/sshd_config is also pointed at the /usr/local sftp-server;
# the file is backed up first (sshd_config.bak.<timestamp>).
#
# Debian's openssh packages are not put on hold: their upgrades do not touch the
# drop-in, and restarting ssh.service then starts /usr/local/sbin/sshd anyway.
# Versions of this script before 2026-12-15 held them: --revert releases them.
#
#   ./patch_systemd.sh           apply
#   ./patch_systemd.sh --revert  go back to /usr/sbin/sshd
set -euo pipefail

dropin_dir=/etc/systemd/system/ssh.service.d
dropin=${dropin_dir}/usr-local-sshd.conf
sshd=/usr/local/sbin/sshd
debian_sshd=/usr/sbin/sshd
sshd_config=/etc/ssh/sshd_config
sftp_server=/usr/local/lib/openssh/sftp-server
debian_sftp_server=/usr/lib/openssh/sftp-server

if [[ $(id -u) -ne 0 ]]; then
	echo "You need administrator privileges or run this script as root" >&2
	exit 1
fi

# set_sftp_server <old path regex> <new path> <sshd used to validate>
# Change the path of the active "Subsystem sftp" line, keeping its arguments.
# The file is only touched if the result is valid, and is backed up first.
set_sftp_server() {
	local old_re=$1 new=$2 check_sshd=$3 tmp backup
	tmp=$(mktemp)
	sed -E "s#^([[:space:]]*subsystem[[:space:]]+sftp[[:space:]]+\"?)(${old_re})([\"[:space:]]|\$)#\1${new}\3#I" \
		"${sshd_config}" > "${tmp}"
	if cmp -s "${sshd_config}" "${tmp}"; then
		rm -f "${tmp}"
		echo "${sshd_config}: no sftp subsystem path to change"
		return 0
	fi
	if [[ ! -x ${new} ]]; then
		rm -f "${tmp}"
		echo "${new} not found; ${sshd_config} not changed" >&2
		exit 1
	fi
	if ! "${check_sshd}" -t -f "${tmp}"; then
		rm -f "${tmp}"
		echo "${check_sshd} rejects the new configuration; ${sshd_config} not changed" >&2
		exit 1
	fi
	backup=$(mktemp "${sshd_config}.bak.$(date +%Y%m%d-%H%M%S).XXXX")
	cp -p "${sshd_config}" "${backup}"
	# cat, not mv: keeps owner, permissions and symlinks.
	cat "${tmp}" > "${sshd_config}"
	rm -f "${tmp}"
	echo "${sshd_config}: sftp subsystem now uses ${new} (backup: ${backup})"
}

# Debian openssh packages held by an earlier version of this script. The
# dpkg status of a held package is "hold ok installed".
held_pkgs=()
for p in openssh-server openssh-client openssh-sftp-server; do
	if dpkg-query -W -f='${Status}' "${p}" 2>/dev/null | grep -q '^hold ok installed'; then
		held_pkgs+=("${p}")
	fi
done

if [[ ${1:-} == --revert ]]; then
	# Edit the line instead of restoring the backup, so that changes made to
	# sshd_config since then are kept. sshd -t needs /run/sshd.
	mkdir -p -m 755 /run/sshd
	set_sftp_server "${sftp_server}" "${debian_sftp_server}" "${debian_sshd}"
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

# /usr/lib/sftp-server is Debian's compatibility symlink.
set_sftp_server "/usr/lib/sftp-server|${debian_sftp_server}" "${sftp_server}" "${sshd}"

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

systemctl daemon-reload
systemctl restart ssh
# Not piped to head: with pipefail, closing the pipe early ends the script.
systemctl --no-pager --lines=0 status ssh

cat >&2 << EOF

************************************************************************
** The running sshd is /usr/local/sbin/sshd: apt does not update it.
** You must update it yourself by rebuilding the packages with script.sh
** (OpenSSH and OpenSSL) when new versions are released.
** Debian's openssh packages can still be upgraded: the change is kept.
** To undo everything:  $0 --revert
************************************************************************
EOF
if (( ${#held_pkgs[@]} )); then
	echo >&2
	echo "Still on hold from an earlier version of this script: ${held_pkgs[*]}" >&2
	echo "Not needed anymore. To release them: apt-mark unhold ${held_pkgs[*]}" >&2
fi
echo
echo "Keep your current session open and test a NEW login before logging out."
echo "Check PQ kex with: ssh -v <host> 2>&1 | grep 'kex: algorithm'"

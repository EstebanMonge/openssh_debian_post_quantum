#!/bin/bash
# Point Debian's nginx.service at the nginx installed in /usr/local (package
# nginx-pq) using a systemd drop-in, so the change survives package upgrades.
#
# Two changes are made to /etc/nginx/nginx.conf, after backing it up
# (nginx.conf.bak.<timestamp>):
#  - Debian's dynamic modules cannot be loaded by it (they are built in): the
#    "include /etc/nginx/modules-enabled/*.conf;" line is commented out.
#  - Post-quantum key exchange needs TLS 1.3, which the default ssl_protocols
#    line of Debian 9 and 10 leaves out: TLSv1.3 is added to it.
# --revert undoes both: Debian 9's nginx does not know TLSv1.3.
# Nothing is changed unless the new nginx accepts the configuration, and if it
# does not start, everything is switched back.
#
#   ./patch_nginx.sh           apply
#   ./patch_nginx.sh --revert  go back to /usr/sbin/nginx
set -euo pipefail

dropin_dir=/etc/systemd/system/nginx.service.d
dropin=${dropin_dir}/usr-local-nginx.conf
nginx=/usr/local/sbin/nginx
debian_nginx=/usr/sbin/nginx
conf=/etc/nginx/nginx.conf
# Same options as Debian's nginx.service.
g='daemon on; master_process on;'
include_re='^([[:space:]]*)(include[[:space:]]+/etc/nginx/modules-enabled/\*\.conf;)'
marker='# patch_nginx.sh: '
tls13_marker=' # patch_nginx.sh: added TLSv1.3'

if [[ $(id -u) -ne 0 ]]; then
	echo "You need administrator privileges or run this script as root" >&2
	exit 1
fi

# set_conf <sed expression> <nginx used to validate> <description>
# Apply the change to a copy, check it with "nginx -t" and only then replace
# nginx.conf, after backing it up.
set_conf() {
	local expr=$1 check=$2 what=$3 tmp backup
	# In /etc/nginx, so that relative paths in the configuration still work.
	tmp=$(mktemp /etc/nginx/.nginx.conf.patch.XXXXXX)
	sed -E "${expr}" "${conf}" > "${tmp}"
	if cmp -s "${conf}" "${tmp}"; then
		rm -f "${tmp}"
		echo "${conf}: nothing to change"
		return 0
	fi
	if ! "${check}" -t -q -g "${g}" -c "${tmp}"; then
		rm -f "${tmp}"
		echo "${check} rejects the new configuration; ${conf} not changed" >&2
		return 1
	fi
	backup=$(mktemp "${conf}.bak.$(date +%Y%m%d-%H%M%S).XXXX")
	cp -p "${conf}" "${backup}"
	# cat, not mv: keeps owner, permissions and symlinks.
	cat "${tmp}" > "${conf}"
	rm -f "${tmp}"
	echo "${conf}: ${what} (backup: ${backup})"
}

apply_conf() {
	set_conf "s|${include_re}|\\1${marker}\\2|
/^[[:space:]]*ssl_protocols[[:space:]]/{/TLSv1\\.3/!{s/;/ TLSv1.3;/;s/\$/${tls13_marker}/}}" \
		"${nginx}" "Debian's dynamic modules disabled, TLS 1.3 enabled"
}

revert_conf() {
	set_conf "s|^([[:space:]]*)${marker}|\\1|
/${tls13_marker}\$/{s/ TLSv1\\.3;/;/;s/${tls13_marker}\$//}" \
		"${debian_nginx}" "back to Debian's settings"
}

# ssl_protocols set elsewhere (sites, certbot) may still exclude TLS 1.3.
# "nginx -T" prints every file nginx really loads, following includes and the
# symlinks of sites-enabled, each after a "# configuration file <path>:" line.
# [ \t] and not [[:space:]]: the mawk of Debian 9 does not know the latter.
warn_no_tls13() {
	local found
	found=$("${nginx}" -T -q -g "${g}" 2>/dev/null | awk '
		/^# configuration file .*:$/ { file = substr($0, 22, length($0) - 22); line = 0; next }
		{ line++ }
		/^[ \t]*ssl_protocols[ \t]/ && !/TLSv1\.3/ { print file ":" line ": " $0 }
	' || true)
	if [[ -n ${found} ]]; then
		echo >&2
		echo "WARNING: these ssl_protocols lines do not include TLSv1.3. Servers using" >&2
		echo "them get no post-quantum key exchange: add TLSv1.3 to them." >&2
		echo "${found}" >&2
	fi
}

restart() {
	systemctl daemon-reload
	systemctl restart nginx
}

# The configuration is checked with Debian's nginx before the drop-in is
# removed: otherwise nginx would not start again at the next restart or boot.
revert() {
	if ! revert_conf; then
		echo >&2
		echo "Nothing reverted. If the error is about TLSv1.3, Debian's nginx is too old" >&2
		echo "for it (Debian 9): remove TLSv1.3 from the ssl_protocols lines that you" >&2
		echo "added it to, and run this again." >&2
		return 1
	fi
	rm -f "${dropin}"
	rmdir --ignore-fail-on-non-empty "${dropin_dir}" 2>/dev/null || true
	restart
}

if [[ ${1:-} == --revert ]]; then
	revert || exit 1
	echo "Reverted: nginx.service uses ${debian_nginx} again"
	exit 0
fi

[[ -x ${nginx} ]] || { echo "${nginx} not found: install the nginx-pq package first" >&2; exit 1; }
[[ -x ${debian_nginx} && -f ${conf} ]] \
	|| { echo "Debian's nginx is not installed: its configuration and service are needed" >&2; exit 1; }

# The temporary directories of the compiled-in paths must have a parent.
mkdir -p /var/lib/nginx

if ! apply_conf; then
	echo >&2
	echo "If the error is an unknown directive, it comes from a module that" >&2
	echo "nginx-pq does not include. Debian's module configuration files:" >&2
	ls -1 /etc/nginx/modules-enabled/ >&2 2>/dev/null || true
	exit 1
fi

mkdir -p "${dropin_dir}"
# Quoted 'DROPIN': $MAINPID must reach systemd literally. Empty assignments
# clear the values inherited from nginx.service; ExecStop uses the PID file.
cat > "${dropin}" << 'DROPIN'
[Service]
ExecStartPre=
ExecStartPre=/usr/local/sbin/nginx -t -q -g 'daemon on; master_process on;'
ExecStart=
ExecStart=/usr/local/sbin/nginx -g 'daemon on; master_process on;'
ExecReload=
ExecReload=/usr/local/sbin/nginx -g 'daemon on; master_process on;' -s reload
DROPIN

if ! restart || ! systemctl is-active --quiet nginx; then
	echo "nginx did not start with ${nginx}: switching back" >&2
	revert || true
	exit 1
fi
systemctl --no-pager --lines=0 status nginx
warn_no_tls13

echo
echo "nginx now runs ${nginx}. Check the post-quantum key exchange with:"
echo "  /usr/local/bin/openssl s_client -connect <host>:443 -groups X25519MLKEM768 </dev/null 2>&1 | grep -i 'group'"
echo "To undo everything: $0 --revert"

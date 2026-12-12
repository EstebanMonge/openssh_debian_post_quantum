#!/bin/bash
# Build the packages for Debian 9, 10 and 11 on a newer Debian (e.g. 13).
#
# Each version is built by script.sh inside a chroot: a plain directory with a
# minimal installation of that Debian, created the first time and then reused.
# The packages are left in output/debian9, output/debian10 and output/debian11.
#
#   ./build_all.sh        build for all versions
#   ./build_all.sh 9 11   only for these
set -euo pipefail

# Root is needed for debootstrap and chroot. Asking once here avoids a new
# password prompt in the middle of a long build.
if [[ $(id -u) -ne 0 ]]; then
	command -v sudo >/dev/null || { echo "Install sudo or run this script as root" >&2; exit 1; }
	exec sudo --preserve-env=OPENSSH_VERSION,OPENSSL_VERSION,CHROOT_DIR \
		"$(readlink -f "$0")" "$@"
fi

here=$(dirname "$(readlink -f "$0")")
chroot_dir="${CHROOT_DIR:-/srv/chroot}"
output="${here}/output"
sources="${output}/sources"
# All three releases are archived here; signatures are still verified.
mirror=http://archive.debian.org
# The archives are also signed with the Debian 11 keys, present in this file.
keyring=/usr/share/keyrings/debian-archive-keyring.gpg
arch=$(dpkg --print-architecture)

declare -A suites=([9]=stretch [10]=buster [11]=bullseye)
declare -A security=([9]=stretch/updates [10]=buster/updates [11]=bullseye-security)

versions=("$@")
(( $# )) || versions=(9 10 11)
for v in "${versions[@]}"; do
	[[ -n ${suites[$v]:-} ]] || { echo "Unknown Debian version: ${v} (use 9, 10 or 11)" >&2; exit 1; }
done

# The default versions are defined only in script.sh.
default_version() {
	sed -nE "s/^$1=\"\\$\{[A-Z_]+:-([^}]+)\}\"\$/\1/p" "${here}/script.sh"
}
openssh_version="${OPENSSH_VERSION:-$(default_version openssh_version)}"
openssl_version="${OPENSSL_VERSION:-$(default_version openssl_version)}"
[[ -n ${openssh_version} && -n ${openssl_version} ]] \
	|| { echo "Could not read the versions from script.sh" >&2; exit 1; }

# Run a command inside a chroot. The private PID and mount namespaces make
# /proc and any leftover process disappear when it ends, even if it fails.
in_chroot() {
	local root=$1
	shift
	unshare --pid --fork --kill-child --mount-proc="${root}/proc" \
		chroot "${root}" /usr/bin/env -i \
		HOME=/root USER=root LOGNAME=root LANG=C.UTF-8 TERM="${TERM:-dumb}" \
		PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
		DEBIAN_FRONTEND=noninteractive BUILD_DIR=/build \
		OPENSSH_VERSION="${openssh_version}" OPENSSL_VERSION="${openssl_version}" \
		"$@"
}

# Download once, outside the chroots: old releases may not be able to validate
# current HTTPS certificates. script.sh uses the files it finds in BUILD_DIR.
download() {
	local file="${sources}/${1##*/}"
	[[ -f ${file} ]] && return 0
	wget -O "${file}.part" "$1"
	mv "${file}.part" "${file}"
}

create_chroot() {
	local v=$1 root=$2
	echo "=== Debian ${v}: creating ${root}"
	# Work on a .partial directory, so an interrupted run is never reused.
	rm -rf --one-file-system "${root}.partial"
	mkdir -p "${chroot_dir}"
	unshare --mount debootstrap --arch="${arch}" --variant=buildd \
		--keyring="${keyring}" --force-check-gpg \
		"${suites[$v]}" "${root}.partial" "${mirror}/debian"
	cat > "${root}.partial/etc/apt/sources.list" << LIST
deb ${mirror}/debian ${suites[$v]} main
deb ${mirror}/debian-security ${security[$v]} main
LIST
	# Build dependencies must not start services.
	printf '#!/bin/sh\nexit 101\n' > "${root}.partial/usr/sbin/policy-rc.d"
	chmod 755 "${root}.partial/usr/sbin/policy-rc.d"
	mv "${root}.partial" "${root}"
}

build() {
	local v=$1
	local root="${chroot_dir}/openssh-debian${v}" dest="${output}/debian${v}"
	[[ -d ${root} ]] || create_chroot "${v}" "${root}"

	echo "=== Debian ${v}: building"
	cp -L --remove-destination /etc/resolv.conf "${root}/etc/resolv.conf"
	in_chroot "${root}" apt-get update
	in_chroot "${root}" apt-get -y dist-upgrade
	# Left installed only if a previous run failed during the test below.
	in_chroot "${root}" dpkg --purge openssh openssl3 2>/dev/null || true

	rm -rf --one-file-system "${root}/build"
	mkdir "${root}/build"
	cp "${sources}/openssh-${openssh_version}.tar.gz" \
		"${sources}/openssl-${openssl_version}.tar.gz" \
		"${sources}/openssl-${openssl_version}.tar.gz.sha256" "${root}/build/"
	install -m 755 "${here}/script.sh" "${root}/build/script.sh"
	in_chroot "${root}" /build/script.sh

	echo "=== Debian ${v}: testing the packages"
	in_chroot "${root}" bash -euc '
		apt-get install -y $(find /build -maxdepth 1 -name "*.deb" ! -name "*dbgsym*")
		/usr/local/bin/ssh -V
		ldd /usr/local/sbin/sshd | grep -F "/usr/local/lib/libcrypto.so.3"
		/usr/local/bin/ssh -Q kex | grep -x mlkem768x25519-sha256
		test -x /usr/local/lib/openssh/sftp-server
		test -x /usr/local/lib/openssh/sshd-session
		ssh-keygen -q -t ed25519 -N "" -f /build/test_key
		mkdir -p /var/empty
		getent passwd sshd >/dev/null || useradd -r -d /run/sshd -s /usr/sbin/nologin sshd
		/usr/local/sbin/sshd -t -f /dev/null -h /build/test_key
		dpkg --purge openssh
		if dpkg -s openssl3 >/dev/null 2>&1; then dpkg --purge openssl3; fi'

	rm -rf "${dest}"
	mkdir -p "${dest}"
	find "${root}/build" -maxdepth 1 -name '*.deb' ! -name '*dbgsym*' -exec cp -t "${dest}" {} +
}

if ! command -v debootstrap >/dev/null || ! command -v gpgv >/dev/null || ! command -v wget >/dev/null; then
	apt-get update
	apt-get install -y debootstrap gpgv wget debian-archive-keyring
fi

mkdir -p "${sources}"
ssl_url="https://github.com/openssl/openssl/releases/download/openssl-${openssl_version}"
download "https://cdn.openbsd.org/pub/OpenBSD/OpenSSH/portable/openssh-${openssh_version}.tar.gz"
download "${ssl_url}/openssl-${openssl_version}.tar.gz"
download "${ssl_url}/openssl-${openssl_version}.tar.gz.sha256"

for v in "${versions[@]}"; do
	build "${v}"
done

# Give the results to the user who ran sudo.
if [[ -n ${SUDO_UID:-} ]]; then
	chown -R "${SUDO_UID}:${SUDO_GID}" "${output}"
fi

echo
echo "=== Packages built:"
for v in "${versions[@]}"; do
	ls -1 "${output}/debian${v}"/*.deb
done

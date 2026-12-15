#!/bin/bash
# Build post-quantum capable OpenSSH .deb packages (installed into /usr/local)
# for old Debian releases.
#
# If the system OpenSSL is older than 3.0 (Debian 9, 10 and 11), these packages
# are built:
#   openssl3      OpenSSL 3.5 in /usr/local (does not replace Debian's
#                 openssl/libssl packages; uses the system CA certificates)
#   openssl3-dev  its headers, used by nginx.sh to build nginx
#   openssh       OpenSSH in /usr/local, linked against it, depends on it
# OpenSSL security fixes then only need a new openssl3 package.
# Otherwise (Debian 12+) only openssh is built, against the system libssl: an
# openssl3 package there would replace libssl.so.3 for every other program.
set -euo pipefail

openssh_version="${OPENSSH_VERSION:-10.6p2}"
openssl_version="${OPENSSL_VERSION:-3.5.10}"
build_dir="${BUILD_DIR:-$HOME/build_package}"
# Set SIGN_KEY='Name <mail>' to sign; unset builds unsigned packages.
sign_key="${SIGN_KEY:-}"
# auto: build openssl3 only when the system OpenSSL is older than 3.0.
# yes/no: force.
own_openssl="${OWN_OPENSSL:-auto}"

arch=$(dpkg --print-architecture)
ssl_pkg=openssl3
ssl_prefix=/usr/local
maintainer='Esteban Monge <estebanmonge@riseup.net>'

if [[ $(id -u) -eq 0 ]]; then SUDO=""; else SUDO="sudo"; fi

build_deb() {
	if [[ -n ${sign_key} ]]; then
		debuild -k"${sign_key}"
	else
		debuild -us -uc
	fi
}

$SUDO apt-get update
$SUDO apt-get install -y build-essential zlib1g-dev libssl-dev libpam0g-dev \
	libedit-dev libaudit-dev dh-make devscripts debhelper wget perl

mkdir -p "${build_dir}"
cd "${build_dir}"

# --- Decide whether to use the system OpenSSL (>= 3.0) --------------------
if [[ ${own_openssl} == auto ]]; then
	sys_ssl=$(dpkg-query -W -f='${Version}' libssl-dev 2>/dev/null || echo 0)
	if dpkg --compare-versions "${sys_ssl}" lt 3.0; then
		own_openssl=yes
	else
		own_openssl=no
	fi
fi

# --- openssl3 package -----------------------------------------------------
if [[ ${own_openssl} == yes ]]; then
	# Use Debian's architecture, not OpenSSL's auto-detection: that one looks
	# at the kernel and is wrong in a 32-bit system on a 64-bit kernel.
	case "${arch}" in
		amd64) ssl_target=linux-x86_64 ;;
		arm64) ssl_target=linux-aarch64 ;;
		i386)  ssl_target=linux-elf ;;
		armhf) ssl_target=linux-armv4 ;;
		*) echo "No OpenSSL target known for architecture ${arch}" >&2; exit 1 ;;
	esac

	tarball="openssl-${openssl_version}.tar.gz"
	url="https://github.com/openssl/openssl/releases/download/openssl-${openssl_version}"
	[[ -f ${tarball} ]] || wget "${url}/${tarball}"
	[[ -f ${tarball}.sha256 ]] || wget "${url}/${tarball}.sha256"
	echo "$(awk '{print $1}' "${tarball}.sha256")  ${tarball}" | sha256sum -c -

	ssl_src="${build_dir}/${ssl_pkg}-${openssl_version}"
	rm -rf "openssl-${openssl_version}" "${ssl_src}"
	tar -zxf "${tarball}"
	mv "openssl-${openssl_version}" "${ssl_src}"
	cd "${ssl_src}"
	/usr/bin/dh_make -y -s -p "${ssl_pkg}_${openssl_version}" -f "../${tarball}"
	rm -f debian/*.ex debian/*.EX debian/README*
	# dh_make >= 2.2020 (Debian 11+) sets the compat level through
	# debhelper-compat in debian/control, which is overwritten below.
	echo 10 > debian/compat

	# openssldir=/usr/lib/ssl: use Debian's CA certificates and openssl.cnf
	# (owned by Debian's openssl package; nothing is installed there).
	# rpath: binaries find libcrypto/libssl in /usr/local/lib directly.
	# Everything is installed to debian/tmp (headers included, used to build
	# OpenSSH); the package only ships the runtime files listed below.
	cat > debian/rules << EOF
#!/usr/bin/make -f
export DH_VERBOSE = 1

%:
	dh \$@

override_dh_auto_configure:
	./Configure ${ssl_target} shared no-tests no-docs \\
		--prefix=${ssl_prefix} --openssldir=/usr/lib/ssl \\
		--libdir=lib -Wl,-rpath,${ssl_prefix}/lib

override_dh_auto_test:
	@echo "Skipping OpenSSL tests"

override_dh_auto_install:
	\$(MAKE) DESTDIR=\$(CURDIR)/debian/tmp install_sw

override_dh_install:
	dh_install --sourcedir=debian/tmp

override_dh_usrlocal:
	@echo "Skipping dh_usrlocal because we intentionally install to /usr/local"

# Not a Debian library package: no shlibs/symbols files.
override_dh_makeshlibs:

override_dh_shlibdeps:
	dh_shlibdeps -l\$(CURDIR)/debian/${ssl_pkg}${ssl_prefix}/lib
EOF

	# c_rehash is left out on purpose: /usr/local/bin comes first in PATH
	# and update-ca-certificates must keep using Debian's /usr/bin/c_rehash.
	cat > debian/${ssl_pkg}.install << EOF
usr/local/bin/openssl
usr/local/lib/libcrypto.so.3
usr/local/lib/libssl.so.3
usr/local/lib/engines-3
usr/local/lib/ossl-modules
EOF

	# Headers in /usr/local/include come before /usr/include: install it only
	# on build machines.
	cat > debian/${ssl_pkg}-dev.install << EOF
usr/local/include/openssl
usr/local/lib/libcrypto.so
usr/local/lib/libssl.so
usr/local/lib/pkgconfig
usr/local/lib/cmake
EOF

	# /usr/local/lib is in Debian's ld.so.conf: refresh the linker cache.
	echo "activate-noawait ldconfig" > debian/${ssl_pkg}.triggers

	cat > debian/control << EOF
Source: ${ssl_pkg}
Section: libs
Priority: optional
Maintainer: ${maintainer}
Build-Depends: debhelper (>= 10), perl
Standards-Version: 4.1.3
Homepage: https://www.openssl.org/

Package: ${ssl_pkg}
Architecture: any
Depends: \${shlibs:Depends}, \${misc:Depends}
Description: OpenSSL ${openssl_version} (/usr/local)
 Upstream OpenSSL ${openssl_version} (LTS) built for legacy Debian releases,
 installed under /usr/local. It does not replace Debian's openssl/libssl
 packages; it uses the system CA certificates in /usr/lib/ssl.

Package: ${ssl_pkg}-dev
Section: libdevel
Architecture: any
Depends: ${ssl_pkg} (= \${binary:Version}), \${misc:Depends}
Description: OpenSSL ${openssl_version} (/usr/local) - development files
 Headers and libraries to build programs against ${ssl_pkg}. They are
 installed in /usr/local/include, which the compiler searches before
 /usr/include: install this package only on build machines.
EOF
	build_deb
	cd "${build_dir}"
fi

# --- OpenSSH --------------------------------------------------------------
if [[ ! -f openssh-${openssh_version}.tar.gz ]]; then
	wget "https://cdn.openbsd.org/pub/OpenBSD/OpenSSH/portable/openssh-${openssh_version}.tar.gz"
fi
rm -rf "openssh-${openssh_version}"
tar -zxf "openssh-${openssh_version}.tar.gz"
cp "openssh-${openssh_version}.tar.gz" "openssh_${openssh_version}.orig.tar.gz"
cd "${build_dir}/openssh-${openssh_version}"
/usr/bin/dh_make -y -s -f "../openssh-${openssh_version}.tar.gz"
rm -f debian/*.ex debian/*.EX
# Compat level 10 works with debhelper 10 (Debian 9) through 13 (Debian 11).
echo 10 > debian/compat

ssl_configure_flags=""
ssl_rules_env=""
ssl_shlibdeps="dh_shlibdeps"
ssl_depends=""
if [[ ${own_openssl} == yes ]]; then
	# Build against the staged openssl3 tree; at runtime the rpath
	# points to the installed ${ssl_prefix}/lib.
	staged="${ssl_src}/debian/tmp${ssl_prefix}"
	ssl_configure_flags="--with-ssl-dir=${staged} --with-ldflags=-Wl,-rpath,${ssl_prefix}/lib"
	# configure runs test programs that need the staged libcrypto.
	ssl_rules_env="export LD_LIBRARY_PATH = ${staged}/lib"
	# libcrypto.so.3 belongs to no installed package: depend on it explicitly.
	ssl_shlibdeps="dh_shlibdeps -l${staged}/lib -- --ignore-missing-info"
	ssl_depends="${ssl_pkg} (>= ${openssl_version}), "
fi

# Notes on configure flags:
#  - sd_notify support is built in on Linux (no --with-systemd needed).
#  - --with-tcp-wrappers was removed upstream in 6.7.
#  - --with-ssl-engine dropped: ENGINE is deprecated in OpenSSL 3.
#  - --libexecdir: same path on every architecture (debhelper's default has
#    the multiarch triplet). patch_systemd.sh relies on it.
#  - --with-xauth: otherwise X11 forwarding breaks if xauth is not installed
#    on the build system.
cat > debian/rules << EOF
#!/usr/bin/make -f
export DH_VERBOSE = 1
${ssl_rules_env}

%:
	dh \$@

override_dh_auto_configure:
	dh_auto_configure -- \\
	        --disable-strip \\
	        --with-mantype=doc \\
	        --with-4in6 \\
	        --with-libs="-lcrypt" \\
	        --with-pam \\
	        --with-libedit \\
	        --with-audit=linux \\
	        --with-privsep-path=/var/empty \\
	        --prefix=/usr/local \\
	        --libexecdir=/usr/local/lib/openssh \\
	        --with-xauth=/usr/bin/xauth \\
	        --sysconfdir=/etc/ssh ${ssl_configure_flags}

override_dh_auto_test:
	@echo "Skipping upstream regress tests"

override_dh_auto_install:
	dh_auto_install --destdir=\$(CURDIR)/debian/tmp

override_dh_install:
	dh_install --sourcedir=debian/tmp

override_dh_usrlocal:
	@echo "Skipping dh_usrlocal because we intentionally install to /usr/local"

override_dh_shlibdeps:
	${ssl_shlibdeps}
EOF

cat > debian/openssh.install << EOF
usr/local/bin/*
usr/local/sbin/*
usr/local/lib/openssh/*
usr/local/share/man/*
EOF

# sshd runs sshd-session from disk for every connection, so a running sshd may
# refuse new logins after an upgrade until it is restarted. Only done when
# patch_systemd.sh is in use; established sessions are not closed.
cat > debian/openssh.postinst << 'EOF'
#!/bin/sh
set -e

if [ "$1" = configure ] && [ -n "$2" ] && [ -d /run/systemd/system ] \
	&& [ -e /etc/systemd/system/ssh.service.d/usr-local-sshd.conf ]; then
	if /usr/local/sbin/sshd -t; then
		systemctl try-restart ssh || echo "WARNING: could not restart ssh" >&2
	else
		echo "WARNING: sshd -t failed, ssh NOT restarted: new logins may fail" >&2
	fi
fi

#DEBHELPER#

exit 0
EOF

cat > debian/control << EOF
Source: openssh
Section: net
Priority: optional
Maintainer: ${maintainer}
Build-Depends: debhelper (>= 10)
Standards-Version: 4.1.3
Homepage: https://www.openssh.com/portable.html

Package: openssh
Architecture: any
Depends: ${ssl_depends}\${shlibs:Depends}, \${misc:Depends}
Description: OpenSSH ${openssh_version} with post-quantum key exchange (/usr/local)
 Upstream OpenSSH ${openssh_version} built for legacy Debian releases, installed
 under /usr/local. Supports mlkem768x25519-sha256 and sntrup761x25519-sha512.
EOF
build_deb

echo
echo "Packages built in ${build_dir}:"
debs=()
if [[ ${own_openssl} == yes ]]; then
	debs+=("${build_dir}/${ssl_pkg}_${openssl_version}-1_${arch}.deb")
fi
debs+=("${build_dir}/openssh_${openssh_version}-1_${arch}.deb")
ls -1 "${debs[@]}"
echo
echo "Install with:"
echo "  ${SUDO:+sudo }apt install ${debs[*]}"

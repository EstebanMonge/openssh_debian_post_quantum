#!/bin/bash
# Build a post-quantum capable nginx .deb package (nginx-pq, in /usr/local)
# for Debian 9, 10 and 11, linked against the openssl3 package from script.sh.
#
# With OpenSSL 3.5, nginx offers the hybrid post-quantum TLS key exchange
# X25519MLKEM768 by default: no change to the nginx configuration is needed.
#
# The package only installs /usr/local/sbin/nginx. It is meant to run with the
# configuration and service of Debian's nginx (see patch_nginx.sh). Debian's
# dynamic modules cannot be loaded by it, so the modules Debian builds as
# dynamic ones (geoip, image_filter, xslt, stream, mail) are built in.
#
# Run script.sh first: openssl3 and openssl3-dev are installed from its
# packages if they are not installed yet.
set -euo pipefail

nginx_version="${NGINX_VERSION:-1.30.9}"
build_dir="${BUILD_DIR:-$HOME/build_package}"
# Set SIGN_KEY='Name <mail>' to sign; unset builds unsigned packages.
sign_key="${SIGN_KEY:-}"

pkg=nginx-pq
ssl_pkg=openssl3
ssl_prefix=/usr/local
arch=$(dpkg --print-architecture)
maintainer='Esteban Monge <estebanmonge@riseup.net>'

if [[ $(id -u) -eq 0 ]]; then SUDO=""; else SUDO="sudo"; fi

build_deb() {
	if [[ -n ${sign_key} ]]; then
		debuild -k"${sign_key}"
	else
		debuild -us -uc
	fi
}

mkdir -p "${build_dir}"
cd "${build_dir}"

# --- OpenSSL 3.5 from script.sh ----------------------------------------------
if ! dpkg-query -W -f='${Status}' "${ssl_pkg}-dev" 2>/dev/null | grep -q ' ok installed'; then
	shopt -s nullglob
	debs=(./${ssl_pkg}_*_"${arch}".deb ./${ssl_pkg}-dev_*_"${arch}".deb)
	shopt -u nullglob
	if (( ${#debs[@]} != 2 )); then
		echo "${ssl_pkg}-dev is not installed and its packages are not in ${build_dir}." >&2
		echo "Run script.sh first (it builds them on Debian 9, 10 and 11)." >&2
		exit 1
	fi
	$SUDO apt-get install -y "${debs[@]}"
fi
ssl_version=$(dpkg-query -W -f='${Version}' "${ssl_pkg}")
ssl_version=${ssl_version%-*}

$SUDO apt-get update
$SUDO apt-get install -y build-essential dh-make devscripts debhelper wget \
	libpcre2-dev zlib1g-dev libgd-dev libgeoip-dev libxml2-dev libxslt1-dev

# --- nginx -------------------------------------------------------------------
tarball="nginx-${nginx_version}.tar.gz"
[[ -f ${tarball} ]] || wget "https://nginx.org/download/${tarball}"
src="${build_dir}/${pkg}-${nginx_version}"
rm -rf "nginx-${nginx_version}" "${src}"
tar -zxf "${tarball}"
mv "nginx-${nginx_version}" "${src}"
cd "${src}"
/usr/bin/dh_make -y -s -p "${pkg}_${nginx_version}" -f "../${tarball}"
rm -f debian/*.ex debian/*.EX debian/README*
echo 10 > debian/compat

# Paths are Debian's, so that its configuration, logs and service work
# unchanged; only the binary and the (unused) prefix are in /usr/local.
# -I/-L /usr/local first: the system libssl-dev (OpenSSL 1.x) may be installed.
cat > debian/rules << RULES
#!/usr/bin/make -f
export DH_VERBOSE = 1
export DEB_BUILD_MAINT_OPTIONS = hardening=+all
CFLAGS := \$(shell dpkg-buildflags --get CFLAGS) \$(shell dpkg-buildflags --get CPPFLAGS)
LDFLAGS := \$(shell dpkg-buildflags --get LDFLAGS)

%:
	dh \$@

override_dh_auto_configure:
	./configure \\
		--prefix=/usr/local/share/nginx \\
		--sbin-path=/usr/local/sbin/nginx \\
		--modules-path=/usr/local/lib/nginx/modules \\
		--conf-path=/etc/nginx/nginx.conf \\
		--error-log-path=/var/log/nginx/error.log \\
		--http-log-path=/var/log/nginx/access.log \\
		--pid-path=/run/nginx.pid \\
		--lock-path=/var/lock/nginx.lock \\
		--http-client-body-temp-path=/var/lib/nginx/body \\
		--http-fastcgi-temp-path=/var/lib/nginx/fastcgi \\
		--http-proxy-temp-path=/var/lib/nginx/proxy \\
		--http-scgi-temp-path=/var/lib/nginx/scgi \\
		--http-uwsgi-temp-path=/var/lib/nginx/uwsgi \\
		--user=www-data --group=www-data \\
		--with-cc-opt="-I${ssl_prefix}/include \$(CFLAGS)" \\
		--with-ld-opt="-L${ssl_prefix}/lib -Wl,-rpath,${ssl_prefix}/lib \$(LDFLAGS)" \\
		--with-compat \\
		--with-debug \\
		--with-pcre-jit \\
		--with-threads \\
		--with-http_ssl_module \\
		--with-http_v2_module \\
		--with-http_v3_module \\
		--with-http_stub_status_module \\
		--with-http_realip_module \\
		--with-http_auth_request_module \\
		--with-http_dav_module \\
		--with-http_slice_module \\
		--with-http_addition_module \\
		--with-http_gunzip_module \\
		--with-http_gzip_static_module \\
		--with-http_sub_module \\
		--with-http_secure_link_module \\
		--with-http_geoip_module \\
		--with-http_image_filter_module \\
		--with-http_xslt_module \\
		--with-stream \\
		--with-stream_ssl_module \\
		--with-stream_ssl_preread_module \\
		--with-stream_realip_module \\
		--with-stream_geoip_module \\
		--with-mail \\
		--with-mail_ssl_module

override_dh_auto_test:
	@echo "nginx has no test suite in its release tarball"

override_dh_auto_install:
	\$(MAKE) DESTDIR=\$(CURDIR)/debian/tmp install
	install -D -m 644 man/nginx.8 \$(CURDIR)/debian/tmp/usr/local/share/man/man8/nginx.8

override_dh_install:
	dh_install --sourcedir=debian/tmp

override_dh_usrlocal:
	@echo "Skipping dh_usrlocal because we intentionally install to /usr/local"

# libssl.so.3 belongs to openssl3, which has no shlibs file: the dependency
# on it is set in debian/control.
override_dh_shlibdeps:
	dh_shlibdeps -l${ssl_prefix}/lib -- --ignore-missing-info
RULES

cat > debian/${pkg}.install << INSTALL
usr/local/sbin/nginx
usr/local/share/man/man8/nginx.8
INSTALL

# A running nginx keeps the old binary until it is restarted. Only done when
# patch_nginx.sh is in use; open connections are closed.
cat > debian/${pkg}.postinst << 'POSTINST'
#!/bin/sh
set -e

if [ "$1" = configure ] && [ -n "$2" ] && [ -d /run/systemd/system ] \
	&& [ -e /etc/systemd/system/nginx.service.d/usr-local-nginx.conf ]; then
	if /usr/local/sbin/nginx -t -q -g 'daemon on; master_process on;'; then
		systemctl try-restart nginx || echo "WARNING: could not restart nginx" >&2
	else
		echo "WARNING: nginx -t failed, nginx NOT restarted (still the old version)" >&2
	fi
fi

#DEBHELPER#

exit 0
POSTINST

cat > debian/control << CONTROL
Source: ${pkg}
Section: httpd
Priority: optional
Maintainer: ${maintainer}
Build-Depends: debhelper (>= 10), ${ssl_pkg}-dev, libpcre2-dev, zlib1g-dev,
 libgd-dev, libgeoip-dev, libxml2-dev, libxslt1-dev
Standards-Version: 4.1.3
Homepage: https://nginx.org/

Package: ${pkg}
Architecture: any
Depends: ${ssl_pkg} (>= ${ssl_version}), \${shlibs:Depends}, \${misc:Depends}
Description: nginx ${nginx_version} with post-quantum TLS (/usr/local)
 Upstream nginx ${nginx_version} (stable) built against OpenSSL ${ssl_version} for
 legacy Debian releases. It offers the X25519MLKEM768 key exchange by default.
 Installs only /usr/local/sbin/nginx, to be used with the configuration and
 service of Debian's nginx (see patch_nginx.sh).
CONTROL
build_deb

deb="${build_dir}/${pkg}_${nginx_version}-1_${arch}.deb"
echo
echo "Package built: ${deb}"
echo "Install it, after the openssl3 package, with:"
echo "  ${SUDO:+sudo }apt install ${deb}"

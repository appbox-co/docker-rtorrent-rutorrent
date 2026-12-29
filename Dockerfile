# syntax=docker/dockerfile:1

ARG CARES_VERSION=1.34.8
ARG CURL_VERSION=8.22.0

ARG LIBTORRENT_VERSION=v0.16.24
ARG RTORRENT_VERSION=v0.16.24

ARG MKTORRENT_VERSION=v1.1

# Upstream master after the merged Finished-time fix (catalogue 5.3.15.1).
ARG RUTORRENT_VERSION=fe468360f94b02def11bbf67b16316bbe8081380
ARG DUMPTORRENT_VERSION=v1.7.0
ARG UNRAR_VERSION=7.2.7

ARG ALPINE_VERSION=3.24
ARG ALPINE_S6_VERSION=${ALPINE_VERSION}-3.2.3.0

FROM --platform=${BUILDPLATFORM} alpine:${ALPINE_VERSION} AS src
RUN apk --no-cache upgrade && apk --update --no-cache add curl git tar tree sed xz
WORKDIR /src

FROM src AS src-cares
ARG CARES_VERSION
RUN curl -sSL "https://github.com/c-ares/c-ares/releases/download/v${CARES_VERSION}/c-ares-${CARES_VERSION}.tar.gz" | tar xz --strip 1

FROM src AS src-curl
ARG CURL_VERSION
RUN curl -sSL "https://curl.se/download/curl-${CURL_VERSION}.tar.gz" | tar xz --strip 1

FROM src AS src-libtorrent
RUN git init . && git remote add origin "https://github.com/rakshasa/libtorrent.git"
ARG LIBTORRENT_VERSION
RUN git fetch origin "${LIBTORRENT_VERSION}" && git checkout -q FETCH_HEAD

FROM src AS src-rtorrent
RUN git init . && git remote add origin "https://github.com/rakshasa/rtorrent.git"
ARG RTORRENT_VERSION
RUN git fetch origin "${RTORRENT_VERSION}" && git checkout -q FETCH_HEAD

FROM src AS src-mktorrent
RUN git init . && git remote add origin "https://github.com/pobrn/mktorrent.git"
ARG MKTORRENT_VERSION
RUN git fetch origin "${MKTORRENT_VERSION}" && git checkout -q FETCH_HEAD

FROM src AS src-rutorrent
RUN git init . && git remote add origin "https://github.com/Novik/ruTorrent.git"
ARG RUTORRENT_VERSION
RUN git fetch origin "${RUTORRENT_VERSION}" && git checkout -q FETCH_HEAD \
  && test "$(git rev-parse HEAD)" = "${RUTORRENT_VERSION}"
RUN rm -rf .git* conf/users plugins/geoip share

FROM composer:2 AS update-geoip2-rutorrent
WORKDIR /app
COPY geoip2-rutorrent/composer.json ./
RUN composer update --no-dev --no-interaction --no-progress --prefer-dist --classmap-authoritative

FROM scratch AS export-geoip2-rutorrent
COPY --from=update-geoip2-rutorrent /app/composer.json /composer.json
COPY --from=update-geoip2-rutorrent /app/composer.lock /composer.lock
COPY --from=update-geoip2-rutorrent /app/vendor /vendor

FROM composer:2 AS vendor-geoip2-rutorrent
WORKDIR /app
COPY geoip2-rutorrent/composer.json geoip2-rutorrent/composer.lock ./
RUN composer install --no-dev --no-interaction --no-progress --prefer-dist --classmap-authoritative

FROM src AS src-geoip2-rutorrent
COPY geoip2-rutorrent /src
COPY --from=vendor-geoip2-rutorrent /app/vendor /src/vendor

FROM src AS src-mmdb
RUN curl -SsOL "https://github.com/crazy-max/geoip-updater/raw/mmdb/GeoLite2-City.mmdb" \
  && curl -SsOL "https://github.com/crazy-max/geoip-updater/raw/mmdb/GeoLite2-Country.mmdb"

FROM src AS src-dumptorrent
RUN git init . && git remote add origin "https://github.com/tomcdj71/dumptorrent.git"
ARG DUMPTORRENT_VERSION
RUN git fetch origin "${DUMPTORRENT_VERSION}" && git checkout -q FETCH_HEAD
RUN sed -i '1i #include <sys/time.h>' src/scrapec.c
RUN rm -rf .git*

FROM src AS src-unrar
ARG UNRAR_VERSION
RUN curl -fsSL "https://www.rarlab.com/rar/unrarsrc-${UNRAR_VERSION}.tar.gz" | tar xz --strip 1

FROM crazymax/alpine-s6:${ALPINE_S6_VERSION} AS builder
RUN apk --no-cache upgrade && apk --update --no-cache add \
    autoconf \
    automake \
    binutils \
    brotli-dev \
    build-base \
    cppunit-dev \
    cmake \
    gd-dev \
    libpsl-dev \
    libsigc++3-dev \
    libtool \
    libxslt-dev \
    linux-headers \
    ncurses-dev \
    nghttp2-dev \
    openssl-dev \
    pcre-dev \
    php85-dev \
    php85-pear \
    tar \
    tree \
    xz \
    zlib-dev

ENV DIST_PATH="/dist"

WORKDIR /usr/local/src/cares
COPY --from=src-cares /src .
RUN cmake . -D CARES_SHARED=ON -D CMAKE_BUILD_TYPE:STRING="Release" -D CMAKE_C_FLAGS_RELEASE:STRING="-O3 -flto=\"$(nproc)\" -pipe"
RUN cmake --build . --clean-first --parallel $(nproc)
RUN make install -j$(nproc)
RUN make DESTDIR=${DIST_PATH} install -j$(nproc)
RUN tree ${DIST_PATH}

WORKDIR /usr/local/src/curl
COPY --from=src-curl /src .
RUN cmake . -D ENABLE_ARES=ON -D CURL_LTO=ON -D CURL_USE_OPENSSL=ON -D CURL_BROTLI=ON -D CURL_ZSTD=ON -D BUILD_SHARED_LIBS=ON -D CMAKE_BUILD_TYPE:STRING="Release" -D CMAKE_C_FLAGS_RELEASE:STRING="-O3 -flto=\"$(nproc)\" -pipe"
RUN cmake --build . --clean-first --parallel $(nproc)
RUN make install -j$(nproc)
RUN make DESTDIR=${DIST_PATH} install -j$(nproc)
RUN tree ${DIST_PATH}

WORKDIR /usr/local/src/libtorrent
COPY --from=src-libtorrent /src .
RUN autoreconf -vfi
RUN ./configure --enable-aligned
RUN make -j$(nproc) CXXFLAGS="-w -O3 -flto -Werror=odr -Werror=lto-type-mismatch -Werror=strict-aliasing"
RUN make install -j$(nproc)
RUN make DESTDIR=${DIST_PATH} install -j$(nproc)
RUN tree ${DIST_PATH}

WORKDIR /usr/local/src/rtorrent
COPY --from=src-rtorrent /src .
RUN autoreconf -vfi
RUN ./configure --with-xmlrpc-tinyxml2 --with-ncurses
RUN make -j$(nproc) CXXFLAGS="-w -O3 -flto -Werror=odr -Werror=lto-type-mismatch -Werror=strict-aliasing"
RUN make install -j$(nproc)
RUN make DESTDIR=${DIST_PATH} install -j$(nproc)
RUN tree ${DIST_PATH}

WORKDIR /usr/local/src/mktorrent
COPY --from=src-mktorrent /src .
RUN echo "CC = gcc" >> Makefile
RUN echo "CFLAGS = -w -flto -O3" >> Makefile
RUN echo "USE_PTHREADS = 1" >> Makefile
RUN echo "USE_OPENSSL = 1" >> Makefile
RUN make -j$(nproc)
RUN make install -j$(nproc)
RUN make DESTDIR=${DIST_PATH} install -j$(nproc)
RUN tree ${DIST_PATH}

WORKDIR /usr/local/src/dumptorrent
COPY --from=src-dumptorrent /src .
RUN cmake -B build/ -DCMAKE_CXX_COMPILER=g++ -DCMAKE_C_COMPILER=gcc -DCMAKE_BUILD_TYPE=Release -S .
RUN cmake --build build/ --config Release --parallel $(nproc)
RUN cp build/dumptorrent build/scrapec ${DIST_PATH}/usr/local/bin
RUN tree ${DIST_PATH}

WORKDIR /usr/local/src/unrar
COPY --from=src-unrar /src .
RUN make -j$(nproc) && install -m 755 unrar ${DIST_PATH}/usr/local/bin/unrar

FROM crazymax/alpine-s6:${ALPINE_S6_VERSION}
ARG RUTORRENT_VERSION
LABEL io.appbox.rutorrent.revision="${RUTORRENT_VERSION}"
COPY --from=builder /dist /
COPY --from=src-rutorrent --chown=nobody:nogroup /src /var/www/rutorrent
COPY mobile /var/www/rutorrent/plugins/mobile
RUN chown -R nobody:nogroup /var/www/rutorrent/plugins/mobile
COPY scripts/patch-autodl-rutorrent-html5.py /usr/local/bin/patch-autodl-rutorrent-html5.py
COPY scripts/patch-rutorrent-stable-progress.py /usr/local/bin/patch-rutorrent-stable-progress.py
COPY --chmod=644 scripts/patch-filemanager-module-urls.py /usr/local/bin/patch-filemanager-module-urls.py
COPY --from=src-geoip2-rutorrent --chown=nobody:nogroup /src /var/www/rutorrent/plugins/geoip2
COPY --from=src-mmdb /src /var/mmdb

ENV PYTHONPATH=":/var/www/rutorrent" \
  APP_HOME="/var/www/rutorrent" \
  S6_BEHAVIOUR_IF_STAGE2_FAILS="2" \
  S6_KILL_GRACETIME="3000" \
  TZ="UTC" \
  PUID="1000" \
  PGID="1000"

# increase rmem_max and wmem_max for rTorrent configuration (sysctl may no-op during image build)
RUN echo "net.core.rmem_max = 67108864" >> /etc/sysctl.conf \
  && echo "net.core.wmem_max = 67108864" >> /etc/sysctl.conf \
  && (sysctl -p || true)

# UnRAR is built from current upstream source; DHCP is managed by Docker.
RUN apk --no-cache upgrade && apk --update --no-cache add \
    7zip \
    apache2-utils \
    bash \
    bind-tools \
    curl \
    binutils \
    brotli \
    ca-certificates \
    coreutils \
    dtach \
    ffmpeg \
    findutils \
    grep \
    gzip \
    gcompat \
    libsigc++3 \
    libstdc++ \
    mediainfo \
    ncurses \
    nginx \
    nginx-mod-http-dav-ext \
    nginx-mod-http-geoip2 \
    openssl \
    php85 \
    php85-bcmath \
    php85-ctype \
    php85-curl \
    php85-dom \
    php85-fileinfo \
    php85-fpm \
    php85-mbstring \
    php85-openssl \
    php85-posix \
    php85-session \
    php85-simplexml \
    php85-sockets \
    php85-xml \
    php85-zip \
    python3 \
    py3-pip \
    shadow \
    sox \
    tar \
    tzdata \
    unzip \
    util-linux \
    zip \
  && pip3 install --upgrade --break-system-packages pip \
  && pip3 install --break-system-packages cfscrape cloudscraper \
  && addgroup -g ${PGID} rtorrent \
  && adduser -D -H -u ${PUID} -G rtorrent -s /bin/sh rtorrent \
  && curl --version \
  && rm -rf /tmp/*

# Additional packages required for autodl-irssi (Perl modules + irssi)
RUN apk --update --no-cache add \
    gcc \
    git \
    irssi-perl \
    libxml2-dev \
    make \
    musl-dev \
    perl-app-cpanminus \
    perl-dev \
    perl-net-ssleay \
    sudo \
    wget \
    zlib-dev

RUN cpanm --notest --mirror https://cpan.metacpan.org --mirror-only Archive::Zip HTML::Entities XML::LibXML Digest::SHA JSON JSON::XS

RUN mkdir -p /home/rtorrent \
  && chown rtorrent:rtorrent /home/rtorrent \
  && chmod 775 /home/rtorrent

USER rtorrent

RUN <<'EOT'
set -e
mkdir -p /home/rtorrent/.irssi/scripts/autorun /home/rtorrent/.autodl /home/rtorrent/watch
cd /home/rtorrent/.irssi/scripts
curl -fsSL -o autodl-irssi.zip "https://github.com/autodl-community/autodl-irssi/releases/download/2.6.2/autodl-irssi-v2.6.2.zip"
unzip -o autodl-irssi.zip
rm -f autodl-irssi.zip
PL="$(find /home/rtorrent -maxdepth 5 -name autodl-irssi.pl | head -1)"
test -n "$PL"
AUTORUN="/home/rtorrent/.irssi/scripts/autorun"
if [ "$(dirname "$PL")" != "$AUTORUN" ]; then
  cp "$PL" "$AUTORUN/"
fi
touch /home/rtorrent/.autodl/autodl.cfg
cd /home/rtorrent/.autodl
rm -f autodl2.cfg
if ! grep -q '^load perl' /home/rtorrent/.irssi/startup 2>/dev/null; then
  echo 'load perl' >> /home/rtorrent/.irssi/startup
fi

if [ -f autodl.cfg ]; then
  if grep -sq gui-server-port autodl.cfg && grep -sq gui-server-password autodl.cfg; then
    sed -i "/gui-server-port/ c\\gui-server-port = 36001" autodl.cfg
    sed -i "/gui-server-password/ c\\gui-server-password = 123456789" autodl.cfg
  else
    sed -i '/gui-server-port/ d' autodl.cfg
    sed -i '/gui-server-password/ d' autodl.cfg
    {
      printf '%s\n' '[options]' 'gui-server-port = 36001' 'gui-server-password = 123456789'
      cat autodl.cfg
    } > /tmp/autodl.cfg.new
    mv /tmp/autodl.cfg.new autodl.cfg
  fi
else
  printf '%s\n' '[options]' 'gui-server-port = 36001' 'gui-server-password = 123456789' > autodl.cfg
fi
EOT

USER root

RUN <<'EOT'
set -e
mkdir -p /var/www/rutorrent/plugins/autodl-rutorrent
cd /var/www/rutorrent/plugins/autodl-rutorrent
git init .
git remote add origin https://github.com/autodl-community/autodl-rutorrent.git
git fetch --depth 1 origin ffeebe104cdfe309b96f40ebb574840a877f367c
git checkout --detach FETCH_HEAD
rm -rf .git*
rm -f _conf.php
{
  echo '<?php'
  echo '$autodlPort = 36001;'
  echo '$autodlPassword = "123456789";'
} > conf.php
python3 /usr/local/bin/patch-autodl-rutorrent-html5.py /var/www/rutorrent/plugins/autodl-rutorrent
cd /var/www/rutorrent/plugins
# File manager suite (not shipped in Novik/ruTorrent core; same stack as prior Appbox images)
git clone --depth 1 -b v1.6.0 https://github.com/nelu/rutorrent-filemanager.git filemanager
rm -rf filemanager/.git*
# Versioned module URLs, so browsers load new File Manager modules after an update.
python3 /usr/local/bin/patch-filemanager-module-urls.py filemanager
git clone --depth 1 -b v1.4.0 https://github.com/nelu/rutorrent-filemanager-media.git filemanager-media
rm -rf filemanager-media/.git*
git clone --depth 1 -b v1.5.0 https://github.com/nelu/rutorrent-filemanager-share.git filemanager-share
rm -rf filemanager-share/.git*
# Ratio colours, as shipped by earlier Appbox images.
mkdir ratiocolor
cd ratiocolor
git init .
git remote add origin https://github.com/Gyran/rutorrent-ratiocolor.git
git fetch --depth 1 origin 3ab4962be86d17fb83649b6db44767796ee377de
git checkout --detach FETCH_HEAD
rm -rf .git*
cd ..
chown -R nobody:nogroup autodl-rutorrent filemanager filemanager-media filemanager-share ratiocolor
EOT

RUN apk --update --no-cache del \
    gcc \
    git \
    libxml2-dev \
    make \
    musl-dev \
    perl-app-cpanminus \
    perl-dev \
    wget \
    zlib-dev

COPY rootfs /

# After COPY rootfs /: it writes rootfs/home/rtorrent/.rtorrent.rc and would
# otherwise leave /home/rtorrent and that file owned by root.
RUN chown -R rtorrent:rtorrent /home/rtorrent \
  && chmod 775 /home/rtorrent

COPY scripts/patch-rutorrent-cli-arguments.py /usr/local/bin/patch-rutorrent-cli-arguments.py
RUN python3 /usr/local/bin/patch-rutorrent-cli-arguments.py /var/www/rutorrent \
  && php85 -l /var/www/rutorrent/php/getplugins.php \
  && php85 -l /var/www/rutorrent/php/cli-arguments.php

COPY scripts/patch-ratiocolor.py /usr/local/bin/patch-ratiocolor.py
RUN python3 /usr/local/bin/patch-ratiocolor.py /var/www/rutorrent/plugins/ratiocolor

# ruTorrent's settings dialog must use the working rTorrent 0.16 DHT setter.
RUN python3 /usr/local/bin/patch-rutorrent-dht-port.py /var/www/rutorrent \
  && php85 -l /var/www/rutorrent/php/methods-0.16.0.php

# Allow rTorrent to flush its session before s6 escalates shutdown. This time plus
# S6_KILL_GRACETIME (3 seconds, above) must stay below Docker's 30 seconds.
ENV S6_SERVICES_GRACETIME="25000"

# Appbox: gosu per platform Dockerfile guidance; chmod Appbox-specific scripts.
ARG GOSU_VERSION=1.19
RUN set -eux \
  && arch="$(apk --print-arch)" \
  && case "$arch" in \
       x86_64) gosuArch=amd64 ;; \
       aarch64) gosuArch=arm64 ;; \
       armv7) gosuArch=armhf ;; \
       *) echo "unsupported arch: $arch"; exit 1 ;; \
     esac \
  && curl -fsSL -o /usr/local/bin/gosu "https://github.com/tianon/gosu/releases/download/${GOSU_VERSION}/gosu-${gosuArch}" \
  && chmod +x /usr/local/bin/gosu \
  && gosu nobody true \
  && chmod +x /moduser.sh /etc/cont-init.d/*.sh /usr/local/bin/rtcheck \
    /usr/local/bin/appbox-installed-callback /etc/services.d/appbox-callback/run

VOLUME [ "/data", "/downloads", "/passwd" ]
ENTRYPOINT [ "/init" ]

# Match the previous image behavior: ruTorrent is exposed on 80; XML-RPC/WebDAV stay internal.
EXPOSE 80/tcp

HEALTHCHECK --interval=30s --timeout=20s --start-period=10s \
  CMD /usr/local/bin/healthcheck

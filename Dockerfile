# UNT Robotics website — PHP/Apache application image.
#
# Apache + mod_rewrite is kept so the existing .htaccess routing works unchanged.
#
# php:8.3-apache currently resolves to PHP 8.3.36 — the php2shell RCE fix
# (CVE-2026-109618 / CVE-2026-109619, CVSS 9.2, released 2026-10-21). buildx
# resolves this tag to its current digest on every build, so the floating tag
# picks up the fix (and later 8.3.x security releases). The exact 8.3.36-apache
# tag was avoided: it lagged in multi-arch registry propagation at release and
# broke the CI build with "no match for platform in manifest".
FROM php:8.3-apache

# --- PHP extensions -----------------------------------------------------------
# Only what the codebase actually uses: mysqli/pdo_mysql (DB), gmp (Discord
# ed25519 verify via simplito/elliptic-php), bcmath, intl, zip, mbstring, exif,
# calendar, gettext, opcache. curl/openssl/sodium are already built into the
# official image. gd/imap/soap/mailparse are unused and intentionally omitted.
RUN apt-get update && apt-get install -y --no-install-recommends \
        libicu-dev \
        libgmp-dev \
        libzip-dev \
        libonig-dev \
        git \
        unzip \
    && docker-php-ext-install -j"$(nproc)" \
        mysqli \
        pdo_mysql \
        bcmath \
        gmp \
        intl \
        zip \
        mbstring \
        exif \
        calendar \
        gettext \
        opcache \
    && rm -rf /var/lib/apt/lists/*

# Composer (for the Discord interactions endpoint's ed25519 dependency).
COPY --from=composer:2 /usr/bin/composer /usr/bin/composer

# Production-oriented PHP settings (errors logged, not displayed).
COPY docker/php/zz-untrobotics.ini "$PHP_INI_DIR/conf.d/zz-untrobotics.ini"

# --- Apache -------------------------------------------------------------------
# Enable rewrite + headers + deflate (gzip) and allow .htaccess overrides under
# the docroot. deflate serves the ~48k-line vendor CSS (and all JS/HTML) gzipped
# on the wire automatically — see docker/apache/compression.conf (URW-155).
RUN a2enmod rewrite headers deflate \
    && sed -ri 's!AllowOverride None!AllowOverride All!g' /etc/apache2/apache2.conf \
    && echo "ServerName localhost" >> /etc/apache2/apache2.conf

# Gzip text assets (CSS/JS/HTML/SVG/JSON) on every response.
COPY docker/apache/compression.conf /etc/apache2/conf-enabled/compression.conf

# Deny web access to the directories the app can write to.
COPY docker/apache/writable-dirs.conf /etc/apache2/conf-enabled/writable-dirs.conf

# Pipe the Apache error log to a shared file (for the Discord log-forwarder
# sidecar) AND keep it on stderr (kubectl logs). The server-scope piped logger
# is in error-log.conf; drop the vhost ErrorLog so the vhost inherits it.
COPY docker/apache/error-log.conf /etc/apache2/conf-enabled/error-log.conf
RUN sed -ri '/ErrorLog.*error\.log/d' /etc/apache2/sites-available/000-default.conf \
    && mkdir -p /var/log/forward

WORKDIR /var/www/html
COPY . /var/www/html/

# Use the environment-driven config inside the container. The real (secret)
# template/config.php is excluded from the build context by .dockerignore.
RUN cp template/config.docker.php template/config.php

# Install the Discord endpoint's ed25519 library (declared in composer.json).
RUN composer install --no-dev --no-interaction --prefer-dist \
        --working-dir=api/discord/interactions

# Install the Stripe SDK (declared in api/stripe/composer.json) for Checkout +
# Apple Pay (create-checkout-session.php / webhook.php).
RUN composer install --no-dev --no-interaction --prefer-dist \
        --working-dir=api/stripe

# Install PHPMailer (declared in api/mailer/composer.json) — outbound email()
# in template/top.php sends via SMTP to the self-hosted Postfix relay.
RUN composer install --no-dev --no-interaction --prefer-dist \
        --working-dir=api/mailer

# The webroot is root-owned so Apache cannot modify code. Every directory made
# writable here must also be denied in docker/apache/writable-dirs.conf.
RUN mkdir -p paypal/logs admin/logging api/robots/tunnel-status cron \
    && chown -R root:root /var/www/html \
    && chmod -R u=rwX,go=rX /var/www/html \
    && chown -R www-data:www-data paypal/logs admin/logging api/robots/tunnel-status

EXPOSE 80

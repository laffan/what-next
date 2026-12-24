#!/usr/bin/env bash
# Install or upgrade What Next on Ubuntu or Debian with Apache. Safe to run again after a git pull.
#   sudo server/deploy/install.sh todo.example.com America/Los_Angeles
set -euo pipefail

domain=${1:-}
timezone=${2:-}
source_dir=$(cd "$(dirname "$0")/.." && pwd)
app=/var/www/whatnext
data=/var/lib/whatnext
site=/etc/apache2/sites-available/whatnext.conf

die() { echo "$*" >&2; exit 1; }
[[ $EUID -eq 0 ]] || die "Run this with sudo."
command -v apache2ctl >/dev/null || die "Apache is not installed here. Try: apt install apache2"
if [[ ! -f $app/config.php ]]; then
    [[ $domain =~ ^[a-z0-9-]+(\.[a-z0-9-]+)+$ && -n $timezone ]] || die "Usage: sudo $0 todo.example.com America/Los_Angeles"
fi

# Use mod_php if Apache already has it. Otherwise use PHP-FPM for this site only: adding mod_php would
# change how Apache runs every other site.
fpm=
php=php
if ! apache2ctl -M 2>/dev/null | grep -Eq '^ *php[0-9_]*module'; then
    fpm=1
    # Stay on the PHP that is already here if it is new enough. With a third-party PHP repository the plain
    # "php-*" packages can mean a newer version, which would be installed next to it and become the default.
    if command -v php >/dev/null && php -r 'exit(PHP_VERSION_ID >= 80100 ? 0 : 1);'; then
        php=php$(php -r 'echo PHP_MAJOR_VERSION, ".", PHP_MINOR_VERSION;')
    fi
fi
packages=("$php-cli" "$php-sqlite3" "$php-mbstring" "$php-curl" ${fpm:+"$php-fpm"})
dpkg -s "${packages[@]}" >/dev/null 2>&1 || { apt-get update -q; DEBIAN_FRONTEND=noninteractive apt-get install -y -q "${packages[@]}"; }
php -r 'exit(PHP_VERSION_ID >= 80100 ? 0 : 1);' || die "PHP 8.1 or newer is needed. This is $(php -r 'echo PHP_VERSION;')."
if [[ ! -f $app/config.php ]]; then
    php -r 'exit(in_array($argv[1], timezone_identifiers_list(), true) ? 0 : 1);' "$timezone" || die "Unknown time zone: $timezone"
fi

install -d -m 755 "$app"
install -d -m 700 -o www-data -g www-data "$data" "$data/backups"
rm -rf "$app/src" "$app/public" "$app/bin"
cp -r "$source_dir/src" "$source_dir/public" "$source_dir/bin" "$app/"
chmod -R u=rwX,go=rX "$app/src" "$app/public" "$app/bin"
ln -sf "$app/bin/whatnext" /usr/local/bin/whatnext

if [[ ! -f $app/config.php ]]; then
    cat > "$app/config.php" <<PHP
<?php
return [
    'base_url' => 'https://$domain',
    'timezone' => '$timezone',
    'data_dir' => '$data',
    'mcp_origins' => [],
];
PHP
fi

if [[ ! -f $site ]]; then
    handler=
    if [[ -n $fpm ]]; then
        version=$(php -r 'echo PHP_MAJOR_VERSION, ".", PHP_MINOR_VERSION;')
        a2enmod -q proxy proxy_fcgi >/dev/null
        systemctl enable --now "php$version-fpm" >/dev/null 2>&1 || service "php$version-fpm" start >/dev/null
        handler="
    <FilesMatch \"\.php\$\">
        SetHandler \"proxy:unix:/run/php/php$version-fpm.sock|fcgi://localhost\"
    </FilesMatch>"
    fi
    cat > "$site" <<CONF
<VirtualHost *:80>
    ServerName $domain
    DocumentRoot $app/public
    <Directory $app/public>
        AllowOverride All
        Require all granted
    </Directory>$handler
    ErrorLog \${APACHE_LOG_DIR}/whatnext-error.log
    CustomLog \${APACHE_LOG_DIR}/whatnext-access.log combined
</VirtualHost>
CONF
fi
a2enmod -q rewrite setenvif >/dev/null
a2ensite -q whatnext >/dev/null
apache2ctl configtest 2>&1 | grep -v "fully qualified" || true
systemctl reload apache2 2>/dev/null || apache2ctl graceful

# Fourteen days of backups, taken as the web server's user.
cat > /etc/cron.daily/whatnext-backup <<CRON
#!/bin/sh
rm -f $data/backups/\$(date +%F).sqlite
$app/bin/whatnext backup $data/backups/\$(date +%F).sqlite >/dev/null
find $data/backups -name '*.sqlite' -mtime +14 -delete
CRON
chmod 755 /etc/cron.daily/whatnext-backup

domain=$(sed -n 's#.*base_url.*https\?://\([^:/'"'"']*\).*#\1#p' "$app/config.php" | head -1)
sleep 1
curl -fsSk --noproxy '*' -L --connect-to "$domain:443:127.0.0.1:443" --connect-to "$domain:80:127.0.0.1:80" "http://$domain/" | grep -q "What Next is running" \
    || die "Installed, but Apache is not serving it yet. See /var/log/apache2/whatnext-error.log"

echo "What Next is installed and answering locally."
echo
echo "Still to do, in this order, if you have not already:"
echo "  1. HTTPS:     sudo apt install certbot python3-certbot-apache && sudo certbot --apache -d $domain"
echo "  2. Password:  sudo whatnext password"
echo "  3. Check:     curl https://$domain/"

FROM php:8.3-apache

RUN docker-php-ext-install pdo_mysql \
    && a2enmod headers rewrite

# Increase upload/body size limits for Consent Waiver photos & Snapshot sync payloads
RUN { \
      echo 'post_max_size = 20M'; \
      echo 'upload_max_filesize = 16M'; \
      echo 'memory_limit = 256M'; \
    } > /usr/local/etc/php/conf.d/dojo.ini

# Serve a minimal placeholder at / and mirror shared subfolder hosting at /dojo/ and /dojo/api/
RUN mkdir -p /var/www/dojo-server /var/www/dojo-web \
    && printf '<!doctype html><html><head><meta charset="utf-8"><title>Public Website Placeholder</title></head><body><h1>Public Website Root</h1><p>The Dojo Web app is hosted separately at <a href="/dojo/">/dojo/</a>.</p></body></html>\n' > /var/www/html/index.html \
    && { \
      echo '<Directory /var/www/html>'; \
      echo '    Options -Indexes'; \
      echo '    AllowOverride None'; \
      echo '    Require all granted'; \
      echo '</Directory>'; \
      echo 'RedirectMatch 301 ^/dojo$ /dojo/'; \
      echo 'Alias /dojo/api /var/www/dojo-server/api'; \
      echo 'Alias /dojo /var/www/dojo-web'; \
      echo '<Directory /var/www/dojo-server/api>'; \
      echo '    Options -Indexes'; \
      echo '    AllowOverride None'; \
      echo '    Require all granted'; \
      echo '</Directory>'; \
      echo '<Directory /var/www/dojo-web>'; \
      echo '    Options -Indexes'; \
      echo '    AllowOverride All'; \
      echo '    Require all granted'; \
      echo '    DirectoryIndex index.html'; \
      echo '</Directory>'; \
      echo '<FilesMatch "^(config(\.example)?\.php|dojo_config\.php|Dockerfile|.*\.sql)$">'; \
      echo '    Require all denied'; \
      echo '</FilesMatch>'; \
    } > /etc/apache2/conf-available/dojo-security.conf \
    && a2enconf dojo-security

FROM php:8.3-apache

RUN docker-php-ext-install pdo_mysql \
    && a2enmod headers

# Increase upload/body size limits for Consent Waiver photos & Snapshot sync payloads
RUN { \
      echo 'post_max_size = 20M'; \
      echo 'upload_max_filesize = 16M'; \
      echo 'memory_limit = 256M'; \
    } > /usr/local/etc/php/conf.d/dojo.ini

# Allow .htaccess overrides and prevent direct HTTP reads of server config/schema files
RUN { \
      echo '<Directory /var/www/html>'; \
      echo '    AllowOverride All'; \
      echo '</Directory>'; \
      echo '<FilesMatch "^(config(\.example)?\.php|Dockerfile|.*\.sql)$">'; \
      echo '    Require all denied'; \
      echo '</FilesMatch>'; \
    } > /etc/apache2/conf-available/dojo-security.conf \
    && a2enconf dojo-security

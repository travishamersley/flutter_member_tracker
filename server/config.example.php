<?php
declare(strict_types=1);

/**
 * Example configuration for Dojo & Club Membership Tracker PHP Backend.
 * Copy this file to `server/config.php` and customize for your environment.
 */
return [
    'db_dsn' => getenv('DOJO_DB_DSN') ?: 'mysql:host=127.0.0.1;port=3306;dbname=dojo_tracker;charset=utf8mb4',
    'db_user' => getenv('DOJO_DB_USER') ?: 'dojo_user',
    'db_pass' => getenv('DOJO_DB_PASS') ?: 'change_me',
    'session_ttl_seconds' => 60 * 60 * 24 * 30, // 30 days
    'default_admin' => [
        'id' => 'user_default_admin',
        'username' => getenv('DOJO_ADMIN_USER') ?: 'admin',
        // Default bcrypt hash below corresponds to "password"; replace in production!
        'password_hash' => getenv('DOJO_ADMIN_PASSWORD_HASH')
            ?: '$2y$10$92IXUNpkjO0rOQ5byMi.Ye4oKoEa3Ro9llC/.og/at2.uheWG/igi',
        'email' => getenv('DOJO_ADMIN_EMAIL') ?: 'admin@localhost',
        'display_name' => 'Default Admin',
    ],
];

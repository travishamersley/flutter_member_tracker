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
    'oidc_state_secret' => getenv('DOJO_OIDC_STATE_SECRET') ?: 'change_me_random_hmac_secret',
    'oidc_providers' => [
        'google' => [
            'enabled' => (bool)getenv('DOJO_OIDC_GOOGLE_CLIENT_ID'),
            'label' => 'Google',
            'client_id' => getenv('DOJO_OIDC_GOOGLE_CLIENT_ID') ?: '',
            'client_secret' => getenv('DOJO_OIDC_GOOGLE_CLIENT_SECRET') ?: '',
            'issuer' => 'https://accounts.google.com',
            'authorize_url' => 'https://accounts.google.com/o/oauth2/v2/auth',
            'token_url' => 'https://oauth2.googleapis.com/token',
            'jwks_url' => 'https://www.googleapis.com/oauth2/v3/certs',
            'userinfo_url' => 'https://openidconnect.googleapis.com/v1/userinfo',
            'scopes' => 'openid email profile',
        ],
        'apple' => [
            'enabled' => (bool)getenv('DOJO_OIDC_APPLE_CLIENT_ID'),
            'label' => 'Apple',
            'client_id' => getenv('DOJO_OIDC_APPLE_CLIENT_ID') ?: '',
            'client_secret' => getenv('DOJO_OIDC_APPLE_CLIENT_SECRET') ?: '',
            'issuer' => 'https://appleid.apple.com',
            'authorize_url' => 'https://appleid.apple.com/auth/authorize',
            'token_url' => 'https://appleid.apple.com/auth/token',
            'jwks_url' => 'https://appleid.apple.com/auth/keys',
            'userinfo_url' => '',
            'scopes' => 'name email',
        ],
        'facebook' => [
            'enabled' => (bool)getenv('DOJO_OIDC_FACEBOOK_CLIENT_ID'),
            'label' => 'Facebook',
            'client_id' => getenv('DOJO_OIDC_FACEBOOK_CLIENT_ID') ?: '',
            'client_secret' => getenv('DOJO_OIDC_FACEBOOK_CLIENT_SECRET') ?: '',
            'issuer' => 'https://www.facebook.com',
            'authorize_url' => 'https://www.facebook.com/v19.0/dialog/oauth',
            'token_url' => 'https://graph.facebook.com/v19.0/oauth/access_token',
            'jwks_url' => 'https://limited.facebook.com/.well-known/oauth/openid/jwks/',
            'userinfo_url' => 'https://graph.facebook.com/me?fields=id,name,email',
            'scopes' => 'email public_profile',
        ],
        // Strictly opt-in local simulator (set DOJO_OIDC_DEV_MOCK=1 in local Compose only; keep 0 in production)
        'dev_mock' => [
            'enabled' => filter_var(getenv('DOJO_OIDC_DEV_MOCK') ?: '0', FILTER_VALIDATE_BOOLEAN),
            'label' => 'Dev SSO Simulator',
            'is_mock' => true,
            'authorize_url' => '',
            'token_url' => '',
            'jwks_url' => '',
            'userinfo_url' => '',
            'scopes' => 'openid email profile',
        ],
    ],
];

<?php
declare(strict_types=1);

header('Content-Type: application/json; charset=utf-8');
echo json_encode([
    'ok' => true,
    'service' => 'Dojo & Club Membership Tracker PHP API',
    'endpoints' => [
        '/api/auth.php',
        '/api/oidc.php',
        '/api/sync.php',
        '/api/media.php',
        '/api/users.php',
    ],
]);

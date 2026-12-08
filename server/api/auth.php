<?php
declare(strict_types=1);

/**
 * Authentication endpoint & shared auth helpers for Dojo & Club Membership Tracker.
 *
 * Supported operations:
 * - POST /api/auth.php {"username": "...", "password": "..."}
 *   Authenticates credentials via PDO prepared statements and password_verify,
 *   creates a session token in `user_sessions`, and returns:
 *   {
 *     "token": "<bearer-token>",
 *     "user": {
 *       "id": "...",
 *       "username": "...",
 *       "email": "...",
 *       "displayName": "...",
 *       "roles": ["Admin"],
 *       "linkedMemberIds": []
 *     }
 *   }
 * - POST /api/auth.php {"action": "logout"} (or DELETE /api/auth.php) with Authorization: Bearer <token>
 *   Revokes the active bearer token session.
 * - GET /api/auth.php with Authorization: Bearer <token>
 *   Returns the currently authenticated User Account and its assigned Roles.
 */

function loadAppConfig(): array
{
    $envConfigPath = getenv('DOJO_CONFIG_PATH');
    $candidates = [];
    if (is_string($envConfigPath) && $envConfigPath !== '') {
        $candidates[] = $envConfigPath;
    }
    $candidates[] = dirname(__DIR__, 3) . '/dojo_config.php';
    $candidates[] = dirname(__DIR__, 2) . '/dojo_config.php';
    $candidates[] = __DIR__ . '/../config.php';
    $candidates[] = __DIR__ . '/../config.example.php';

    foreach ($candidates as $path) {
        if (is_file($path)) {
            return require $path;
        }
    }
    return [];
}

function getPdoConnection(?array $config = null): PDO
{
    $cfg = $config ?? loadAppConfig();
    $pdo = new PDO(
        (string)($cfg['db_dsn'] ?? ''),
        (string)($cfg['db_user'] ?? ''),
        (string)($cfg['db_pass'] ?? ''),
        [
            PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
            PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
            PDO::ATTR_EMULATE_PREPARES => false,
        ]
    );
    return $pdo;
}

function ensureDefaultAdminSeeded(PDO $pdo, array $config): void
{
    $roleStmt = $pdo->prepare(
        'INSERT IGNORE INTO roles (id, name, description) VALUES (:id, :name, :description)'
    );
    $roleStmt->execute([
        ':id' => 'role_admin',
        ':name' => 'Admin',
        ':description' => 'Full club administration, attendance, grading, and financial access',
    ]);
    $roleStmt->execute([
        ':id' => 'role_member',
        ':name' => 'Member',
        ':description' => 'Member portal access scoped to linked club members',
    ]);

    $adminCfg = $config['default_admin'] ?? [];
    $adminId = (string)($adminCfg['id'] ?? 'user_default_admin');
    $username = (string)($adminCfg['username'] ?? 'admin');
    $passwordHash = (string)($adminCfg['password_hash'] ?? '');
    $email = (string)($adminCfg['email'] ?? 'admin@localhost');
    $displayName = (string)($adminCfg['display_name'] ?? 'Default Admin');

    if ($username === '' || $passwordHash === '') {
        return;
    }

    $checkStmt = $pdo->prepare('SELECT id FROM users WHERE id = :id OR username = :username LIMIT 1');
    $checkStmt->execute([
        ':id' => $adminId,
        ':username' => $username,
    ]);
    $existing = $checkStmt->fetch();

    if (!$existing) {
        $insertUser = $pdo->prepare(
            'INSERT INTO users (id, username, password_hash, email, display_name)
             VALUES (:id, :username, :password_hash, :email, :display_name)'
        );
        $insertUser->execute([
            ':id' => $adminId,
            ':username' => $username,
            ':password_hash' => $passwordHash,
            ':email' => $email,
            ':display_name' => $displayName,
        ]);

        $insertRole = $pdo->prepare(
            'INSERT IGNORE INTO user_roles (user_id, role_id) VALUES (:user_id, :role_id)'
        );
        $insertRole->execute([
            ':user_id' => $adminId,
            ':role_id' => 'role_admin',
        ]);
    }
}

function fetchUserAccount(PDO $pdo, string $userId): ?array
{
    $userStmt = $pdo->prepare(
        'SELECT id, username, email, display_name FROM users WHERE id = :id LIMIT 1'
    );
    $userStmt->execute([':id' => $userId]);
    $userRow = $userStmt->fetch();
    if (!$userRow) {
        return null;
    }

    $rolesStmt = $pdo->prepare(
        'SELECT r.name
         FROM roles r
         INNER JOIN user_roles ur ON ur.role_id = r.id
         WHERE ur.user_id = :user_id
         ORDER BY r.name ASC'
    );
    $rolesStmt->execute([':user_id' => $userId]);
    $roles = [];
    while ($roleRow = $rolesStmt->fetch()) {
        $roles[] = (string)$roleRow['name'];
    }

    $linkedMemberIds = [];
    try {
        $memberAccessStmt = $pdo->prepare(
            'SELECT member_id FROM user_member_access WHERE user_id = :user_id ORDER BY member_id ASC'
        );
        $memberAccessStmt->execute([':user_id' => $userId]);
        while ($accessRow = $memberAccessStmt->fetch()) {
            $linkedMemberIds[] = (string)$accessRow['member_id'];
        }
    } catch (PDOException $e) {
        // user_member_access table may not be created yet if running before OIDC migration
    }

    return [
        'id' => (string)$userRow['id'],
        'username' => (string)($userRow['username'] ?? ''),
        'email' => $userRow['email'] !== null ? (string)$userRow['email'] : null,
        'displayName' => (string)($userRow['display_name'] ?? ''),
        'roles' => $roles,
        'linkedMemberIds' => $linkedMemberIds,
    ];
}

function extractBearerToken(?array $server = null): ?string
{
    $srv = $server ?? $_SERVER;
    $header = $srv['HTTP_AUTHORIZATION'] ?? $srv['REDIRECT_HTTP_AUTHORIZATION'] ?? '';
    if ($header === '' && function_exists('getallheaders')) {
        $headers = getallheaders();
        if (is_array($headers)) {
            foreach ($headers as $k => $v) {
                if (strcasecmp((string)$k, 'Authorization') === 0) {
                    $header = (string)$v;
                    break;
                }
            }
        }
    }
    if (preg_match('/^Bearer\s+(.+)$/i', trim((string)$header), $matches)) {
        return trim($matches[1]);
    }
    return null;
}

function authenticateBearerToken(PDO $pdo, ?string $token = null): ?array
{
    $rawToken = $token ?? extractBearerToken();
    if ($rawToken === null || $rawToken === '') {
        return null;
    }

    $stmt = $pdo->prepare(
        'SELECT user_id, expires_at FROM user_sessions WHERE token = :token LIMIT 1'
    );
    $stmt->execute([':token' => $rawToken]);
    $session = $stmt->fetch();
    if (!$session) {
        return null;
    }

    $expiresAt = strtotime((string)$session['expires_at']);
    if ($expiresAt !== false && $expiresAt < time()) {
        $del = $pdo->prepare('DELETE FROM user_sessions WHERE token = :token');
        $del->execute([':token' => $rawToken]);
        return null;
    }

    return fetchUserAccount($pdo, (string)$session['user_id']);
}

function issueSessionToken(PDO $pdo, string $userId, int $ttlSeconds = 2592000): string
{
    $token = bin2hex(random_bytes(32));
    $expiresAt = gmdate('Y-m-d H:i:s', time() + $ttlSeconds);

    $stmt = $pdo->prepare(
        'INSERT INTO user_sessions (token, user_id, expires_at) VALUES (:token, :user_id, :expires_at)'
    );
    $stmt->execute([
        ':token' => $token,
        ':user_id' => $userId,
        ':expires_at' => $expiresAt,
    ]);

    return $token;
}

function handleAuthRequest(PDO $pdo, array $config, string $method, array $body, ?string $bearerToken): array
{
    ensureDefaultAdminSeeded($pdo, $config);

    $upperMethod = strtoupper($method);

    if ($upperMethod === 'GET') {
        $user = authenticateBearerToken($pdo, $bearerToken);
        if ($user === null) {
            return [
                'status' => 401,
                'body' => ['error' => 'Unauthorized'],
            ];
        }
        return [
            'status' => 200,
            'body' => ['user' => $user],
        ];
    }

    if ($upperMethod === 'DELETE' || ($upperMethod === 'POST' && ($body['action'] ?? '') === 'logout')) {
        if ($bearerToken !== null && $bearerToken !== '') {
            $stmt = $pdo->prepare('DELETE FROM user_sessions WHERE token = :token');
            $stmt->execute([':token' => $bearerToken]);
        }
        return [
            'status' => 200,
            'body' => ['ok' => true],
        ];
    }

    if ($upperMethod === 'POST') {
        $username = trim((string)($body['username'] ?? ''));
        $password = (string)($body['password'] ?? '');

        if ($username === '' || $password === '') {
            return [
                'status' => 400,
                'body' => ['error' => 'Username and password are required.'],
            ];
        }

        $stmt = $pdo->prepare(
            'SELECT id, username, password_hash FROM users WHERE username = :username OR email = :email LIMIT 1'
        );
        $stmt->execute([
            ':username' => $username,
            ':email' => $username,
        ]);
        $userRow = $stmt->fetch();

        if (
            !$userRow ||
            empty($userRow['password_hash']) ||
            !password_verify($password, (string)$userRow['password_hash'])
        ) {
            return [
                'status' => 401,
                'body' => ['error' => 'Invalid username or password.'],
            ];
        }

        $ttl = (int)($config['session_ttl_seconds'] ?? 2592000);
        $token = issueSessionToken($pdo, (string)$userRow['id'], $ttl);
        $userAccount = fetchUserAccount($pdo, (string)$userRow['id']);

        return [
            'status' => 200,
            'body' => [
                'token' => $token,
                'user' => $userAccount,
            ],
        ];
    }

    return [
        'status' => 405,
        'body' => ['error' => 'Method not allowed.'],
    ];
}

if (realpath($_SERVER['SCRIPT_FILENAME'] ?? '') === __FILE__) {
    header('Content-Type: application/json; charset=utf-8');
    header('Access-Control-Allow-Origin: *');
    header('Access-Control-Allow-Headers: Content-Type, Authorization');
    header('Access-Control-Allow-Methods: GET, POST, DELETE, OPTIONS');

    $method = $_SERVER['REQUEST_METHOD'] ?? 'GET';
    if (strtoupper($method) === 'OPTIONS') {
        http_response_code(204);
        exit;
    }

    try {
        $config = loadAppConfig();
        $pdo = getPdoConnection($config);
        $rawInput = file_get_contents('php://input');
        $decodedBody = is_string($rawInput) && $rawInput !== '' ? json_decode($rawInput, true) : [];
        if (!is_array($decodedBody)) {
            $decodedBody = [];
        }

        $response = handleAuthRequest(
            $pdo,
            $config,
            $method,
            $decodedBody,
            extractBearerToken()
        );
        http_response_code((int)$response['status']);
        echo json_encode($response['body']);
    } catch (Throwable $e) {
        http_response_code(500);
        echo json_encode(['error' => 'Authentication service error']);
    }
}

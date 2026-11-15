<?php
declare(strict_types=1);

/**
 * Admin User Account, Role, and Member Access management endpoint.
 *
 * Supported operations (requires `Authorization: Bearer <token>` with `Admin` role):
 * - GET  /api/users.php
 *   Lists all User Accounts with assigned Roles and linked Member IDs, plus Role catalog.
 * - POST /api/users.php {"userId": "...", "roles": [...], "linkedMemberIds": [...]}
 *   OR   {"action": "create", "username": "...", "password": "...", "email": "...", "displayName": "...", "roles": [...], "linkedMemberIds": [...]}
 *   Updates assigned Roles and `user_member_access` links via PDO prepared statements,
 *   enforcing that the last remaining Admin User Account cannot lose its `Admin` Role.
 */

require_once __DIR__ . '/auth.php';

function handleUsersRequest(PDO $pdo, array $config, string $method, array $body, ?string $bearerToken): array
{
    $actor = authenticateBearerToken($pdo, $bearerToken);
    if ($actor === null) {
        return [
            'status' => 401,
            'body' => ['error' => 'Unauthorized.'],
        ];
    }

    if (!in_array('Admin', $actor['roles'] ?? [], true)) {
        return [
            'status' => 403,
            'body' => ['error' => 'Admin role required to manage user accounts.'],
        ];
    }

    $upperMethod = strtoupper($method);

    if ($upperMethod === 'GET') {
        $usersStmt = $pdo->prepare('SELECT id FROM users ORDER BY display_name ASC, username ASC, id ASC');
        $usersStmt->execute();
        $users = [];
        while ($row = $usersStmt->fetch()) {
            $account = fetchUserAccount($pdo, (string)$row['id']);
            if ($account !== null) {
                $users[] = $account;
            }
        }

        $rolesStmt = $pdo->prepare('SELECT name FROM roles ORDER BY name ASC');
        $rolesStmt->execute();
        $roles = [];
        while ($row = $rolesStmt->fetch()) {
            $roles[] = (string)$row['name'];
        }

        return [
            'status' => 200,
            'body' => [
                'users' => $users,
                'roles' => $roles,
            ],
        ];
    }

    if ($upperMethod === 'POST' || $upperMethod === 'PUT') {
        $action = trim((string)($body['action'] ?? 'update_access'));

        $rolesStmt = $pdo->prepare('SELECT id, name FROM roles');
        $rolesStmt->execute();
        $roleNameToId = [];
        while ($r = $rolesStmt->fetch()) {
            $roleNameToId[(string)$r['name']] = (string)$r['id'];
        }

        if ($action === 'create') {
            $username = trim((string)($body['username'] ?? ''));
            $password = (string)($body['password'] ?? '');
            $email = trim((string)($body['email'] ?? ''));
            $displayName = trim((string)($body['displayName'] ?? $username));
            if ($username === '' || $password === '') {
                return [
                    'status' => 400,
                    'body' => ['error' => 'Username and password are required.'],
                ];
            }

            $userId = 'user_' . bin2hex(random_bytes(12));
            $insertStmt = $pdo->prepare(
                'INSERT INTO users (id, username, password_hash, email, display_name) '
                . 'VALUES (:id, :username, :password_hash, :email, :display_name)'
            );
            $insertStmt->execute([
                ':id' => $userId,
                ':username' => $username,
                ':password_hash' => password_hash($password, PASSWORD_BCRYPT),
                ':email' => $email !== '' ? $email : null,
                ':display_name' => $displayName,
            ]);
        } else {
            $userId = trim((string)($body['userId'] ?? ''));
            if ($userId === '') {
                return [
                    'status' => 400,
                    'body' => ['error' => 'userId is required.'],
                ];
            }
            $existsStmt = $pdo->prepare('SELECT id FROM users WHERE id = :id LIMIT 1');
            $existsStmt->execute([':id' => $userId]);
            if (!$existsStmt->fetch()) {
                return [
                    'status' => 404,
                    'body' => ['error' => 'User account not found.'],
                ];
            }
        }

        $requestedRoleNames = is_array($body['roles'] ?? null)
            ? array_values(array_unique(array_map('strval', $body['roles'])))
            : ['Member'];
        $resolvedRoleIds = [];
        foreach ($requestedRoleNames as $roleName) {
            if (isset($roleNameToId[$roleName])) {
                $resolvedRoleIds[] = $roleNameToId[$roleName];
            }
        }
        if (empty($resolvedRoleIds)) {
            return [
                'status' => 400,
                'body' => ['error' => 'At least one valid Role must be assigned.'],
            ];
        }

        $requestedMemberIds = is_array($body['linkedMemberIds'] ?? null)
            ? array_values(array_unique(array_filter(array_map('strval', $body['linkedMemberIds']), fn($v) => trim($v) !== '')))
            : [];

        // Last-Admin protection check
        if ($action !== 'create' && !in_array('Admin', $requestedRoleNames, true)) {
            $currentTarget = fetchUserAccount($pdo, $userId);
            if ($currentTarget !== null && in_array('Admin', $currentTarget['roles'] ?? [], true)) {
                $otherAdminsStmt = $pdo->prepare(
                    "SELECT COUNT(DISTINCT ur.user_id) AS cnt "
                    . "FROM user_roles ur "
                    . "INNER JOIN roles r ON r.id = ur.role_id "
                    . "WHERE r.name = 'Admin' AND ur.user_id != :uid"
                );
                $otherAdminsStmt->execute([':uid' => $userId]);
                $otherAdminsCount = (int)(($otherAdminsStmt->fetch()['cnt']) ?? 0);
                if ($otherAdminsCount === 0) {
                    return [
                        'status' => 400,
                        'body' => ['error' => 'Cannot remove Admin role from the last remaining Admin user.'],
                    ];
                }
            }
        }

        $startedTx = false;
        if (!$pdo->inTransaction()) {
            $pdo->beginTransaction();
            $startedTx = true;
        }
        try {
            $delRolesStmt = $pdo->prepare('DELETE FROM user_roles WHERE user_id = :uid');
            $delRolesStmt->execute([':uid' => $userId]);

            $insRoleStmt = $pdo->prepare('INSERT INTO user_roles (user_id, role_id) VALUES (:uid, :rid)');
            foreach ($resolvedRoleIds as $rid) {
                $insRoleStmt->execute([
                    ':uid' => $userId,
                    ':rid' => $rid,
                ]);
            }

            $delLinksStmt = $pdo->prepare('DELETE FROM user_member_access WHERE user_id = :uid');
            $delLinksStmt->execute([':uid' => $userId]);

            if (!empty($requestedMemberIds)) {
                $checkMemberStmt = $pdo->prepare('SELECT id FROM members WHERE id = :mid LIMIT 1');
                $insLinkStmt = $pdo->prepare(
                    'INSERT IGNORE INTO user_member_access (user_id, member_id, granted_by) '
                    . 'VALUES (:uid, :mid, :granted_by)'
                );
                foreach ($requestedMemberIds as $mid) {
                    $checkMemberStmt->execute([':mid' => $mid]);
                    if ($checkMemberStmt->fetch()) {
                        $insLinkStmt->execute([
                            ':uid' => $userId,
                            ':mid' => $mid,
                            ':granted_by' => (string)$actor['id'],
                        ]);
                    }
                }
            }

            if ($startedTx) {
                $pdo->commit();
            }
        } catch (Throwable $e) {
            if ($startedTx && $pdo->inTransaction()) {
                $pdo->rollBack();
            }
            throw $e;
        }

        return [
            'status' => 200,
            'body' => ['user' => fetchUserAccount($pdo, $userId)],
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
    header('Access-Control-Allow-Methods: GET, POST, PUT, OPTIONS');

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

        $response = handleUsersRequest(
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
        echo json_encode(['error' => 'User management service error']);
    }
}

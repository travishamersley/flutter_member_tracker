<?php
declare(strict_types=1);

/**
 * PHP-brokered OIDC / OAuth2 authentication & auto-linking endpoint.
 *
 * Supported operations:
 * - GET /api/oidc.php?action=providers
 *   Returns enabled OIDC providers (`google`, `apple`, `facebook`, etc.).
 * - GET /api/oidc.php?action=authorize&provider=<id>&redirect_uri=<uri>
 *   Returns an authorization redirect URL with signed state token.
 * - POST /api/oidc.php {"provider": "google", "code": "...", "redirect_uri": "..."}
 *   OR   {"provider": "google", "id_token": "..."}
 *   Verifies the provider token, finds/creates the User Account with `Member` role,
 *   auto-links matching Member & Family Group records by verified email into
 *   `user_member_access`, issues a session bearer token, and returns `{token, user}`.
 */

require_once __DIR__ . '/auth.php';

function base64UrlDecode(string $input): string
{
    $remainder = strlen($input) % 4;
    if ($remainder !== 0) {
        $input .= str_repeat('=', 4 - $remainder);
    }
    $decoded = base64_decode(strtr($input, '-_', '+/'), true);
    return is_string($decoded) ? $decoded : '';
}

function base64UrlEncode(string $input): string
{
    return rtrim(strtr(base64_encode($input), '+/', '-_'), '=');
}

function defaultOidcHttpRequest(string $method, string $url, array $headers = [], ?string $body = null): array
{
    $headerLines = [];
    foreach ($headers as $k => $v) {
        $headerLines[] = "$k: $v";
    }
    $context = stream_context_create([
        'http' => [
            'method' => strtoupper($method),
            'header' => implode("\r\n", $headerLines),
            'content' => $body ?? '',
            'ignore_errors' => true,
            'timeout' => 15,
        ],
    ]);
    $responseBody = @file_get_contents($url, false, $context);
    $status = 500;
    if (isset($http_response_header) && is_array($http_response_header)) {
        foreach ($http_response_header as $line) {
            if (preg_match('/^HTTP\/\S+\s+(\d{3})/', $line, $m)) {
                $status = (int)$m[1];
            }
        }
    }
    return [
        'status' => $status,
        'body' => is_string($responseBody) ? $responseBody : '',
    ];
}

function encodeDerLength(int $length): string
{
    if ($length < 0x80) {
        return chr($length);
    }
    $bytes = ltrim(pack('N', $length), "\x00");
    return chr(0x80 | strlen($bytes)) . $bytes;
}

function encodeDerSequence(string $data): string
{
    return "\x30" . encodeDerLength(strlen($data)) . $data;
}

function encodeDerInteger(string $rawBytes): string
{
    $trimmed = ltrim($rawBytes, "\x00");
    if ($trimmed === '') {
        $trimmed = "\x00";
    }
    if ((ord($trimmed[0]) & 0x80) !== 0) {
        $trimmed = "\x00" . $trimmed;
    }
    return "\x02" . encodeDerLength(strlen($trimmed)) . $trimmed;
}

function jwkRsaToPem(array $jwk): ?string
{
    if (($jwk['kty'] ?? '') !== 'RSA' || empty($jwk['n']) || empty($jwk['e'])) {
        return null;
    }
    $modulus = base64UrlDecode((string)$jwk['n']);
    $exponent = base64UrlDecode((string)$jwk['e']);
    if ($modulus === '' || $exponent === '') {
        return null;
    }

    $rsaPublicKey = encodeDerSequence(
        encodeDerInteger($modulus) . encodeDerInteger($exponent)
    );
    $bitString = "\x03" . encodeDerLength(strlen($rsaPublicKey) + 1) . "\x00" . $rsaPublicKey;
    $rsaAlgorithmOid = "\x30\x0d\x06\x09\x2a\x86\x48\x86\xf7\x0d\x01\x01\x01\x05\x00";
    $subjectPublicKeyInfo = encodeDerSequence($rsaAlgorithmOid . $bitString);

    return "-----BEGIN PUBLIC KEY-----\n"
        . chunk_split(base64_encode($subjectPublicKeyInfo), 64, "\n")
        . "-----END PUBLIC KEY-----\n";
}

function verifyRs256Jwt(
    string $jwt,
    array $providerCfg,
    callable $httpRequestFn
): array {
    $parts = explode('.', $jwt);
    if (count($parts) !== 3) {
        throw new RuntimeException('Malformed OIDC id_token JWT.');
    }
    [$headerB64, $payloadB64, $sigB64] = $parts;
    $header = json_decode(base64UrlDecode($headerB64), true);
    $claims = json_decode(base64UrlDecode($payloadB64), true);
    $signature = base64UrlDecode($sigB64);

    if (!is_array($header) || !is_array($claims) || $signature === '') {
        throw new RuntimeException('Unable to decode OIDC id_token.');
    }

    $alg = (string)($header['alg'] ?? '');
    if ($alg !== 'RS256') {
        throw new RuntimeException('Unsupported OIDC signing algorithm.');
    }

    $jwksUrl = trim((string)($providerCfg['jwks_url'] ?? ''));
    if ($jwksUrl === '') {
        throw new RuntimeException('Provider jwks_url is not configured.');
    }

    $jwksResp = $httpRequestFn('GET', $jwksUrl, ['Accept' => 'application/json'], null);
    if (($jwksResp['status'] ?? 500) !== 200) {
        throw new RuntimeException('Unable to fetch provider JWKS keys.');
    }
    $jwks = json_decode((string)($jwksResp['body'] ?? ''), true);
    $keys = is_array($jwks['keys'] ?? null) ? $jwks['keys'] : [];

    $kid = $header['kid'] ?? null;
    $verified = false;
    $signingInput = $headerB64 . '.' . $payloadB64;

    foreach ($keys as $jwk) {
        if (!is_array($jwk)) {
            continue;
        }
        if ($kid !== null && isset($jwk['kid']) && $jwk['kid'] !== $kid) {
            continue;
        }
        $pem = jwkRsaToPem($jwk);
        if ($pem === null) {
            continue;
        }
        $ok = openssl_verify($signingInput, $signature, $pem, OPENSSL_ALGO_SHA256);
        if ($ok === 1) {
            $verified = true;
            break;
        }
    }

    if (!$verified) {
        throw new RuntimeException('OIDC id_token signature verification failed.');
    }

    $now = time();
    if (isset($claims['exp']) && (int)$claims['exp'] < ($now - 60)) {
        throw new RuntimeException('OIDC id_token is expired.');
    }

    $expectedClientId = trim((string)($providerCfg['client_id'] ?? ''));
    $aud = $claims['aud'] ?? '';
    $audList = is_array($aud) ? $aud : [$aud];
    if ($expectedClientId !== '' && !in_array($expectedClientId, $audList, true)) {
        throw new RuntimeException('OIDC audience mismatch.');
    }

    $expectedIssuer = rtrim(trim((string)($providerCfg['issuer'] ?? '')), '/');
    $actualIssuer = rtrim(trim((string)($claims['iss'] ?? '')), '/');
    if ($expectedIssuer !== '' && $actualIssuer !== $expectedIssuer) {
        throw new RuntimeException('OIDC issuer mismatch.');
    }

    return $claims;
}

function buildSignedOidcState(array $config, string $providerId): string
{
    $secret = (string)($config['oidc_state_secret'] ?? 'dojo_oidc_default_secret');
    $payload = base64UrlEncode(json_encode([
        'provider' => $providerId,
        'nonce' => bin2hex(random_bytes(12)),
        'iat' => time(),
    ]));
    $sig = base64UrlEncode(hash_hmac('sha256', $payload, $secret, true));
    return $payload . '.' . $sig;
}

function verifySignedOidcState(array $config, string $state, string $providerId): bool
{
    $parts = explode('.', $state);
    if (count($parts) !== 2) {
        return false;
    }
    [$payload, $sig] = $parts;
    $secret = (string)($config['oidc_state_secret'] ?? 'dojo_oidc_default_secret');
    $expectedSig = base64UrlEncode(hash_hmac('sha256', $payload, $secret, true));
    if (!hash_equals($expectedSig, $sig)) {
        return false;
    }
    $decoded = json_decode(base64UrlDecode($payload), true);
    if (!is_array($decoded) || ($decoded['provider'] ?? '') !== $providerId) {
        return false;
    }
    return ((time() - (int)($decoded['iat'] ?? 0)) <= 900);
}

/**
 * Finds active Members whose email matches the verified OIDC email and links BOTH
 * those Member records and every other active Member in their Family Group.
 */
function autoLinkMembersForOidcUser(
    PDO $pdo,
    string $userId,
    ?string $email,
    bool $emailVerified
): array {
    $cleanEmail = trim((string)($email ?? ''));
    if ($cleanEmail === '' || !$emailVerified) {
        return [];
    }

    $matchStmt = $pdo->prepare(
        'SELECT id, family_group_id FROM members '
        . 'WHERE deleted_at IS NULL AND LOWER(TRIM(email)) = LOWER(:email)'
    );
    $matchStmt->execute([':email' => $cleanEmail]);
    $matchedRows = $matchStmt->fetchAll();
    if (empty($matchedRows)) {
        return [];
    }

    $memberIdsToLink = [];
    $familyGroupIds = [];
    foreach ($matchedRows as $row) {
        $memberIdsToLink[(string)$row['id']] = true;
        $fg = trim((string)($row['family_group_id'] ?? ''));
        if ($fg !== '') {
            $familyGroupIds[$fg] = true;
        }
    }

    if (!empty($familyGroupIds)) {
        $famStmt = $pdo->prepare(
            'SELECT id FROM members WHERE deleted_at IS NULL AND family_group_id = :fg'
        );
        foreach (array_keys($familyGroupIds) as $fg) {
            $famStmt->execute([':fg' => $fg]);
            while ($famMember = $famStmt->fetch()) {
                $memberIdsToLink[(string)$famMember['id']] = true;
            }
        }
    }

    $linkStmt = $pdo->prepare(
        'INSERT IGNORE INTO user_member_access (user_id, member_id, granted_by) '
        . 'VALUES (:user_id, :member_id, :granted_by)'
    );
    foreach (array_keys($memberIdsToLink) as $memberId) {
        $linkStmt->execute([
            ':user_id' => $userId,
            ':member_id' => $memberId,
            ':granted_by' => 'oidc_auto_link',
        ]);
    }

    return array_keys($memberIdsToLink);
}

function ensureMemberRoleAssigned(PDO $pdo, string $userId): void
{
    $roleStmt = $pdo->prepare(
        'INSERT IGNORE INTO roles (id, name, description) VALUES (:id, :name, :description)'
    );
    $roleStmt->execute([
        ':id' => 'role_member',
        ':name' => 'Member',
        ':description' => 'Member portal access scoped to linked club members',
    ]);

    $assignStmt = $pdo->prepare(
        'INSERT IGNORE INTO user_roles (user_id, role_id) VALUES (:user_id, :role_id)'
    );
    $assignStmt->execute([
        ':user_id' => $userId,
        ':role_id' => 'role_member',
    ]);
}

function handleOidcRequest(
    PDO $pdo,
    array $config,
    string $method,
    array $query,
    array $body,
    ?callable $httpRequestFn = null
): array {
    $httpFn = $httpRequestFn ?? 'defaultOidcHttpRequest';
    $providersCfg = is_array($config['oidc_providers'] ?? null) ? $config['oidc_providers'] : [];
    $upperMethod = strtoupper($method);
    $action = trim((string)($query['action'] ?? ($body['action'] ?? '')));

    if ($upperMethod === 'GET' && ($action === '' || $action === 'providers')) {
        $enabledProviders = [];
        foreach ($providersCfg as $id => $cfg) {
            if (!is_array($cfg) || empty($cfg['enabled'])) {
                continue;
            }
            $enabledProviders[] = [
                'id' => (string)$id,
                'label' => (string)($cfg['label'] ?? ucfirst((string)$id)),
            ];
        }
        return [
            'status' => 200,
            'body' => ['providers' => $enabledProviders],
        ];
    }

    if ($upperMethod === 'GET' && $action === 'authorize') {
        $providerId = trim((string)($query['provider'] ?? ''));
        $redirectUri = trim((string)($query['redirect_uri'] ?? ''));
        $providerCfg = $providersCfg[$providerId] ?? null;
        if (!is_array($providerCfg) || empty($providerCfg['enabled'])) {
            return [
                'status' => 400,
                'body' => ['error' => 'Unsupported or disabled OIDC provider.'],
            ];
        }
        $state = buildSignedOidcState($config, $providerId);
        $params = http_build_query([
            'client_id' => (string)($providerCfg['client_id'] ?? ''),
            'redirect_uri' => $redirectUri,
            'response_type' => 'code',
            'scope' => (string)($providerCfg['scopes'] ?? 'openid email profile'),
            'state' => $state,
        ]);
        $authorizeBase = (string)($providerCfg['authorize_url'] ?? '');
        $sep = str_contains($authorizeBase, '?') ? '&' : '?';
        return [
            'status' => 200,
            'body' => [
                'provider' => $providerId,
                'state' => $state,
                'authorizeUrl' => $authorizeBase . $sep . $params,
            ],
        ];
    }

    if ($upperMethod === 'POST') {
        $providerId = trim((string)($body['provider'] ?? ''));
        $providerCfg = $providersCfg[$providerId] ?? null;
        if (!is_array($providerCfg) || empty($providerCfg['enabled'])) {
            return [
                'status' => 400,
                'body' => ['error' => 'Unsupported or disabled OIDC provider.'],
            ];
        }

        if (isset($body['state']) && trim((string)$body['state']) !== '') {
            if (!verifySignedOidcState($config, (string)$body['state'], $providerId)) {
                return [
                    'status' => 400,
                    'body' => ['error' => 'Invalid or expired OIDC state parameter.'],
                ];
            }
        }

        $idToken = trim((string)($body['id_token'] ?? ''));
        $accessToken = '';
        $code = trim((string)($body['code'] ?? ''));
        $redirectUri = trim((string)($body['redirect_uri'] ?? ''));

        if ($idToken === '' && $code !== '') {
            $tokenUrl = trim((string)($providerCfg['token_url'] ?? ''));
            if ($tokenUrl === '') {
                return [
                    'status' => 400,
                    'body' => ['error' => 'Provider token_url is not configured.'],
                ];
            }
            $tokenResp = $httpFn(
                'POST',
                $tokenUrl,
                ['Content-Type' => 'application/x-www-form-urlencoded'],
                http_build_query([
                    'grant_type' => 'authorization_code',
                    'code' => $code,
                    'redirect_uri' => $redirectUri,
                    'client_id' => (string)($providerCfg['client_id'] ?? ''),
                    'client_secret' => (string)($providerCfg['client_secret'] ?? ''),
                ])
            );
            if (($tokenResp['status'] ?? 500) !== 200) {
                return [
                    'status' => 401,
                    'body' => ['error' => 'OIDC authorization code exchange failed.'],
                ];
            }
            $tokenJson = json_decode((string)($tokenResp['body'] ?? ''), true);
            $idToken = trim((string)($tokenJson['id_token'] ?? ''));
            $accessToken = trim((string)($tokenJson['access_token'] ?? ''));
        }

        $claims = [];
        try {
            if ($idToken !== '') {
                $claims = verifyRs256Jwt($idToken, $providerCfg, $httpFn);
            } elseif ($accessToken !== '' && !empty($providerCfg['userinfo_url'])) {
                $uiResp = $httpFn(
                    'GET',
                    (string)$providerCfg['userinfo_url'],
                    ['Authorization' => 'Bearer ' . $accessToken],
                    null
                );
                if (($uiResp['status'] ?? 500) !== 200) {
                    throw new RuntimeException('Userinfo lookup failed.');
                }
                $uiData = json_decode((string)($uiResp['body'] ?? ''), true);
                if (!is_array($uiData)) {
                    throw new RuntimeException('Invalid userinfo response.');
                }
                $claims = $uiData;
                if (!isset($claims['sub']) && isset($claims['id'])) {
                    $claims['sub'] = (string)$claims['id'];
                }
                if (!isset($claims['email_verified']) && !empty($claims['email'])) {
                    $claims['email_verified'] = true;
                }
            } else {
                return [
                    'status' => 400,
                    'body' => ['error' => 'OIDC id_token or authorization code is required.'],
                ];
            }
        } catch (Throwable $e) {
            return [
                'status' => 401,
                'body' => ['error' => $e->getMessage()],
            ];
        }

        $subject = trim((string)($claims['sub'] ?? ''));
        if ($subject === '') {
            return [
                'status' => 401,
                'body' => ['error' => 'OIDC token missing subject identifier.'],
            ];
        }

        $email = isset($claims['email']) ? trim((string)$claims['email']) : null;
        $emailVerified = isset($claims['email_verified'])
            ? filter_var($claims['email_verified'], FILTER_VALIDATE_BOOLEAN)
            : ($providerId === 'facebook');
        $displayName = trim((string)($claims['name'] ?? ($email ?? $subject)));

        $findStmt = $pdo->prepare(
            'SELECT id FROM users WHERE oidc_provider = :provider AND oidc_subject = :subject LIMIT 1'
        );
        $findStmt->execute([
            ':provider' => $providerId,
            ':subject' => $subject,
        ]);
        $existingUser = $findStmt->fetch();

        if ($existingUser) {
            $userId = (string)$existingUser['id'];
            $updateStmt = $pdo->prepare(
                'UPDATE users SET email = COALESCE(:email, email), display_name = :display_name WHERE id = :id'
            );
            $updateStmt->execute([
                ':email' => $email !== '' ? $email : null,
                ':display_name' => $displayName,
                ':id' => $userId,
            ]);
        } else {
            $userId = 'user_' . bin2hex(random_bytes(12));
            $usernameBase = ($email !== null && $email !== '') ? $email : ($providerId . '_' . $subject);
            $dupStmt = $pdo->prepare('SELECT id FROM users WHERE username = :username LIMIT 1');
            $dupStmt->execute([':username' => $usernameBase]);
            if ($dupStmt->fetch()) {
                $usernameBase = $usernameBase . '_' . substr(hash('sha256', $providerId . ':' . $subject), 0, 8);
            }

            $insertStmt = $pdo->prepare(
                'INSERT INTO users (id, username, email, display_name, oidc_provider, oidc_subject) '
                . 'VALUES (:id, :username, :email, :display_name, :provider, :subject)'
            );
            $insertStmt->execute([
                ':id' => $userId,
                ':username' => $usernameBase,
                ':email' => $email !== '' ? $email : null,
                ':display_name' => $displayName,
                ':provider' => $providerId,
                ':subject' => $subject,
            ]);
            ensureMemberRoleAssigned($pdo, $userId);
            autoLinkMembersForOidcUser($pdo, $userId, $email, $emailVerified);
        }

        $ttl = (int)($config['session_ttl_seconds'] ?? 2592000);
        $token = issueSessionToken($pdo, $userId, $ttl);
        $userAccount = fetchUserAccount($pdo, $userId);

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
    header('Access-Control-Allow-Methods: GET, POST, OPTIONS');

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

        $response = handleOidcRequest(
            $pdo,
            $config,
            $method,
            $_GET,
            $decodedBody
        );
        http_response_code((int)$response['status']);
        echo json_encode($response['body']);
    } catch (Throwable $e) {
        http_response_code(500);
        echo json_encode(['error' => 'OIDC authentication service error']);
    }
}

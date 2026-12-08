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

function signHmacPayload(array $config, array $payload, bool $includeNonce = false): string
{
    if ($includeNonce) {
        $payload['nonce'] = bin2hex(random_bytes(12));
    }
    $payload['iat'] = time();
    $secret = (string)($config['oidc_state_secret'] ?? 'dojo_oidc_default_secret');
    $encoded = base64UrlEncode(json_encode($payload));
    $sig = base64UrlEncode(hash_hmac('sha256', $encoded, $secret, true));
    return $encoded . '.' . $sig;
}

function verifySignedHmacPayload(array $config, string $token, int $maxAgeSeconds): ?array
{
    $parts = explode('.', $token);
    if (count($parts) !== 2) {
        return null;
    }
    [$encoded, $sig] = $parts;
    $secret = (string)($config['oidc_state_secret'] ?? 'dojo_oidc_default_secret');
    $expectedSig = base64UrlEncode(hash_hmac('sha256', $encoded, $secret, true));
    if (!hash_equals($expectedSig, $sig)) {
        return null;
    }
    $decoded = json_decode(base64UrlDecode($encoded), true);
    if (!is_array($decoded)) {
        return null;
    }
    if ((time() - (int)($decoded['iat'] ?? 0)) > $maxAgeSeconds) {
        return null;
    }
    return $decoded;
}

function buildSignedOidcState(
    array $config,
    string $providerId,
    string $redirectUri = '',
    string $returnTo = ''
): string {
    return signHmacPayload(
        $config,
        [
            'provider' => $providerId,
            'redirect_uri' => $redirectUri,
            'return_to' => $returnTo,
        ],
        true
    );
}

function decodeSignedOidcState(
    array $config,
    string $state,
    ?string $expectedProvider = null
): ?array {
    $decoded = verifySignedHmacPayload($config, $state, 900);
    if ($decoded === null) {
        return null;
    }
    if ($expectedProvider !== null && ($decoded['provider'] ?? '') !== $expectedProvider) {
        return null;
    }
    return $decoded;
}

function verifySignedOidcState(array $config, string $state, string $providerId): bool
{
    return decodeSignedOidcState($config, $state, $providerId) !== null;
}

function extractRequestOriginInfo(array $server = []): array
{
    $https = (!empty($server['HTTPS']) && $server['HTTPS'] !== 'off')
        || strtolower((string)($server['HTTP_X_FORWARDED_PROTO'] ?? '')) === 'https';
    $scheme = $https ? 'https' : 'http';
    $host = trim((string)($server['HTTP_HOST'] ?? ''));
    $scriptName = '/' . ltrim((string)($server['SCRIPT_NAME'] ?? '/api/oidc.php'), '/');
    return [$scheme, $host, $scriptName];
}

function deriveCurrentOidcEndpointUrl(array $server = []): string
{
    [$scheme, $host, $scriptName] = extractRequestOriginInfo($server);
    if ($host !== '') {
        return $scheme . '://' . $host . $scriptName;
    }
    return $scriptName;
}

function deriveSubfolderReturnUrl(?string $requestedReturnTo, array $server = []): string
{
    [$scheme, $host, $scriptName] = extractRequestOriginInfo($server);

    $apiDir = str_replace('\\', '/', dirname($scriptName));
    $appBasePath = str_replace('\\', '/', dirname($apiDir));
    if ($appBasePath === '/' || $appBasePath === '.' || $appBasePath === '\\') {
        $appBasePath = '/';
    } else {
        $appBasePath = '/' . trim($appBasePath, '/') . '/';
    }

    $requested = trim((string)($requestedReturnTo ?? ''));
    if ($requested !== '' && !str_starts_with($requested, '//')) {
        $parsed = parse_url($requested);
        if (is_array($parsed)) {
            $rawScheme = strtolower((string)($parsed['scheme'] ?? ''));
            $allowedScheme = $rawScheme === '' || in_array($rawScheme, ['http', 'https'], true);
            $reqHost = strtolower((string)($parsed['host'] ?? ''));
            $reqPort = isset($parsed['port']) ? ':' . (int)$parsed['port'] : '';
            $reqAuthority = $reqHost . $reqPort;
            $reqPath = (string)($parsed['path'] ?? '/');
            $sameHost = $reqHost === ''
                || ($host !== '' && (strcasecmp($reqAuthority, $host) === 0 || strcasecmp($reqHost, $host) === 0));
            if ($allowedScheme && $sameHost && str_starts_with($reqPath, $appBasePath)) {
                $effectiveScheme = $rawScheme !== '' ? $rawScheme : $scheme;
                if ($reqHost !== '') {
                    return $effectiveScheme . '://' . $reqAuthority . $reqPath;
                }
                return ($host !== '' ? "$scheme://$host" : '') . $reqPath;
            }
        }
    }

    if ($host !== '') {
        return $scheme . '://' . $host . $appBasePath;
    }
    return $appBasePath;
}

function validateMockCallbackUri(string $requestedUri, array $server = []): string
{
    $defaultCallback = deriveCurrentOidcEndpointUrl($server) . '?action=callback&provider=dev_mock';
    $trimmed = trim($requestedUri);
    if ($trimmed === '' || str_starts_with($trimmed, '//')) {
        return $defaultCallback;
    }
    [, $host, $scriptName] = extractRequestOriginInfo($server);
    $parsed = parse_url($trimmed);
    if (!is_array($parsed)) {
        return $defaultCallback;
    }
    $rawScheme = strtolower((string)($parsed['scheme'] ?? ''));
    if ($rawScheme !== '' && !in_array($rawScheme, ['http', 'https'], true)) {
        return $defaultCallback;
    }
    $reqHost = strtolower((string)($parsed['host'] ?? ''));
    $reqPort = isset($parsed['port']) ? ':' . (int)$parsed['port'] : '';
    $reqAuthority = $reqHost . $reqPort;
    $sameHost = $reqHost === ''
        || ($host !== '' && (strcasecmp($reqAuthority, $host) === 0 || strcasecmp($reqHost, $host) === 0));
    $reqPath = (string)($parsed['path'] ?? '');
    if ($sameHost && $reqPath === $scriptName) {
        return $trimmed;
    }
    return $defaultCallback;
}

function ensureOidcTicketsTable(PDO $pdo): void
{
    $pdo->exec(
        'CREATE TABLE IF NOT EXISTS oidc_tickets ('
        . 'ticket VARCHAR(128) NOT NULL PRIMARY KEY, '
        . 'user_id VARCHAR(64) NOT NULL, '
        . 'expires_at DATETIME NOT NULL, '
        . 'created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP, '
        . 'KEY idx_oidc_tickets_expires (expires_at), '
        . 'CONSTRAINT fk_oidc_tickets_user FOREIGN KEY (user_id) REFERENCES users (id) ON DELETE CASCADE'
        . ') ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci'
    );
}

function issueOidcTicket(PDO $pdo, string $userId, int $ttlSeconds = 120): string
{
    ensureOidcTicketsTable($pdo);
    $pdo->exec('DELETE FROM oidc_tickets WHERE expires_at <= UTC_TIMESTAMP()');

    $ticket = bin2hex(random_bytes(32));
    $expiresAt = gmdate('Y-m-d H:i:s', time() + $ttlSeconds);
    $stmt = $pdo->prepare(
        'INSERT INTO oidc_tickets (ticket, user_id, expires_at) VALUES (:ticket, :user_id, :expires_at)'
    );
    $stmt->execute([
        ':ticket' => $ticket,
        ':user_id' => $userId,
        ':expires_at' => $expiresAt,
    ]);
    return $ticket;
}

function consumeOidcTicket(PDO $pdo, string $ticket): ?string
{
    ensureOidcTicketsTable($pdo);
    $cleanTicket = trim($ticket);
    if ($cleanTicket === '') {
        return null;
    }
    $pdo->beginTransaction();
    try {
        $stmt = $pdo->prepare(
            'SELECT user_id FROM oidc_tickets WHERE ticket = :ticket AND expires_at > UTC_TIMESTAMP() LIMIT 1 FOR UPDATE'
        );
        $stmt->execute([':ticket' => $cleanTicket]);
        $row = $stmt->fetch();

        $delStmt = $pdo->prepare('DELETE FROM oidc_tickets WHERE ticket = :ticket');
        $delStmt->execute([':ticket' => $cleanTicket]);
        $pdo->commit();

        return $row ? (string)$row['user_id'] : null;
    } catch (Throwable $e) {
        if ($pdo->inTransaction()) {
            $pdo->rollBack();
        }
        throw $e;
    }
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

function buildSignedMockGrant(array $config, string $email, string $displayName, string $subject): string
{
    return 'mock:' . signHmacPayload(
        $config,
        [
            'sub' => $subject,
            'email' => $email,
            'email_verified' => true,
            'name' => $displayName,
        ]
    );
}

function verifySignedMockGrant(array $config, string $code): array
{
    if (!str_starts_with($code, 'mock:')) {
        throw new RuntimeException('Invalid dev_mock grant code.');
    }
    $claims = verifySignedHmacPayload($config, substr($code, 5), 600);
    if ($claims === null) {
        throw new RuntimeException('Invalid or expired dev_mock grant.');
    }
    return $claims;
}

function buildAuthSessionResponse(PDO $pdo, array $config, string $userId): array
{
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

function exchangeOidcClaimsFromParams(
    array $config,
    array $providerCfg,
    string $providerId,
    array $params,
    callable $httpFn
): array {
    $idToken = trim((string)($params['id_token'] ?? ''));
    $code = trim((string)($params['code'] ?? ''));
    $redirectUri = trim((string)($params['redirect_uri'] ?? ''));
    $accessToken = '';

    if (!empty($providerCfg['is_mock']) && !empty($providerCfg['enabled']) && $code !== '') {
        return verifySignedMockGrant($config, $code);
    }

    if ($idToken === '' && $code !== '') {
        $tokenUrl = trim((string)($providerCfg['token_url'] ?? ''));
        if ($tokenUrl === '') {
            throw new RuntimeException('Provider token_url is not configured.');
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
            throw new RuntimeException('OIDC authorization code exchange failed.');
        }
        $tokenJson = json_decode((string)($tokenResp['body'] ?? ''), true);
        $idToken = trim((string)($tokenJson['id_token'] ?? ''));
        $accessToken = trim((string)($tokenJson['access_token'] ?? ''));
    }

    $claims = [];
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
        throw new RuntimeException('OIDC id_token or authorization code is required.');
    }

    if (empty($claims['name']) && !empty($params['user'])) {
        $appleUser = is_array($params['user'])
            ? $params['user']
            : json_decode((string)$params['user'], true);
        if (is_array($appleUser) && is_array($appleUser['name'] ?? null)) {
            $fullName = trim(
                (string)($appleUser['name']['firstName'] ?? '')
                . ' '
                . (string)($appleUser['name']['lastName'] ?? '')
            );
            if ($fullName !== '') {
                $claims['name'] = $fullName;
            }
        }
    }

    return $claims;
}

function resolveOidcUserAccount(
    PDO $pdo,
    string $providerId,
    array $claims
): string {
    $subject = trim((string)($claims['sub'] ?? ''));
    if ($subject === '') {
        throw new RuntimeException('OIDC token missing subject identifier.');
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
        return $userId;
    }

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
    return $userId;
}

function handleOidcRequest(
    PDO $pdo,
    array $config,
    string $method,
    array $query,
    array $body,
    ?callable $httpRequestFn = null,
    array $server = []
): array {
    $httpFn = $httpRequestFn ?? 'defaultOidcHttpRequest';
    $providersCfg = is_array($config['oidc_providers'] ?? null) ? $config['oidc_providers'] : [];
    $upperMethod = strtoupper($method);
    $params = array_merge($query, $body);
    $action = trim((string)($params['action'] ?? ''));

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
        $returnTo = trim((string)($query['return_to'] ?? ''));
        $providerCfg = $providersCfg[$providerId] ?? null;
        if (!is_array($providerCfg) || empty($providerCfg['enabled'])) {
            return [
                'status' => 400,
                'body' => ['error' => 'Unsupported or disabled OIDC provider.'],
            ];
        }
        if (!empty($providerCfg['is_mock'])) {
            $safeRedirect = validateMockCallbackUri($redirectUri, $server);
            $state = buildSignedOidcState($config, $providerId, $safeRedirect, $returnTo);
            $mockEndpoint = deriveCurrentOidcEndpointUrl($server);
            $sep = str_contains($mockEndpoint, '?') ? '&' : '?';
            return [
                'status' => 200,
                'body' => [
                    'provider' => $providerId,
                    'state' => $state,
                    'authorizeUrl' => $mockEndpoint . $sep . http_build_query([
                        'action' => 'mock_login',
                        'state' => $state,
                    ]),
                ],
            ];
        }

        $state = buildSignedOidcState($config, $providerId, $redirectUri, $returnTo);

        $authParams = [
            'client_id' => (string)($providerCfg['client_id'] ?? ''),
            'redirect_uri' => $redirectUri,
            'response_type' => 'code',
            'scope' => (string)($providerCfg['scopes'] ?? 'openid email profile'),
            'state' => $state,
        ];
        if ($providerId === 'apple') {
            $authParams['response_mode'] = 'form_post';
        }
        $authorizeBase = (string)($providerCfg['authorize_url'] ?? '');
        $sep = str_contains($authorizeBase, '?') ? '&' : '?';
        return [
            'status' => 200,
            'body' => [
                'provider' => $providerId,
                'state' => $state,
                'authorizeUrl' => $authorizeBase . $sep . http_build_query($authParams),
            ],
        ];
    }

    if ($upperMethod === 'GET' && $action === 'mock_login') {
        $mockCfg = $providersCfg['dev_mock'] ?? null;
        if (!is_array($mockCfg) || empty($mockCfg['enabled']) || empty($mockCfg['is_mock'])) {
            return [
                'status' => 404,
                'body' => ['error' => 'Dev OIDC simulator is disabled.'],
            ];
        }
        $state = trim((string)($query['state'] ?? ''));
        $statePayload = decodeSignedOidcState($config, $state, 'dev_mock');
        if ($statePayload === null) {
            return [
                'status' => 400,
                'body' => ['error' => 'Invalid or expired simulator state.'],
            ];
        }
        $redirectUri = validateMockCallbackUri(
            (string)($statePayload['redirect_uri'] ?? ($query['redirect_uri'] ?? '')),
            $server
        );
        $customEmail = trim((string)($query['email'] ?? ''));
        if ($customEmail !== '') {
            $displayName = trim((string)($query['name'] ?? $customEmail));
            $sub = 'mock_' . substr(hash('sha256', strtolower($customEmail)), 0, 16);
            $code = buildSignedMockGrant($config, $customEmail, $displayName, $sub);
            $sep = str_contains($redirectUri, '?') ? '&' : '?';
            return [
                'status' => 302,
                'redirect' => $redirectUri . $sep . http_build_query([
                    'code' => $code,
                    'state' => $state,
                ]),
            ];
        }

        $memberCode = buildSignedMockGrant($config, 'member@localhost', 'Demo Club Member', 'mock_demo_member');
        $sep = str_contains($redirectUri, '?') ? '&' : '?';
        $memberUrl = htmlspecialchars(
            $redirectUri . $sep . http_build_query(['code' => $memberCode, 'state' => $state]),
            ENT_QUOTES,
            'UTF-8'
        );
        $actionSelf = htmlspecialchars(deriveCurrentOidcEndpointUrl($server), ENT_QUOTES, 'UTF-8');
        $stateEsc = htmlspecialchars($state, ENT_QUOTES, 'UTF-8');
        $html = <<<HTML
<!doctype html>
<html>
<head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Dev SSO Simulator</title></head>
<body style="font-family:sans-serif;max-width:460px;margin:40px auto;padding:16px">
  <h2>Dev SSO Simulator (Local Only)</h2>
  <p>Simulate returning from an OIDC provider into the Dojo app callback.</p>
  <p><a href="{$memberUrl}" style="display:inline-block;padding:10px 16px;background:#1976d2;color:#fff;text-decoration:none;border-radius:4px">Continue as Demo Club Member (member@localhost)</a></p>
  <hr style="margin:20px 0">
  <form method="GET" action="{$actionSelf}">
    <input type="hidden" name="action" value="mock_login">
    <input type="hidden" name="state" value="{$stateEsc}">
    <label>Or sign in with custom email:<br>
      <input type="email" name="email" placeholder="student@yoseikan.com.au" required style="width:100%;padding:8px;margin:6px 0">
    </label>
    <label>Display Name:<br>
      <input type="text" name="name" placeholder="Test Student" style="width:100%;padding:8px;margin:6px 0">
    </label>
    <button type="submit" style="padding:8px 14px">Simulate OIDC Sign In</button>
  </form>
</body>
</html>
HTML;
        return [
            'status' => 200,
            'contentType' => 'text/html; charset=utf-8',
            'rawBody' => $html,
        ];
    }

    if ($action === 'callback' && ($upperMethod === 'GET' || $upperMethod === 'POST')) {
        $state = trim((string)($params['state'] ?? ''));
        $requestedProvider = trim((string)($params['provider'] ?? ''));
        $statePayload = $state !== ''
            ? decodeSignedOidcState($config, $state, $requestedProvider !== '' ? $requestedProvider : null)
            : null;
        $returnBase = deriveSubfolderReturnUrl(
            is_array($statePayload) ? ($statePayload['return_to'] ?? null) : null,
            $server
        );

        if ($statePayload === null) {
            return [
                'status' => 302,
                'redirect' => $returnBase . '#oidc_error=' . rawurlencode('Invalid or expired sign-in state.'),
            ];
        }

        $providerError = trim((string)($params['error_description'] ?? ($params['error'] ?? '')));
        if ($providerError !== '') {
            return [
                'status' => 302,
                'redirect' => $returnBase . '#oidc_error=' . rawurlencode($providerError),
            ];
        }

        $providerId = (string)($statePayload['provider'] ?? $requestedProvider);
        $providerCfg = $providersCfg[$providerId] ?? null;
        if (!is_array($providerCfg) || empty($providerCfg['enabled'])) {
            return [
                'status' => 302,
                'redirect' => $returnBase . '#oidc_error=' . rawurlencode('Unsupported or disabled OIDC provider.'),
            ];
        }

        if (trim((string)($params['redirect_uri'] ?? '')) === '' && !empty($statePayload['redirect_uri'])) {
            $params['redirect_uri'] = (string)$statePayload['redirect_uri'];
        }

        try {
            $claims = exchangeOidcClaimsFromParams($config, $providerCfg, $providerId, $params, $httpFn);
            $userId = resolveOidcUserAccount($pdo, $providerId, $claims);
            $ticket = issueOidcTicket($pdo, $userId, 120);
            return [
                'status' => 302,
                'redirect' => $returnBase . '#oidc_ticket=' . rawurlencode($ticket),
            ];
        } catch (Throwable $e) {
            return [
                'status' => 302,
                'redirect' => $returnBase . '#oidc_error=' . rawurlencode($e->getMessage()),
            ];
        }
    }

    if ($upperMethod === 'POST' && $action === 'exchange_ticket') {
        $ticket = trim((string)($body['ticket'] ?? ''));
        $userId = consumeOidcTicket($pdo, $ticket);
        if ($userId === null) {
            return [
                'status' => 401,
                'body' => ['error' => 'Invalid or expired OIDC sign-in ticket.'],
            ];
        }
        return buildAuthSessionResponse($pdo, $config, $userId);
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

        try {
            $claims = exchangeOidcClaimsFromParams($config, $providerCfg, $providerId, $body, $httpFn);
            $userId = resolveOidcUserAccount($pdo, $providerId, $claims);
        } catch (Throwable $e) {
            return [
                'status' => 401,
                'body' => ['error' => $e->getMessage()],
            ];
        }

        return buildAuthSessionResponse($pdo, $config, $userId);
    }

    return [
        'status' => 405,
        'body' => ['error' => 'Method not allowed.'],
    ];
}

if (realpath($_SERVER['SCRIPT_FILENAME'] ?? '') === __FILE__) {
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
        if (!empty($_POST)) {
            $decodedBody = array_merge($_POST, $decodedBody);
        }

        $response = handleOidcRequest(
            $pdo,
            $config,
            $method,
            $_GET,
            $decodedBody,
            null,
            $_SERVER
        );
        if (!empty($response['redirect'])) {
            header('Location: ' . (string)$response['redirect'], true, 302);
            exit;
        }
        $contentType = (string)($response['contentType'] ?? 'application/json; charset=utf-8');
        header('Content-Type: ' . $contentType);
        http_response_code((int)$response['status']);
        if (isset($response['rawBody'])) {
            echo (string)$response['rawBody'];
        } else {
            echo json_encode($response['body']);
        }
    } catch (Throwable $e) {
        header('Content-Type: application/json; charset=utf-8');
        http_response_code(500);
        echo json_encode(['error' => 'OIDC authentication service error']);
    }
}

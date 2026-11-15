<?php
declare(strict_types=1);

/**
 * Consent Waiver binary media storage endpoint (`member_media` LONGBLOB).
 *
 * Supported operations (with `Authorization: Bearer <token>`):
 * - GET /api/media.php?member_id=<id>&kind=<signature|photo>
 *   Streams binary image bytes for the specified Member media asset.
 * - POST /api/media.php?member_id=<id>&kind=<signature|photo>
 *   Stores binary image bytes (raw body, multipart `file`, or JSON `dataBase64`) in MySQL LONGBLOB.
 * - DELETE /api/media.php?member_id=<id>&kind=<signature|photo>
 *   Soft-deletes the Member media record.
 */

require_once __DIR__ . '/auth.php';

function canAccessMemberMedia(array $user, string $memberId): bool
{
    $roles = $user['roles'] ?? [];
    if (in_array('Admin', $roles, true)) {
        return true;
    }
    $linked = $user['linkedMemberIds'] ?? [];
    return in_array($memberId, $linked, true);
}

function defaultMimeTypeForKind(string $kind): string
{
    return $kind === 'photo' ? 'image/jpeg' : 'image/png';
}

function resolveIncomingMediaPayload(
    string $kind,
    ?string $rawBody,
    array $headers,
    array $uploadedFiles
): array {
    $lowerHeaders = [];
    foreach ($headers as $k => $v) {
        $lowerHeaders[strtolower((string)$k)] = (string)$v;
    }

    if (isset($uploadedFiles['file']['tmp_name']) && is_uploaded_file($uploadedFiles['file']['tmp_name'])) {
        $bytes = file_get_contents($uploadedFiles['file']['tmp_name']);
        $mime = trim((string)($uploadedFiles['file']['type'] ?? ''));
        return [
            'bytes' => is_string($bytes) ? $bytes : '',
            'mimeType' => $mime !== '' ? $mime : defaultMimeTypeForKind($kind),
        ];
    }

    $contentType = trim(explode(';', $lowerHeaders['content-type'] ?? '')[0]);
    if ($contentType === 'application/json' && is_string($rawBody) && $rawBody !== '') {
        $decoded = json_decode($rawBody, true);
        if (is_array($decoded) && isset($decoded['dataBase64'])) {
            $bytes = base64_decode((string)$decoded['dataBase64'], true);
            $mime = trim((string)($decoded['mimeType'] ?? ''));
            return [
                'bytes' => is_string($bytes) ? $bytes : '',
                'mimeType' => $mime !== '' ? $mime : defaultMimeTypeForKind($kind),
            ];
        }
    }

    $mimeType = $contentType !== '' && $contentType !== 'application/octet-stream'
        ? $contentType
        : trim((string)($lowerHeaders['x-mime-type'] ?? ''));
    if ($mimeType === '') {
        $mimeType = defaultMimeTypeForKind($kind);
    }

    return [
        'bytes' => $rawBody ?? '',
        'mimeType' => $mimeType,
    ];
}

function handleMediaRequest(
    PDO $pdo,
    array $config,
    string $method,
    array $query,
    ?string $rawBody,
    array $headers,
    ?string $bearerToken,
    array $uploadedFiles = []
): array {
    $user = authenticateBearerToken($pdo, $bearerToken);
    if ($user === null) {
        return [
            'status' => 401,
            'isBinary' => false,
            'headers' => [],
            'body' => ['error' => 'Unauthorized.'],
        ];
    }

    $memberId = trim((string)($query['member_id'] ?? ''));
    $kind = trim((string)($query['kind'] ?? ''));
    if ($memberId === '' || !in_array($kind, ['signature', 'photo'], true)) {
        return [
            'status' => 400,
            'isBinary' => false,
            'headers' => [],
            'body' => ['error' => 'Valid member_id and kind (signature|photo) are required.'],
        ];
    }

    if (!canAccessMemberMedia($user, $memberId)) {
        return [
            'status' => 403,
            'isBinary' => false,
            'headers' => [],
            'body' => ['error' => 'Forbidden for this member.'],
        ];
    }

    $upperMethod = strtoupper($method);

    if ($upperMethod === 'GET') {
        $stmt = $pdo->prepare(
            'SELECT mime_type, data, byte_size, updated_at '
            . 'FROM member_media WHERE member_id = :member_id AND kind = :kind AND deleted_at IS NULL LIMIT 1'
        );
        $stmt->execute([
            ':member_id' => $memberId,
            ':kind' => $kind,
        ]);
        $row = $stmt->fetch();
        if (!$row) {
            return [
                'status' => 404,
                'isBinary' => false,
                'headers' => [],
                'body' => ['error' => 'Media not found.'],
            ];
        }

        $bytes = is_resource($row['data']) ? stream_get_contents($row['data']) : (string)$row['data'];
        $mimeType = (string)($row['mime_type'] ?? defaultMimeTypeForKind($kind));
        return [
            'status' => 200,
            'isBinary' => true,
            'headers' => [
                'Content-Type' => $mimeType,
                'Content-Length' => (string)strlen($bytes),
                'Cache-Control' => 'private, max-age=300',
            ],
            'body' => $bytes,
        ];
    }

    if ($upperMethod === 'POST' || $upperMethod === 'PUT') {
        $memberStmt = $pdo->prepare('SELECT id FROM members WHERE id = :id LIMIT 1');
        $memberStmt->execute([':id' => $memberId]);
        if (!$memberStmt->fetch()) {
            return [
                'status' => 404,
                'isBinary' => false,
                'headers' => [],
                'body' => ['error' => 'Member not found.'],
            ];
        }

        $payload = resolveIncomingMediaPayload($kind, $rawBody, $headers, $uploadedFiles);
        $bytes = (string)$payload['bytes'];
        $mimeType = (string)$payload['mimeType'];
        $byteSize = strlen($bytes);

        if ($byteSize === 0) {
            return [
                'status' => 400,
                'isBinary' => false,
                'headers' => [],
                'body' => ['error' => 'Media payload cannot be empty.'],
            ];
        }
        if ($byteSize > 10 * 1024 * 1024) {
            return [
                'status' => 413,
                'isBinary' => false,
                'headers' => [],
                'body' => ['error' => 'Media payload exceeds 10 MB limit.'],
            ];
        }

        $nowSql = (new DateTimeImmutable('now', new DateTimeZone('UTC')))->format('Y-m-d H:i:s.u');
        $mediaId = substr(hash('sha256', $memberId . ':' . $kind), 0, 64);

        $upsertStmt = $pdo->prepare(
            'INSERT INTO member_media (id, member_id, kind, mime_type, data, byte_size, updated_at, deleted_at) '
            . 'VALUES (:id, :member_id, :kind, :mime_type, :data, :byte_size, :updated_at, NULL) '
            . 'ON DUPLICATE KEY UPDATE '
            . 'mime_type = VALUES(mime_type), data = VALUES(data), byte_size = VALUES(byte_size), '
            . 'updated_at = VALUES(updated_at), deleted_at = NULL'
        );
        $upsertStmt->bindValue(':id', $mediaId, PDO::PARAM_STR);
        $upsertStmt->bindValue(':member_id', $memberId, PDO::PARAM_STR);
        $upsertStmt->bindValue(':kind', $kind, PDO::PARAM_STR);
        $upsertStmt->bindValue(':mime_type', $mimeType, PDO::PARAM_STR);
        $upsertStmt->bindValue(':data', $bytes, PDO::PARAM_LOB);
        $upsertStmt->bindValue(':byte_size', $byteSize, PDO::PARAM_INT);
        $upsertStmt->bindValue(':updated_at', $nowSql, PDO::PARAM_STR);
        $upsertStmt->execute();

        return [
            'status' => 200,
            'isBinary' => false,
            'headers' => [],
            'body' => [
                'ok' => true,
                'memberId' => $memberId,
                'kind' => $kind,
                'mimeType' => $mimeType,
                'byteSize' => $byteSize,
            ],
        ];
    }

    if ($upperMethod === 'DELETE') {
        $nowSql = (new DateTimeImmutable('now', new DateTimeZone('UTC')))->format('Y-m-d H:i:s.u');
        $stmt = $pdo->prepare(
            'UPDATE member_media SET deleted_at = :deleted_at, updated_at = :updated_at '
            . 'WHERE member_id = :member_id AND kind = :kind'
        );
        $stmt->execute([
            ':deleted_at' => $nowSql,
            ':updated_at' => $nowSql,
            ':member_id' => $memberId,
            ':kind' => $kind,
        ]);

        return [
            'status' => 200,
            'isBinary' => false,
            'headers' => [],
            'body' => ['ok' => true],
        ];
    }

    return [
        'status' => 405,
        'isBinary' => false,
        'headers' => [],
        'body' => ['error' => 'Method not allowed.'],
    ];
}

if (realpath($_SERVER['SCRIPT_FILENAME'] ?? '') === __FILE__) {
    header('Access-Control-Allow-Origin: *');
    header('Access-Control-Allow-Headers: Content-Type, Authorization, X-Mime-Type');
    header('Access-Control-Allow-Methods: GET, POST, PUT, DELETE, OPTIONS');

    $method = $_SERVER['REQUEST_METHOD'] ?? 'GET';
    if (strtoupper($method) === 'OPTIONS') {
        http_response_code(204);
        exit;
    }

    try {
        $config = loadAppConfig();
        $pdo = getPdoConnection($config);
        $headers = function_exists('getallheaders') ? (getallheaders() ?: []) : [];
        if (!isset($headers['Content-Type']) && isset($_SERVER['CONTENT_TYPE'])) {
            $headers['Content-Type'] = $_SERVER['CONTENT_TYPE'];
        }
        $rawBody = file_get_contents('php://input');
        $response = handleMediaRequest(
            $pdo,
            $config,
            $method,
            $_GET,
            is_string($rawBody) ? $rawBody : null,
            $headers,
            extractBearerToken(),
            $_FILES
        );

        http_response_code((int)$response['status']);
        if (!empty($response['isBinary'])) {
            foreach ($response['headers'] as $name => $value) {
                header("$name: $value");
            }
            echo $response['body'];
        } else {
            header('Content-Type: application/json; charset=utf-8');
            echo json_encode($response['body']);
        }
    } catch (Throwable $e) {
        header('Content-Type: application/json; charset=utf-8');
        http_response_code(500);
        echo json_encode(['error' => 'Media service error']);
    }
}

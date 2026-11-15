<?php
declare(strict_types=1);

/**
 * Normalized Club Snapshot synchronization endpoint.
 *
 * Supported operations (with `Authorization: Bearer <token>`):
 * - GET  /api/sync.php
 *   Returns the authoritative Club Snapshot assembled from normalized MySQL tables.
 * - POST /api/sync.php
 *   Idempotently merges the client's Club Snapshot into MySQL inside a transaction
 *   using per-record `updatedAt` / `deletedAt` conflict resolution, then returns the
 *   authoritative merged Club Snapshot.
 */

require_once __DIR__ . '/auth.php';

function parseIsoTimestamp(?string $value): ?DateTimeImmutable
{
    if ($value === null) {
        return null;
    }
    $trimmed = trim($value);
    if ($trimmed === '' || $trimmed === 'null') {
        return null;
    }
    try {
        return (new DateTimeImmutable($trimmed))->setTimezone(new DateTimeZone('UTC'));
    } catch (Throwable $e) {
        return null;
    }
}

function toSqlDateTime(?string $isoValue, ?DateTimeImmutable $fallback = null): ?string
{
    $dt = parseIsoTimestamp($isoValue) ?? $fallback;
    if ($dt === null) {
        return null;
    }
    return $dt->setTimezone(new DateTimeZone('UTC'))->format('Y-m-d H:i:s.u');
}

function fromSqlDateTime(?string $sqlValue): ?string
{
    if ($sqlValue === null) {
        return null;
    }
    $trimmed = trim($sqlValue);
    if ($trimmed === '') {
        return null;
    }
    $dt = DateTimeImmutable::createFromFormat('Y-m-d H:i:s.u', $trimmed, new DateTimeZone('UTC'));
    if ($dt === false) {
        $dt = DateTimeImmutable::createFromFormat('Y-m-d H:i:s', $trimmed, new DateTimeZone('UTC'));
    }
    if ($dt === false) {
        $dt = parseIsoTimestamp($trimmed);
    }
    if ($dt === null || $dt === false) {
        return null;
    }
    return $dt->setTimezone(new DateTimeZone('UTC'))->format('Y-m-d\TH:i:s.u\Z');
}

function nowUtcDateTime(): DateTimeImmutable
{
    return new DateTimeImmutable('now', new DateTimeZone('UTC'));
}

/**
 * Matches ClubArchiveCodec.mergeSnapshots tombstone + updatedAt winner rules:
 * - Both have deletedAt: incoming wins when incoming.deletedAt >= existing.deletedAt.
 * - Incoming deletedAt only: incoming wins when incoming.deletedAt >= existing.updatedAt.
 * - Existing deletedAt only: incoming wins when incoming.updatedAt > existing.updatedAt (strictly newer).
 * - Neither deleted: incoming wins when incoming.updatedAt >= existing.updatedAt.
 */
function shouldIncomingRecordWin(
    ?string $existingUpdatedSql,
    ?string $existingDeletedSql,
    DateTimeImmutable $incomingUpdatedAt,
    ?DateTimeImmutable $incomingDeletedAt
): bool {
    if ($existingUpdatedSql === null) {
        return true;
    }

    $existingUpdatedAt = parseIsoTimestamp(fromSqlDateTime($existingUpdatedSql) ?? $existingUpdatedSql) ?? nowUtcDateTime();
    $existingDeletedAt = $existingDeletedSql !== null
        ? parseIsoTimestamp(fromSqlDateTime($existingDeletedSql) ?? $existingDeletedSql)
        : null;

    if ($incomingDeletedAt !== null && $existingDeletedAt !== null) {
        return $incomingDeletedAt >= $existingDeletedAt;
    }
    if ($incomingDeletedAt !== null) {
        return $incomingDeletedAt >= $existingUpdatedAt;
    }
    if ($existingDeletedAt !== null) {
        return $incomingUpdatedAt > $existingUpdatedAt;
    }
    return $incomingUpdatedAt >= $existingUpdatedAt;
}

function nonEmptyOrNull($value): ?string
{
    if ($value === null) {
        return null;
    }
    $str = (string)$value;
    return $str !== '' ? $str : null;
}

function decodeJsonObjectField(?string $raw, array $default = []): array
{
    if ($raw === null || trim($raw) === '') {
        return $default;
    }
    $decoded = json_decode($raw, true);
    return is_array($decoded) ? $decoded : $default;
}

function decodeJsonListField(?string $raw): array
{
    if ($raw === null || trim($raw) === '') {
        return [];
    }
    $decoded = json_decode($raw, true);
    return is_array($decoded) ? array_values($decoded) : [];
}

function upsertMembers(PDO $pdo, array $members, DateTimeImmutable $now): void
{
    $selectStmt = $pdo->prepare(
        'SELECT updated_at, deleted_at, consent_signature_path, consent_photo_path, consent_date, consent_doc_text '
        . 'FROM members WHERE id = :id LIMIT 1'
    );
    $upsertStmt = $pdo->prepare(
        'INSERT INTO members ('
        . 'id, first_name, last_name, address, email, dob, mobile, home_phone, emergency_contact, '
        . 'medical_history, has_been_suspended, suspended_details, heard_about, legal_guardian, '
        . 'consent_signed, family_group_id, consent_signature_path, consent_photo_path, consent_date, '
        . 'consent_doc_text, updated_at, deleted_at'
        . ') VALUES ('
        . ':id, :first_name, :last_name, :address, :email, :dob, :mobile, :home_phone, :emergency_contact, '
        . ':medical_history, :has_been_suspended, :suspended_details, :heard_about, :legal_guardian, '
        . ':consent_signed, :family_group_id, :consent_signature_path, :consent_photo_path, :consent_date, '
        . ':consent_doc_text, :updated_at, :deleted_at'
        . ') ON DUPLICATE KEY UPDATE '
        . 'first_name = VALUES(first_name), last_name = VALUES(last_name), address = VALUES(address), '
        . 'email = VALUES(email), dob = VALUES(dob), mobile = VALUES(mobile), home_phone = VALUES(home_phone), '
        . 'emergency_contact = VALUES(emergency_contact), medical_history = VALUES(medical_history), '
        . 'has_been_suspended = VALUES(has_been_suspended), suspended_details = VALUES(suspended_details), '
        . 'heard_about = VALUES(heard_about), legal_guardian = VALUES(legal_guardian), '
        . 'consent_signed = VALUES(consent_signed), family_group_id = VALUES(family_group_id), '
        . 'consent_signature_path = VALUES(consent_signature_path), consent_photo_path = VALUES(consent_photo_path), '
        . 'consent_date = VALUES(consent_date), consent_doc_text = VALUES(consent_doc_text), '
        . 'updated_at = VALUES(updated_at), deleted_at = VALUES(deleted_at)'
    );

    foreach ($members as $item) {
        if (!is_array($item)) {
            continue;
        }
        $id = trim((string)($item['id'] ?? ''));
        if ($id === '') {
            continue;
        }

        $incomingUpdatedAt = parseIsoTimestamp($item['updatedAt'] ?? null) ?? $now;
        $incomingDeletedAt = parseIsoTimestamp($item['deletedAt'] ?? null);

        $selectStmt->execute([':id' => $id]);
        $existing = $selectStmt->fetch();

        $sigPath = nonEmptyOrNull($item['consentSignaturePath'] ?? null);
        $photoPath = nonEmptyOrNull($item['consentPhotoPath'] ?? null);
        $consentDateSql = toSqlDateTime($item['consentDate'] ?? null);
        $consentDocText = nonEmptyOrNull($item['consentDocText'] ?? null);

        if ($existing) {
            if (!shouldIncomingRecordWin(
                $existing['updated_at'],
                $existing['deleted_at'],
                $incomingUpdatedAt,
                $incomingDeletedAt
            )) {
                // Keep existing record, but backfill any blank consent fields from incoming if present.
                $backfillSig = nonEmptyOrNull($existing['consent_signature_path']) ?? $sigPath;
                $backfillPhoto = nonEmptyOrNull($existing['consent_photo_path']) ?? $photoPath;
                $backfillConsentDate = $existing['consent_date'] ?? $consentDateSql;
                $backfillConsentDoc = nonEmptyOrNull($existing['consent_doc_text']) ?? $consentDocText;
                if (
                    $backfillSig !== $existing['consent_signature_path'] ||
                    $backfillPhoto !== $existing['consent_photo_path'] ||
                    $backfillConsentDate !== $existing['consent_date'] ||
                    $backfillConsentDoc !== $existing['consent_doc_text']
                ) {
                    $backfillStmt = $pdo->prepare(
                        'UPDATE members SET consent_signature_path = :sig, consent_photo_path = :photo, '
                        . 'consent_date = :cdate, consent_doc_text = :cdoc WHERE id = :id'
                    );
                    $backfillStmt->execute([
                        ':sig' => $backfillSig,
                        ':photo' => $backfillPhoto,
                        ':cdate' => $backfillConsentDate,
                        ':cdoc' => $backfillConsentDoc,
                        ':id' => $id,
                    ]);
                }
                continue;
            }

            // Preserve non-empty consent waiver metadata from existing record if incoming omitted it.
            $sigPath = $sigPath ?? nonEmptyOrNull($existing['consent_signature_path']);
            $photoPath = $photoPath ?? nonEmptyOrNull($existing['consent_photo_path']);
            $consentDateSql = $consentDateSql ?? $existing['consent_date'];
            $consentDocText = $consentDocText ?? nonEmptyOrNull($existing['consent_doc_text']);
        }

        $medHistory = is_array($item['medicalHistory'] ?? null) ? $item['medicalHistory'] : [];
        $upsertStmt->execute([
            ':id' => $id,
            ':first_name' => (string)($item['firstName'] ?? ''),
            ':last_name' => (string)($item['lastName'] ?? ''),
            ':address' => (string)($item['address'] ?? ''),
            ':email' => (string)($item['email'] ?? ''),
            ':dob' => toSqlDateTime($item['dob'] ?? null, $now),
            ':mobile' => (string)($item['mobile'] ?? ''),
            ':home_phone' => (string)($item['homePhone'] ?? ''),
            ':emergency_contact' => (string)($item['emergencyContact'] ?? ''),
            ':medical_history' => json_encode($medHistory, JSON_UNESCAPED_UNICODE),
            ':has_been_suspended' => !empty($item['hasBeenSuspended']) ? 1 : 0,
            ':suspended_details' => nonEmptyOrNull($item['suspendedDetails'] ?? null),
            ':heard_about' => (string)($item['heardAbout'] ?? ''),
            ':legal_guardian' => nonEmptyOrNull($item['legalGuardian'] ?? null),
            ':consent_signed' => !empty($item['consentSigned']) ? 1 : 0,
            ':family_group_id' => nonEmptyOrNull($item['familyGroupId'] ?? null),
            ':consent_signature_path' => $sigPath,
            ':consent_photo_path' => $photoPath,
            ':consent_date' => $consentDateSql,
            ':consent_doc_text' => $consentDocText,
            ':updated_at' => $incomingUpdatedAt->format('Y-m-d H:i:s.u'),
            ':deleted_at' => $incomingDeletedAt?->format('Y-m-d H:i:s.u'),
        ]);
    }
}

function upsertClassSessions(PDO $pdo, array $sessions, DateTimeImmutable $now): void
{
    $selectStmt = $pdo->prepare('SELECT updated_at, deleted_at FROM class_sessions WHERE id = :id LIMIT 1');
    $upsertStmt = $pdo->prepare(
        'INSERT INTO class_sessions (id, name, date_time, is_completed, is_grading, updated_at, deleted_at) '
        . 'VALUES (:id, :name, :date_time, :is_completed, :is_grading, :updated_at, :deleted_at) '
        . 'ON DUPLICATE KEY UPDATE '
        . 'name = VALUES(name), date_time = VALUES(date_time), is_completed = VALUES(is_completed), '
        . 'is_grading = VALUES(is_grading), updated_at = VALUES(updated_at), deleted_at = VALUES(deleted_at)'
    );

    foreach ($sessions as $item) {
        if (!is_array($item)) {
            continue;
        }
        $id = trim((string)($item['id'] ?? ''));
        if ($id === '') {
            continue;
        }
        $incomingUpdatedAt = parseIsoTimestamp($item['updatedAt'] ?? null) ?? $now;
        $incomingDeletedAt = parseIsoTimestamp($item['deletedAt'] ?? null);

        $selectStmt->execute([':id' => $id]);
        $existing = $selectStmt->fetch();
        if ($existing && !shouldIncomingRecordWin(
            $existing['updated_at'],
            $existing['deleted_at'],
            $incomingUpdatedAt,
            $incomingDeletedAt
        )) {
            continue;
        }

        $upsertStmt->execute([
            ':id' => $id,
            ':name' => (string)($item['name'] ?? ''),
            ':date_time' => toSqlDateTime($item['dateTime'] ?? null, $now),
            ':is_completed' => !empty($item['isCompleted']) ? 1 : 0,
            ':is_grading' => !empty($item['isGrading']) ? 1 : 0,
            ':updated_at' => $incomingUpdatedAt->format('Y-m-d H:i:s.u'),
            ':deleted_at' => $incomingDeletedAt?->format('Y-m-d H:i:s.u'),
        ]);
    }
}

function upsertGradeLevels(PDO $pdo, array $grades, DateTimeImmutable $now): void
{
    $selectStmt = $pdo->prepare('SELECT updated_at, deleted_at FROM grade_levels WHERE id = :id LIMIT 1');
    $upsertStmt = $pdo->prepare(
        'INSERT INTO grade_levels (id, name, techniques, sort_order, updated_at, deleted_at) '
        . 'VALUES (:id, :name, :techniques, :sort_order, :updated_at, :deleted_at) '
        . 'ON DUPLICATE KEY UPDATE '
        . 'name = VALUES(name), techniques = VALUES(techniques), sort_order = VALUES(sort_order), '
        . 'updated_at = VALUES(updated_at), deleted_at = VALUES(deleted_at)'
    );

    foreach (array_values($grades) as $index => $item) {
        if (!is_array($item)) {
            continue;
        }
        $id = trim((string)($item['id'] ?? ''));
        if ($id === '') {
            continue;
        }
        $incomingUpdatedAt = parseIsoTimestamp($item['updatedAt'] ?? null) ?? $now;
        $incomingDeletedAt = parseIsoTimestamp($item['deletedAt'] ?? null);

        $selectStmt->execute([':id' => $id]);
        $existing = $selectStmt->fetch();
        if ($existing && !shouldIncomingRecordWin(
            $existing['updated_at'],
            $existing['deleted_at'],
            $incomingUpdatedAt,
            $incomingDeletedAt
        )) {
            continue;
        }

        $techniques = is_array($item['techniques'] ?? null)
            ? array_values(array_map('strval', $item['techniques']))
            : [];
        $upsertStmt->execute([
            ':id' => $id,
            ':name' => (string)($item['name'] ?? ''),
            ':techniques' => json_encode($techniques, JSON_UNESCAPED_UNICODE),
            ':sort_order' => (int)($item['sortOrder'] ?? $index),
            ':updated_at' => $incomingUpdatedAt->format('Y-m-d H:i:s.u'),
            ':deleted_at' => $incomingDeletedAt?->format('Y-m-d H:i:s.u'),
        ]);
    }
}

function upsertPriceRules(PDO $pdo, array $rules, DateTimeImmutable $now): void
{
    $selectStmt = $pdo->prepare('SELECT updated_at, deleted_at FROM price_rules WHERE id = :id LIMIT 1');
    $upsertStmt = $pdo->prepare(
        'INSERT INTO price_rules (id, price, effective_date, updated_at, deleted_at) '
        . 'VALUES (:id, :price, :effective_date, :updated_at, :deleted_at) '
        . 'ON DUPLICATE KEY UPDATE '
        . 'price = VALUES(price), effective_date = VALUES(effective_date), '
        . 'updated_at = VALUES(updated_at), deleted_at = VALUES(deleted_at)'
    );

    foreach ($rules as $item) {
        if (!is_array($item)) {
            continue;
        }
        $id = trim((string)($item['id'] ?? ''));
        if ($id === '') {
            continue;
        }
        $incomingUpdatedAt = parseIsoTimestamp($item['updatedAt'] ?? null) ?? $now;
        $incomingDeletedAt = parseIsoTimestamp($item['deletedAt'] ?? null);

        $selectStmt->execute([':id' => $id]);
        $existing = $selectStmt->fetch();
        if ($existing && !shouldIncomingRecordWin(
            $existing['updated_at'],
            $existing['deleted_at'],
            $incomingUpdatedAt,
            $incomingDeletedAt
        )) {
            continue;
        }

        $upsertStmt->execute([
            ':id' => $id,
            ':price' => number_format((float)($item['price'] ?? 6.0), 2, '.', ''),
            ':effective_date' => toSqlDateTime($item['effectiveDate'] ?? null, $now),
            ':updated_at' => $incomingUpdatedAt->format('Y-m-d H:i:s.u'),
            ':deleted_at' => $incomingDeletedAt?->format('Y-m-d H:i:s.u'),
        ]);
    }
}

function fetchExistingIdSet(PDO $pdo, string $table): array
{
    $allowed = ['members', 'class_sessions', 'grade_levels'];
    if (!in_array($table, $allowed, true)) {
        return [];
    }
    $stmt = $pdo->prepare("SELECT id FROM {$table}");
    $stmt->execute();
    $ids = [];
    while ($row = $stmt->fetch()) {
        $ids[(string)$row['id']] = true;
    }
    return $ids;
}

function upsertTransactions(PDO $pdo, array $transactions, array $memberIds, array $sessionIds, DateTimeImmutable $now): void
{
    $selectStmt = $pdo->prepare('SELECT updated_at, deleted_at FROM transactions WHERE id = :id LIMIT 1');
    $upsertStmt = $pdo->prepare(
        'INSERT INTO transactions (id, member_id, amount, date, description, class_session_id, type, updated_at, deleted_at) '
        . 'VALUES (:id, :member_id, :amount, :date, :description, :class_session_id, :type, :updated_at, :deleted_at) '
        . 'ON DUPLICATE KEY UPDATE '
        . 'member_id = VALUES(member_id), amount = VALUES(amount), date = VALUES(date), '
        . 'description = VALUES(description), class_session_id = VALUES(class_session_id), '
        . 'type = VALUES(type), updated_at = VALUES(updated_at), deleted_at = VALUES(deleted_at)'
    );

    foreach ($transactions as $item) {
        if (!is_array($item)) {
            continue;
        }
        $id = trim((string)($item['id'] ?? ''));
        $memberId = trim((string)($item['memberId'] ?? ''));
        if ($id === '' || $memberId === '' || !isset($memberIds[$memberId])) {
            continue;
        }

        $rawSessionId = nonEmptyOrNull($item['classSessionId'] ?? null);
        $sessionId = ($rawSessionId !== null && isset($sessionIds[$rawSessionId])) ? $rawSessionId : null;
        $incomingUpdatedAt = parseIsoTimestamp($item['updatedAt'] ?? ($item['date'] ?? null)) ?? $now;
        $incomingDeletedAt = parseIsoTimestamp($item['deletedAt'] ?? null);

        $selectStmt->execute([':id' => $id]);
        $existing = $selectStmt->fetch();
        if ($existing && !shouldIncomingRecordWin(
            $existing['updated_at'],
            $existing['deleted_at'],
            $incomingUpdatedAt,
            $incomingDeletedAt
        )) {
            continue;
        }

        $upsertStmt->execute([
            ':id' => $id,
            ':member_id' => $memberId,
            ':amount' => number_format((float)($item['amount'] ?? 0.0), 2, '.', ''),
            ':date' => toSqlDateTime($item['date'] ?? null, $now),
            ':description' => (string)($item['description'] ?? ''),
            ':class_session_id' => $sessionId,
            ':type' => (string)($item['type'] ?? 'unknown'),
            ':updated_at' => $incomingUpdatedAt->format('Y-m-d H:i:s.u'),
            ':deleted_at' => $incomingDeletedAt?->format('Y-m-d H:i:s.u'),
        ]);
    }
}

function upsertAttendance(PDO $pdo, array $attendance, array $memberIds, array $sessionIds, DateTimeImmutable $now): void
{
    $selectStmt = $pdo->prepare('SELECT updated_at, deleted_at FROM class_attendance WHERE id = :id LIMIT 1');
    $upsertStmt = $pdo->prepare(
        'INSERT INTO class_attendance (id, member_id, date, class_type, class_session_id, is_grading, updated_at, deleted_at) '
        . 'VALUES (:id, :member_id, :date, :class_type, :class_session_id, :is_grading, :updated_at, :deleted_at) '
        . 'ON DUPLICATE KEY UPDATE '
        . 'member_id = VALUES(member_id), date = VALUES(date), class_type = VALUES(class_type), '
        . 'class_session_id = VALUES(class_session_id), is_grading = VALUES(is_grading), '
        . 'updated_at = VALUES(updated_at), deleted_at = VALUES(deleted_at)'
    );

    foreach ($attendance as $item) {
        if (!is_array($item)) {
            continue;
        }
        $id = trim((string)($item['id'] ?? ''));
        $memberId = trim((string)($item['memberId'] ?? ''));
        if ($id === '' || $memberId === '' || !isset($memberIds[$memberId])) {
            continue;
        }

        $rawSessionId = nonEmptyOrNull($item['classSessionId'] ?? null);
        $sessionId = ($rawSessionId !== null && isset($sessionIds[$rawSessionId])) ? $rawSessionId : null;
        $incomingUpdatedAt = parseIsoTimestamp($item['updatedAt'] ?? ($item['date'] ?? null)) ?? $now;
        $incomingDeletedAt = parseIsoTimestamp($item['deletedAt'] ?? null);

        $selectStmt->execute([':id' => $id]);
        $existing = $selectStmt->fetch();
        if ($existing && !shouldIncomingRecordWin(
            $existing['updated_at'],
            $existing['deleted_at'],
            $incomingUpdatedAt,
            $incomingDeletedAt
        )) {
            continue;
        }

        $upsertStmt->execute([
            ':id' => $id,
            ':member_id' => $memberId,
            ':date' => toSqlDateTime($item['date'] ?? null, $now),
            ':class_type' => nonEmptyOrNull($item['classType'] ?? null),
            ':class_session_id' => $sessionId,
            ':is_grading' => !empty($item['isGrading']) ? 1 : 0,
            ':updated_at' => $incomingUpdatedAt->format('Y-m-d H:i:s.u'),
            ':deleted_at' => $incomingDeletedAt?->format('Y-m-d H:i:s.u'),
        ]);
    }
}

function upsertStudentGrades(PDO $pdo, array $studentGrades, array $memberIds, array $gradeIds, DateTimeImmutable $now): void
{
    $selectStmt = $pdo->prepare('SELECT updated_at, deleted_at FROM student_grades WHERE id = :id LIMIT 1');
    $upsertStmt = $pdo->prepare(
        'INSERT INTO student_grades (id, member_id, grade_id, date, notes, areas_of_improvement, technique_ratings, updated_at, deleted_at) '
        . 'VALUES (:id, :member_id, :grade_id, :date, :notes, :areas_of_improvement, :technique_ratings, :updated_at, :deleted_at) '
        . 'ON DUPLICATE KEY UPDATE '
        . 'member_id = VALUES(member_id), grade_id = VALUES(grade_id), date = VALUES(date), notes = VALUES(notes), '
        . 'areas_of_improvement = VALUES(areas_of_improvement), technique_ratings = VALUES(technique_ratings), '
        . 'updated_at = VALUES(updated_at), deleted_at = VALUES(deleted_at)'
    );

    foreach ($studentGrades as $item) {
        if (!is_array($item)) {
            continue;
        }
        $id = trim((string)($item['id'] ?? ''));
        $memberId = trim((string)($item['memberId'] ?? ''));
        $gradeId = trim((string)($item['gradeId'] ?? ''));
        if ($id === '' || $memberId === '' || $gradeId === '') {
            continue;
        }
        if (!isset($memberIds[$memberId]) || !isset($gradeIds[$gradeId])) {
            continue;
        }

        $incomingUpdatedAt = parseIsoTimestamp($item['updatedAt'] ?? null) ?? $now;
        $incomingDeletedAt = parseIsoTimestamp($item['deletedAt'] ?? null);

        $selectStmt->execute([':id' => $id]);
        $existing = $selectStmt->fetch();
        if ($existing && !shouldIncomingRecordWin(
            $existing['updated_at'],
            $existing['deleted_at'],
            $incomingUpdatedAt,
            $incomingDeletedAt
        )) {
            continue;
        }

        $ratings = is_array($item['techniqueRatings'] ?? null) ? $item['techniqueRatings'] : [];
        $upsertStmt->execute([
            ':id' => $id,
            ':member_id' => $memberId,
            ':grade_id' => $gradeId,
            ':date' => toSqlDateTime($item['date'] ?? null, $now),
            ':notes' => (string)($item['notes'] ?? ''),
            ':areas_of_improvement' => (string)($item['areasOfImprovement'] ?? ''),
            ':technique_ratings' => json_encode($ratings, JSON_UNESCAPED_UNICODE),
            ':updated_at' => $incomingUpdatedAt->format('Y-m-d H:i:s.u'),
            ':deleted_at' => $incomingDeletedAt?->format('Y-m-d H:i:s.u'),
        ]);
    }
}

function upsertConsentSetting(PDO $pdo, ?string $consentText, ?string $consentUpdatedIso, DateTimeImmutable $now): void
{
    if ($consentText === null) {
        return;
    }

    $incomingUpdatedAt = parseIsoTimestamp($consentUpdatedIso) ?? $now;
    $selectStmt = $pdo->prepare('SELECT updated_at FROM club_settings WHERE setting_key = :k LIMIT 1');
    $selectStmt->execute([':k' => 'consent_document_text']);
    $existing = $selectStmt->fetch();

    if ($existing) {
        $existingUpdatedAt = parseIsoTimestamp(fromSqlDateTime($existing['updated_at']) ?? $existing['updated_at']);
        if ($existingUpdatedAt !== null && $incomingUpdatedAt < $existingUpdatedAt) {
            return;
        }
    }

    $upsertStmt = $pdo->prepare(
        'INSERT INTO club_settings (setting_key, setting_value, updated_at, deleted_at) '
        . 'VALUES (:k, :v, :updated_at, NULL) '
        . 'ON DUPLICATE KEY UPDATE setting_value = VALUES(setting_value), updated_at = VALUES(updated_at), deleted_at = NULL'
    );
    $upsertStmt->execute([
        ':k' => 'consent_document_text',
        ':v' => $consentText,
        ':updated_at' => $incomingUpdatedAt->format('Y-m-d H:i:s.u'),
    ]);
}

function resolveAllowedMemberIdsForUser(PDO $pdo, array $user): array
{
    $seedIds = [];
    foreach (($user['linkedMemberIds'] ?? []) as $mid) {
        $trimmed = trim((string)$mid);
        if ($trimmed !== '') {
            $seedIds[$trimmed] = true;
        }
    }
    if (empty($seedIds)) {
        return [];
    }

    $idList = array_keys($seedIds);
    $placeholders = implode(', ', array_fill(0, count($idList), '?'));
    $fgStmt = $pdo->prepare(
        "SELECT DISTINCT family_group_id FROM members "
        . "WHERE deleted_at IS NULL AND family_group_id IS NOT NULL AND family_group_id != '' "
        . "AND id IN ($placeholders)"
    );
    $fgStmt->execute($idList);
    $familyGroups = [];
    while ($row = $fgStmt->fetch()) {
        $fg = trim((string)$row['family_group_id']);
        if ($fg !== '') {
            $familyGroups[] = $fg;
        }
    }

    if (!empty($familyGroups)) {
        $fgPlaceholders = implode(', ', array_fill(0, count($familyGroups), '?'));
        $expandStmt = $pdo->prepare(
            "SELECT id FROM members WHERE deleted_at IS NULL AND family_group_id IN ($fgPlaceholders)"
        );
        $expandStmt->execute($familyGroups);
        while ($row = $expandStmt->fetch()) {
            $seedIds[(string)$row['id']] = true;
        }
    }

    return array_keys($seedIds);
}

function upsertScopedMembersForUser(PDO $pdo, array $user, array $members, DateTimeImmutable $now): void
{
    $userId = (string)($user['id'] ?? '');
    $allowedIds = array_fill_keys(resolveAllowedMemberIdsForUser($pdo, $user), true);

    // Resolve the existing family_group_id to inherit for self-registered members.
    $defaultFamilyGroupId = null;
    if (!empty($allowedIds)) {
        $idList = array_keys($allowedIds);
        $placeholders = implode(', ', array_fill(0, count($idList), '?'));
        $fgStmt = $pdo->prepare(
            "SELECT family_group_id FROM members WHERE id IN ($placeholders) AND family_group_id IS NOT NULL AND family_group_id != '' LIMIT 1"
        );
        $fgStmt->execute($idList);
        $fgRow = $fgStmt->fetch();
        if ($fgRow && !empty($fgRow['family_group_id'])) {
            $defaultFamilyGroupId = (string)$fgRow['family_group_id'];
        }
    }

    $selectStmt = $pdo->prepare(
        'SELECT id, has_been_suspended, suspended_details, family_group_id, updated_at, deleted_at, '
        . 'consent_signature_path, consent_photo_path, consent_date, consent_doc_text '
        . 'FROM members WHERE id = :id LIMIT 1'
    );
    $updateStmt = $pdo->prepare(
        'UPDATE members SET '
        . 'first_name = :first_name, last_name = :last_name, address = :address, email = :email, '
        . 'dob = :dob, mobile = :mobile, home_phone = :home_phone, emergency_contact = :emergency_contact, '
        . 'medical_history = :medical_history, heard_about = :heard_about, legal_guardian = :legal_guardian, '
        . 'consent_signed = :consent_signed, consent_signature_path = :consent_signature_path, '
        . 'consent_photo_path = :consent_photo_path, consent_date = :consent_date, consent_doc_text = :consent_doc_text, '
        . 'updated_at = :updated_at '
        . 'WHERE id = :id'
    );
    $insertStmt = $pdo->prepare(
        'INSERT INTO members ('
        . 'id, first_name, last_name, address, email, dob, mobile, home_phone, emergency_contact, '
        . 'medical_history, has_been_suspended, suspended_details, heard_about, legal_guardian, '
        . 'consent_signed, family_group_id, consent_signature_path, consent_photo_path, consent_date, '
        . 'consent_doc_text, updated_at, deleted_at'
        . ') VALUES ('
        . ':id, :first_name, :last_name, :address, :email, :dob, :mobile, :home_phone, :emergency_contact, '
        . ':medical_history, 0, NULL, :heard_about, :legal_guardian, '
        . ':consent_signed, :family_group_id, :consent_signature_path, :consent_photo_path, :consent_date, '
        . ':consent_doc_text, :updated_at, NULL)'
    );
    $linkStmt = $pdo->prepare(
        'INSERT IGNORE INTO user_member_access (user_id, member_id, granted_by) '
        . 'VALUES (:user_id, :member_id, :granted_by)'
    );

    foreach ($members as $item) {
        if (!is_array($item)) {
            continue;
        }
        $id = trim((string)($item['id'] ?? ''));
        if ($id === '') {
            continue;
        }

        $selectStmt->execute([':id' => $id]);
        $existing = $selectStmt->fetch();
        $incomingUpdatedAt = parseIsoTimestamp($item['updatedAt'] ?? null) ?? $now;
        $sigPath = nonEmptyOrNull($item['consentSignaturePath'] ?? null);
        $photoPath = nonEmptyOrNull($item['consentPhotoPath'] ?? null);
        $consentDateSql = toSqlDateTime($item['consentDate'] ?? null);
        $consentDocText = nonEmptyOrNull($item['consentDocText'] ?? null);
        $medHistory = is_array($item['medicalHistory'] ?? null) ? $item['medicalHistory'] : [];

        if ($existing) {
            if (!isset($allowedIds[$id])) {
                throw new RuntimeException('Forbidden modification to unlinked member.');
            }
            if (!shouldIncomingRecordWin(
                $existing['updated_at'],
                $existing['deleted_at'],
                $incomingUpdatedAt,
                null
            )) {
                continue;
            }
            $updateStmt->execute([
                ':id' => $id,
                ':first_name' => (string)($item['firstName'] ?? ''),
                ':last_name' => (string)($item['lastName'] ?? ''),
                ':address' => (string)($item['address'] ?? ''),
                ':email' => (string)($item['email'] ?? ''),
                ':dob' => toSqlDateTime($item['dob'] ?? null, $now),
                ':mobile' => (string)($item['mobile'] ?? ''),
                ':home_phone' => (string)($item['homePhone'] ?? ''),
                ':emergency_contact' => (string)($item['emergencyContact'] ?? ''),
                ':medical_history' => json_encode($medHistory, JSON_UNESCAPED_UNICODE),
                ':heard_about' => (string)($item['heardAbout'] ?? ''),
                ':legal_guardian' => nonEmptyOrNull($item['legalGuardian'] ?? null),
                ':consent_signed' => !empty($item['consentSigned']) ? 1 : 0,
                ':consent_signature_path' => $sigPath ?? nonEmptyOrNull($existing['consent_signature_path']),
                ':consent_photo_path' => $photoPath ?? nonEmptyOrNull($existing['consent_photo_path']),
                ':consent_date' => $consentDateSql ?? $existing['consent_date'],
                ':consent_doc_text' => $consentDocText ?? nonEmptyOrNull($existing['consent_doc_text']),
                ':updated_at' => $incomingUpdatedAt->format('Y-m-d H:i:s.u'),
            ]);
        } else {
            if ($defaultFamilyGroupId === null) {
                $defaultFamilyGroupId = 'fam_' . preg_replace('/[^a-zA-Z0-9_-]/', '', $userId);
                if (!empty($allowedIds)) {
                    $idList = array_keys($allowedIds);
                    $placeholders = implode(', ', array_fill(0, count($idList), '?'));
                    $assignFgStmt = $pdo->prepare(
                        "UPDATE members SET family_group_id = ? WHERE id IN ($placeholders) AND (family_group_id IS NULL OR family_group_id = '')"
                    );
                    $assignFgStmt->execute(array_merge([$defaultFamilyGroupId], $idList));
                }
            }
            $insertStmt->execute([
                ':id' => $id,
                ':first_name' => (string)($item['firstName'] ?? ''),
                ':last_name' => (string)($item['lastName'] ?? ''),
                ':address' => (string)($item['address'] ?? ''),
                ':email' => (string)($item['email'] ?? ''),
                ':dob' => toSqlDateTime($item['dob'] ?? null, $now),
                ':mobile' => (string)($item['mobile'] ?? ''),
                ':home_phone' => (string)($item['homePhone'] ?? ''),
                ':emergency_contact' => (string)($item['emergencyContact'] ?? ''),
                ':medical_history' => json_encode($medHistory, JSON_UNESCAPED_UNICODE),
                ':heard_about' => (string)($item['heardAbout'] ?? ''),
                ':legal_guardian' => nonEmptyOrNull($item['legalGuardian'] ?? null),
                ':consent_signed' => !empty($item['consentSigned']) ? 1 : 0,
                ':family_group_id' => $defaultFamilyGroupId,
                ':consent_signature_path' => $sigPath,
                ':consent_photo_path' => $photoPath,
                ':consent_date' => $consentDateSql,
                ':consent_doc_text' => $consentDocText,
                ':updated_at' => $incomingUpdatedAt->format('Y-m-d H:i:s.u'),
            ]);
            $linkStmt->execute([
                ':user_id' => $userId,
                ':member_id' => $id,
                ':granted_by' => 'self_registration',
            ]);
            $allowedIds[$id] = true;
        }
    }
}

function exportClubSnapshot(PDO $pdo, ?array $allowedMemberIds = null): array
{
    $isScoped = $allowedMemberIds !== null;
    $allowedIds = $isScoped ? array_values(array_unique(array_filter(array_map('strval', $allowedMemberIds)))) : [];

    $members = [];
    if (!$isScoped || !empty($allowedIds)) {
        if ($isScoped) {
            $placeholders = implode(', ', array_fill(0, count($allowedIds), '?'));
            $membersStmt = $pdo->prepare(
                "SELECT * FROM members WHERE deleted_at IS NULL AND id IN ($placeholders) ORDER BY first_name ASC, last_name ASC, id ASC"
            );
            $membersStmt->execute($allowedIds);
        } else {
            $membersStmt = $pdo->prepare('SELECT * FROM members ORDER BY first_name ASC, last_name ASC, id ASC');
            $membersStmt->execute();
        }
        while ($row = $membersStmt->fetch()) {
            $members[] = [
                'id' => (string)$row['id'],
                'firstName' => (string)$row['first_name'],
                'lastName' => (string)$row['last_name'],
                'address' => (string)$row['address'],
                'email' => (string)$row['email'],
                'dob' => fromSqlDateTime($row['dob']) ?? '2000-01-01T00:00:00.000000Z',
                'mobile' => (string)$row['mobile'],
                'homePhone' => (string)$row['home_phone'],
                'emergencyContact' => (string)$row['emergency_contact'],
                'medicalHistory' => decodeJsonObjectField($row['medical_history'], []),
                'hasBeenSuspended' => ((int)$row['has_been_suspended']) === 1,
                'suspendedDetails' => $row['suspended_details'],
                'heardAbout' => (string)$row['heard_about'],
                'legalGuardian' => $row['legal_guardian'],
                'consentSigned' => ((int)$row['consent_signed']) === 1,
                'familyGroupId' => $row['family_group_id'],
                'consentSignaturePath' => $row['consent_signature_path'],
                'consentPhotoPath' => $row['consent_photo_path'],
                'consentDate' => fromSqlDateTime($row['consent_date']),
                'consentDocText' => $row['consent_doc_text'],
                'updatedAt' => fromSqlDateTime($row['updated_at']),
                'deletedAt' => fromSqlDateTime($row['deleted_at']),
            ];
        }
    }

    $sessionsStmt = $pdo->prepare(
        $isScoped
            ? 'SELECT * FROM class_sessions WHERE deleted_at IS NULL ORDER BY date_time ASC, id ASC'
            : 'SELECT * FROM class_sessions ORDER BY date_time ASC, id ASC'
    );
    $sessionsStmt->execute();
    $classSessions = [];
    while ($row = $sessionsStmt->fetch()) {
        $classSessions[] = [
            'id' => (string)$row['id'],
            'name' => (string)$row['name'],
            'dateTime' => fromSqlDateTime($row['date_time']) ?? '',
            'isCompleted' => ((int)$row['is_completed']) === 1,
            'isGrading' => ((int)$row['is_grading']) === 1,
            'updatedAt' => fromSqlDateTime($row['updated_at']),
            'deletedAt' => fromSqlDateTime($row['deleted_at']),
        ];
    }

    $transactions = [];
    if (!$isScoped || !empty($allowedIds)) {
        if ($isScoped) {
            $placeholders = implode(', ', array_fill(0, count($allowedIds), '?'));
            $txStmt = $pdo->prepare(
                "SELECT * FROM transactions WHERE deleted_at IS NULL AND member_id IN ($placeholders) ORDER BY date DESC, id ASC"
            );
            $txStmt->execute($allowedIds);
        } else {
            $txStmt = $pdo->prepare('SELECT * FROM transactions WHERE deleted_at IS NULL ORDER BY date DESC, id ASC');
            $txStmt->execute();
        }
        while ($row = $txStmt->fetch()) {
            $transactions[] = [
                'id' => (string)$row['id'],
                'memberId' => (string)$row['member_id'],
                'amount' => (float)$row['amount'],
                'date' => fromSqlDateTime($row['date']) ?? '',
                'description' => (string)$row['description'],
                'classSessionId' => $row['class_session_id'],
                'type' => (string)$row['type'],
            ];
        }
    }

    $attendance = [];
    if (!$isScoped || !empty($allowedIds)) {
        if ($isScoped) {
            $placeholders = implode(', ', array_fill(0, count($allowedIds), '?'));
            $attStmt = $pdo->prepare(
                "SELECT * FROM class_attendance WHERE deleted_at IS NULL AND member_id IN ($placeholders) ORDER BY date DESC, id ASC"
            );
            $attStmt->execute($allowedIds);
        } else {
            $attStmt = $pdo->prepare('SELECT * FROM class_attendance WHERE deleted_at IS NULL ORDER BY date DESC, id ASC');
            $attStmt->execute();
        }
        while ($row = $attStmt->fetch()) {
            $attendance[] = [
                'id' => (string)$row['id'],
                'memberId' => (string)$row['member_id'],
                'date' => fromSqlDateTime($row['date']) ?? '',
                'classType' => $row['class_type'],
                'classSessionId' => $row['class_session_id'],
                'isGrading' => ((int)$row['is_grading']) === 1,
            ];
        }
    }

    $gradeStmt = $pdo->prepare(
        $isScoped
            ? 'SELECT * FROM grade_levels WHERE deleted_at IS NULL ORDER BY sort_order ASC, id ASC'
            : 'SELECT * FROM grade_levels ORDER BY sort_order ASC, id ASC'
    );
    $gradeStmt->execute();
    $gradeLevels = [];
    while ($row = $gradeStmt->fetch()) {
        $gradeLevels[] = [
            'id' => (string)$row['id'],
            'name' => (string)$row['name'],
            'techniques' => decodeJsonListField($row['techniques']),
            'updatedAt' => fromSqlDateTime($row['updated_at']),
            'deletedAt' => fromSqlDateTime($row['deleted_at']),
        ];
    }

    $studentGrades = [];
    if (!$isScoped || !empty($allowedIds)) {
        if ($isScoped) {
            $placeholders = implode(', ', array_fill(0, count($allowedIds), '?'));
            $sgStmt = $pdo->prepare(
                "SELECT * FROM student_grades WHERE deleted_at IS NULL AND member_id IN ($placeholders) ORDER BY date DESC, id ASC"
            );
            $sgStmt->execute($allowedIds);
        } else {
            $sgStmt = $pdo->prepare('SELECT * FROM student_grades ORDER BY date DESC, id ASC');
            $sgStmt->execute();
        }
        while ($row = $sgStmt->fetch()) {
            $studentGrades[] = [
                'id' => (string)$row['id'],
                'memberId' => (string)$row['member_id'],
                'gradeId' => (string)$row['grade_id'],
                'date' => fromSqlDateTime($row['date']) ?? '',
                'notes' => (string)$row['notes'],
                'areasOfImprovement' => (string)$row['areas_of_improvement'],
                'techniqueRatings' => decodeJsonObjectField($row['technique_ratings'], []),
                'updatedAt' => fromSqlDateTime($row['updated_at']),
                'deletedAt' => fromSqlDateTime($row['deleted_at']),
            ];
        }
    }

    $ruleStmt = $pdo->prepare(
        $isScoped
            ? 'SELECT * FROM price_rules WHERE deleted_at IS NULL ORDER BY effective_date ASC, id ASC'
            : 'SELECT * FROM price_rules ORDER BY effective_date ASC, id ASC'
    );
    $ruleStmt->execute();
    $priceRules = [];
    while ($row = $ruleStmt->fetch()) {
        $priceRules[] = [
            'id' => (string)$row['id'],
            'price' => (float)$row['price'],
            'effectiveDate' => fromSqlDateTime($row['effective_date']) ?? '',
            'updatedAt' => fromSqlDateTime($row['updated_at']),
            'deletedAt' => fromSqlDateTime($row['deleted_at']),
        ];
    }

    $settingStmt = $pdo->prepare(
        'SELECT setting_value, updated_at FROM club_settings WHERE setting_key = :k AND deleted_at IS NULL LIMIT 1'
    );
    $settingStmt->execute([':k' => 'consent_document_text']);
    $settingRow = $settingStmt->fetch();

    $snapshot = [
        'version' => 2,
        'members' => $members,
        'transactions' => $transactions,
        'attendance' => $attendance,
        'classSessions' => $classSessions,
        'gradeLevels' => $gradeLevels,
        'studentGrades' => $studentGrades,
        'priceRules' => $priceRules,
    ];
    if ($settingRow) {
        $snapshot['consentDocumentText'] = (string)$settingRow['setting_value'];
        $snapshot['consentDocumentUpdatedAt'] = fromSqlDateTime($settingRow['updated_at']);
    }

    return $snapshot;
}

function handleSyncRequest(PDO $pdo, array $config, string $method, array $body, ?string $bearerToken): array
{
    $user = authenticateBearerToken($pdo, $bearerToken);
    if ($user === null) {
        return [
            'status' => 401,
            'body' => ['error' => 'Unauthorized.'],
        ];
    }

    $roles = $user['roles'] ?? [];
    $isAdmin = in_array('Admin', $roles, true);
    $isMember = in_array('Member', $roles, true);
    if (!$isAdmin && !$isMember) {
        return [
            'status' => 403,
            'body' => ['error' => 'Forbidden.'],
        ];
    }

    $upperMethod = strtoupper($method);
    if ($upperMethod === 'GET') {
        if ($isAdmin) {
            return [
                'status' => 200,
                'body' => exportClubSnapshot($pdo),
            ];
        }
        $allowedIds = resolveAllowedMemberIdsForUser($pdo, $user);
        return [
            'status' => 200,
            'body' => exportClubSnapshot($pdo, $allowedIds),
        ];
    }

    if ($upperMethod === 'POST') {
        $now = nowUtcDateTime();
        $startedTx = false;
        if (!$pdo->inTransaction()) {
            $pdo->beginTransaction();
            $startedTx = true;
        }
        try {
            if ($isAdmin) {
                upsertMembers($pdo, is_array($body['members'] ?? null) ? $body['members'] : [], $now);
                upsertClassSessions($pdo, is_array($body['classSessions'] ?? null) ? $body['classSessions'] : [], $now);
                upsertGradeLevels($pdo, is_array($body['gradeLevels'] ?? null) ? $body['gradeLevels'] : [], $now);
                upsertPriceRules($pdo, is_array($body['priceRules'] ?? null) ? $body['priceRules'] : [], $now);

                $memberIds = fetchExistingIdSet($pdo, 'members');
                $sessionIds = fetchExistingIdSet($pdo, 'class_sessions');
                $gradeIds = fetchExistingIdSet($pdo, 'grade_levels');

                upsertTransactions(
                    $pdo,
                    is_array($body['transactions'] ?? null) ? $body['transactions'] : [],
                    $memberIds,
                    $sessionIds,
                    $now
                );
                upsertAttendance(
                    $pdo,
                    is_array($body['attendance'] ?? null) ? $body['attendance'] : [],
                    $memberIds,
                    $sessionIds,
                    $now
                );
                upsertStudentGrades(
                    $pdo,
                    is_array($body['studentGrades'] ?? null) ? $body['studentGrades'] : [],
                    $memberIds,
                    $gradeIds,
                    $now
                );
                upsertConsentSetting(
                    $pdo,
                    isset($body['consentDocumentText']) ? (string)$body['consentDocumentText'] : null,
                    isset($body['consentDocumentUpdatedAt']) ? (string)$body['consentDocumentUpdatedAt'] : null,
                    $now
                );
            } else {
                upsertScopedMembersForUser(
                    $pdo,
                    $user,
                    is_array($body['members'] ?? null) ? $body['members'] : [],
                    $now
                );
            }

            if ($startedTx) {
                $pdo->commit();
            }
        } catch (RuntimeException $e) {
            if ($startedTx && $pdo->inTransaction()) {
                $pdo->rollBack();
            }
            return [
                'status' => 403,
                'body' => ['error' => $e->getMessage()],
            ];
        } catch (Throwable $e) {
            if ($startedTx && $pdo->inTransaction()) {
                $pdo->rollBack();
            }
            throw $e;
        }

        if ($isAdmin) {
            return [
                'status' => 200,
                'body' => exportClubSnapshot($pdo),
            ];
        }

        $refreshedUser = fetchUserAccount($pdo, (string)$user['id']) ?? $user;
        $allowedIds = resolveAllowedMemberIdsForUser($pdo, $refreshedUser);
        return [
            'status' => 200,
            'body' => exportClubSnapshot($pdo, $allowedIds),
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

        $response = handleSyncRequest(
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
        echo json_encode(['error' => 'Sync service error']);
    }
}

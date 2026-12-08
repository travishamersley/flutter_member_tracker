-- Dojo & Club Membership Tracker - MySQL Schema
-- Authentication, Roles, Sessions, and Normalized Club Snapshot Tables

CREATE TABLE IF NOT EXISTS roles (
    id VARCHAR(64) NOT NULL PRIMARY KEY,
    name VARCHAR(64) NOT NULL UNIQUE,
    description VARCHAR(255) DEFAULT NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS users (
    id VARCHAR(64) NOT NULL PRIMARY KEY,
    username VARCHAR(128) DEFAULT NULL UNIQUE,
    password_hash VARCHAR(255) DEFAULT NULL,
    email VARCHAR(255) DEFAULT NULL,
    display_name VARCHAR(255) NOT NULL DEFAULT '',
    oidc_provider VARCHAR(64) DEFAULT NULL,
    oidc_subject VARCHAR(255) DEFAULT NULL,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    UNIQUE KEY idx_users_oidc (oidc_provider, oidc_subject),
    KEY idx_users_email (email)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS user_roles (
    user_id VARCHAR(64) NOT NULL,
    role_id VARCHAR(64) NOT NULL,
    PRIMARY KEY (user_id, role_id),
    CONSTRAINT fk_user_roles_user FOREIGN KEY (user_id) REFERENCES users (id) ON DELETE CASCADE,
    CONSTRAINT fk_user_roles_role FOREIGN KEY (role_id) REFERENCES roles (id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS user_sessions (
    token VARCHAR(128) NOT NULL PRIMARY KEY,
    user_id VARCHAR(64) NOT NULL,
    expires_at DATETIME NOT NULL,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    KEY idx_user_sessions_user (user_id),
    KEY idx_user_sessions_expires (expires_at),
    CONSTRAINT fk_user_sessions_user FOREIGN KEY (user_id) REFERENCES users (id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS oidc_tickets (
    ticket VARCHAR(128) NOT NULL PRIMARY KEY,
    user_id VARCHAR(64) NOT NULL,
    expires_at DATETIME NOT NULL,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    KEY idx_oidc_tickets_expires (expires_at),
    CONSTRAINT fk_oidc_tickets_user FOREIGN KEY (user_id) REFERENCES users (id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Normalized Club Snapshot Tables

CREATE TABLE IF NOT EXISTS members (
    id VARCHAR(64) NOT NULL PRIMARY KEY,
    first_name VARCHAR(255) NOT NULL DEFAULT '',
    last_name VARCHAR(255) NOT NULL DEFAULT '',
    address TEXT NOT NULL,
    email VARCHAR(255) NOT NULL DEFAULT '',
    dob DATETIME(6) NOT NULL,
    mobile VARCHAR(64) NOT NULL DEFAULT '',
    home_phone VARCHAR(64) NOT NULL DEFAULT '',
    emergency_contact VARCHAR(255) NOT NULL DEFAULT '',
    medical_history TEXT NOT NULL,
    has_been_suspended TINYINT(1) NOT NULL DEFAULT 0,
    suspended_details TEXT DEFAULT NULL,
    heard_about VARCHAR(255) NOT NULL DEFAULT '',
    legal_guardian VARCHAR(255) DEFAULT NULL,
    consent_signed TINYINT(1) NOT NULL DEFAULT 0,
    family_group_id VARCHAR(128) DEFAULT NULL,
    consent_signature_path VARCHAR(512) DEFAULT NULL,
    consent_photo_path VARCHAR(512) DEFAULT NULL,
    consent_date DATETIME(6) DEFAULT NULL,
    consent_doc_text LONGTEXT DEFAULT NULL,
    updated_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    deleted_at DATETIME(6) DEFAULT NULL,
    KEY idx_members_email (email),
    KEY idx_members_family_group (family_group_id),
    KEY idx_members_updated_at (updated_at),
    KEY idx_members_deleted_at (deleted_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS user_member_access (
    user_id VARCHAR(64) NOT NULL,
    member_id VARCHAR(64) NOT NULL,
    granted_by VARCHAR(64) DEFAULT NULL,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (user_id, member_id),
    KEY idx_user_member_access_member (member_id),
    CONSTRAINT fk_uma_user FOREIGN KEY (user_id) REFERENCES users (id) ON DELETE CASCADE,
    CONSTRAINT fk_uma_member FOREIGN KEY (member_id) REFERENCES members (id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS class_sessions (
    id VARCHAR(64) NOT NULL PRIMARY KEY,
    name VARCHAR(255) NOT NULL DEFAULT '',
    date_time DATETIME(6) NOT NULL,
    is_completed TINYINT(1) NOT NULL DEFAULT 0,
    is_grading TINYINT(1) NOT NULL DEFAULT 0,
    updated_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    deleted_at DATETIME(6) DEFAULT NULL,
    KEY idx_class_sessions_date_time (date_time),
    KEY idx_class_sessions_updated_at (updated_at),
    KEY idx_class_sessions_deleted_at (deleted_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS transactions (
    id VARCHAR(64) NOT NULL PRIMARY KEY,
    member_id VARCHAR(64) NOT NULL,
    amount DECIMAL(10, 2) NOT NULL DEFAULT 0.00,
    date DATETIME(6) NOT NULL,
    description VARCHAR(512) NOT NULL DEFAULT '',
    class_session_id VARCHAR(64) DEFAULT NULL,
    type VARCHAR(64) NOT NULL DEFAULT 'unknown',
    updated_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    deleted_at DATETIME(6) DEFAULT NULL,
    KEY idx_transactions_member (member_id),
    KEY idx_transactions_session (class_session_id),
    KEY idx_transactions_updated_at (updated_at),
    CONSTRAINT fk_transactions_member FOREIGN KEY (member_id) REFERENCES members (id) ON DELETE CASCADE,
    CONSTRAINT fk_transactions_session FOREIGN KEY (class_session_id) REFERENCES class_sessions (id) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS class_attendance (
    id VARCHAR(64) NOT NULL PRIMARY KEY,
    member_id VARCHAR(64) NOT NULL,
    date DATETIME(6) NOT NULL,
    class_type VARCHAR(128) DEFAULT NULL,
    class_session_id VARCHAR(64) DEFAULT NULL,
    is_grading TINYINT(1) NOT NULL DEFAULT 0,
    updated_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    deleted_at DATETIME(6) DEFAULT NULL,
    KEY idx_attendance_member (member_id),
    KEY idx_attendance_session (class_session_id),
    KEY idx_attendance_updated_at (updated_at),
    CONSTRAINT fk_attendance_member FOREIGN KEY (member_id) REFERENCES members (id) ON DELETE CASCADE,
    CONSTRAINT fk_attendance_session FOREIGN KEY (class_session_id) REFERENCES class_sessions (id) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS grade_levels (
    id VARCHAR(64) NOT NULL PRIMARY KEY,
    name VARCHAR(255) NOT NULL DEFAULT '',
    techniques TEXT NOT NULL,
    sort_order INT NOT NULL DEFAULT 0,
    updated_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    deleted_at DATETIME(6) DEFAULT NULL,
    KEY idx_grade_levels_sort (sort_order),
    KEY idx_grade_levels_updated_at (updated_at),
    KEY idx_grade_levels_deleted_at (deleted_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS student_grades (
    id VARCHAR(64) NOT NULL PRIMARY KEY,
    member_id VARCHAR(64) NOT NULL,
    grade_id VARCHAR(64) NOT NULL,
    date DATETIME(6) NOT NULL,
    notes TEXT NOT NULL,
    areas_of_improvement TEXT NOT NULL,
    technique_ratings TEXT NOT NULL,
    updated_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    deleted_at DATETIME(6) DEFAULT NULL,
    KEY idx_student_grades_member (member_id),
    KEY idx_student_grades_grade (grade_id),
    KEY idx_student_grades_updated_at (updated_at),
    KEY idx_student_grades_deleted_at (deleted_at),
    CONSTRAINT fk_student_grades_member FOREIGN KEY (member_id) REFERENCES members (id) ON DELETE CASCADE,
    CONSTRAINT fk_student_grades_grade FOREIGN KEY (grade_id) REFERENCES grade_levels (id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS price_rules (
    id VARCHAR(64) NOT NULL PRIMARY KEY,
    price DECIMAL(10, 2) NOT NULL DEFAULT 6.00,
    effective_date DATETIME(6) NOT NULL,
    updated_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    deleted_at DATETIME(6) DEFAULT NULL,
    KEY idx_price_rules_effective_date (effective_date),
    KEY idx_price_rules_updated_at (updated_at),
    KEY idx_price_rules_deleted_at (deleted_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS club_settings (
    setting_key VARCHAR(128) NOT NULL PRIMARY KEY,
    setting_value LONGTEXT NOT NULL,
    updated_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    deleted_at DATETIME(6) DEFAULT NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS member_media (
    id VARCHAR(64) NOT NULL PRIMARY KEY,
    member_id VARCHAR(64) NOT NULL,
    kind VARCHAR(32) NOT NULL,
    mime_type VARCHAR(128) NOT NULL DEFAULT 'application/octet-stream',
    data LONGBLOB NOT NULL,
    byte_size INT UNSIGNED NOT NULL DEFAULT 0,
    updated_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    deleted_at DATETIME(6) DEFAULT NULL,
    UNIQUE KEY uq_member_media_member_kind (member_id, kind),
    KEY idx_member_media_member (member_id),
    KEY idx_member_media_updated_at (updated_at),
    CONSTRAINT fk_member_media_member FOREIGN KEY (member_id) REFERENCES members (id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Seed core Roles: Admin and Member
INSERT INTO roles (id, name, description) VALUES
    ('role_admin', 'Admin', 'Full club administration, attendance, grading, and financial access'),
    ('role_member', 'Member', 'Member portal access scoped to linked club members')
ON DUPLICATE KEY UPDATE
    name = VALUES(name),
    description = VALUES(description);

-- Seed bootstrap Default Admin User Account (default password: "password", override via config.php)
INSERT INTO users (id, username, password_hash, email, display_name) VALUES
    (
        'user_default_admin',
        'admin',
        '$2y$10$92IXUNpkjO0rOQ5byMi.Ye4oKoEa3Ro9llC/.og/at2.uheWG/igi',
        'admin@localhost',
        'Default Admin'
    )
ON DUPLICATE KEY UPDATE
    username = VALUES(username),
    display_name = VALUES(display_name);

-- Assign Admin Role to bootstrap Default Admin User Account
INSERT INTO user_roles (user_id, role_id) VALUES
    ('user_default_admin', 'role_admin')
ON DUPLICATE KEY UPDATE
    role_id = VALUES(role_id);

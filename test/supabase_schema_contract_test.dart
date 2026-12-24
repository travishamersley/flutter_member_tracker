import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Multi-club Supabase schema, RLS, RPCs, and domain docs (#11)', () {
    const migrationPath =
        'supabase/migrations/20261223000001_multi_tenant_schema_and_rls.sql';

    const domainTables = [
      'clubs',
      'user_accounts',
      'roles',
      'club_user_roles',
      'user_member_access',
      'members',
      'class_sessions',
      'transactions',
      'class_attendance',
      'grade_levels',
      'student_grades',
      'price_rules',
      'club_settings',
    ];

    late String migrationSql;

    setUpAll(() async {
      final file = File(migrationPath);
      expect(await file.exists(), isTrue);
      migrationSql = await file.readAsString();
    });

    test('supabase/config.toml configures local dev, TOTP MFA, and /dojo/ redirects', () async {
      final file = File('supabase/config.toml');
      expect(await file.exists(), isTrue);
      final toml = await file.readAsString();
      expect(toml, contains('[auth.mfa.totp]'));
      expect(toml, contains('enroll_enabled = true'));
      expect(toml, contains('verify_enabled = true'));
      expect(toml, contains('/dojo/'));
      expect(toml, contains('dojo://login-callback'));
    });

    test('SQL migration defines all Club-scoped tables with club_id, updated_at, deleted_at, and column-scoped SET NULL FKs', () {
      for (final table in domainTables) {
        expect(
          migrationSql,
          contains('CREATE TABLE IF NOT EXISTS public.$table'),
          reason: 'Missing table public.$table',
        );
      }

      // Club identifiers
      expect(migrationSql, contains('slug text NOT NULL UNIQUE'));
      expect(migrationSql, contains('join_code text NOT NULL UNIQUE'));

      // Composite Club foreign keys prevent cross-club references and preserve club_id on session delete
      expect(
        migrationSql,
        contains('FOREIGN KEY (club_id, member_id) REFERENCES public.members (club_id, id)'),
      );
      expect(
        migrationSql,
        contains('ON DELETE SET NULL (class_session_id)'),
      );
      expect(
        migrationSql,
        contains('FOREIGN KEY (club_id, grade_id) REFERENCES public.grade_levels (club_id, id)'),
      );

      // Snapshot sync columns
      expect(migrationSql, contains('updated_at timestamptz NOT NULL DEFAULT now()'));
      expect(migrationSql, contains('deleted_at timestamptz'));
    });

    test('every domain table enables Row Level Security, has explicit policies, and enforces aal2 MFA for email/password sessions', () {
      for (final table in domainTables) {
        expect(
          migrationSql,
          contains('ALTER TABLE public.$table ENABLE ROW LEVEL SECURITY;'),
          reason: 'RLS not enabled on public.$table',
        );
        expect(
          migrationSql,
          contains('ON public.$table'),
          reason: 'No RLS policy declared on public.$table',
        );
      }

      // Column-level REVOKE prevents mutating clubs.join_code or spoofing user_accounts.email/username
      expect(migrationSql, contains('REVOKE SELECT, UPDATE ON public.clubs FROM anon, authenticated;'));
      expect(migrationSql, contains('REVOKE UPDATE ON public.user_accounts FROM anon, authenticated;'));

      // MFA aal2 helper inspects session amr methods and aal2
      expect(migrationSql, contains('CREATE OR REPLACE FUNCTION public.auth_satisfies_mfa()'));
      expect(migrationSql, contains("'aal2'"));
      expect(migrationSql, contains("'password'"));
      expect(migrationSql, contains("'oauth'"));

      // Role & member access helpers + self-edit (checking OLD.club_id) & last-admin triggers
      expect(migrationSql, contains('CREATE OR REPLACE FUNCTION public.is_club_admin('));
      expect(migrationSql, contains('CREATE OR REPLACE FUNCTION public.has_club_role('));
      expect(migrationSql, contains('CREATE OR REPLACE FUNCTION public.has_member_access('));
      expect(migrationSql, contains('prevent_removing_last_club_admin'));
      expect(migrationSql, contains('enforce_member_self_edit_columns'));
      expect(migrationSql, contains('NOT public.is_club_admin(OLD.club_id)'));
    });

    test('private club-media Storage bucket and Storage RLS policies are configured safely', () {
      expect(migrationSql, contains('INSERT INTO storage.buckets'));
      expect(migrationSql, contains("'club-media'"));
      expect(migrationSql, contains('COALESCE(array_length(v_parts, 1), 0)'));
      expect(migrationSql, contains('public.can_access_club_media(name)'));
      expect(migrationSql, contains('public.can_admin_club_media(name)'));
      expect(migrationSql, contains('ON storage.objects'));
    });

    test('SECURITY DEFINER RPCs harden search_path and restrict execution to authenticated role', () {
      const rpcs = [
        'create_club',
        'join_club_by_code',
        'link_my_members_by_email',
        'add_user_to_club_by_identifier',
        'get_my_club_memberships',
        'list_club_users',
        'update_club_user_access',
        'rotate_club_join_code',
      ];
      for (final rpc in rpcs) {
        expect(
          migrationSql,
          contains('CREATE OR REPLACE FUNCTION public.$rpc('),
          reason: 'Missing RPC public.$rpc',
        );
        expect(
          migrationSql,
          contains('REVOKE ALL ON FUNCTION public.$rpc('),
          reason: 'Missing REVOKE FROM PUBLIC on public.$rpc',
        );
        expect(
          migrationSql,
          contains('GRANT EXECUTE ON FUNCTION public.$rpc('),
          reason: 'Missing GRANT EXECUTE TO authenticated on public.$rpc',
        );
      }

      expect(migrationSql, contains("SET search_path = ''"));
      expect(migrationSql, contains('SECURITY DEFINER'));
      expect(migrationSql, contains('User Account does not belong to this Club.'));
    });

    test('GLOSSARY.md defines Club and ADR-0003 supersedes ADR-0001 and ADR-0002', () async {
      final glossary = await File('GLOSSARY.md').readAsString();
      expect(glossary, contains('**Club**:'));

      final adr3 = File('docs/adr/0003-supabase-multi-tenant-architecture.md');
      expect(await adr3.exists(), isTrue);
      final adr3Text = await adr3.readAsString();
      expect(adr3Text, contains('ADR-0001'));
      expect(adr3Text, contains('ADR-0002'));
      expect(adr3Text, contains('Row Level Security'));
      expect(adr3Text, contains('aal2'));

      final adr1Text = await File('docs/adr/0001-php-mysql-online-backend.md').readAsString();
      final adr2Text = await File('docs/adr/0002-oidc-rbac-and-offline-biometrics.md').readAsString();
      expect(adr1Text, contains('0003-supabase-multi-tenant-architecture.md'));
      expect(adr2Text, contains('0003-supabase-multi-tenant-architecture.md'));
    });
  });
}

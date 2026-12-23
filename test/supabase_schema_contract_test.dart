import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Multi-tenant Supabase schema, RLS, RPCs, and domain docs (#11)', () {
    const migrationPath =
        'supabase/migrations/20261223000001_multi_tenant_schema_and_rls.sql';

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

    test('SQL migration defines all multi-tenant tables with club_id, updated_at, and deleted_at', () async {
      final file = File(migrationPath);
      expect(await file.exists(), isTrue);
      final sql = await file.readAsString();

      const allTables = [
        'clubs',
        'user_profiles',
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
      for (final table in allTables) {
        expect(
          sql,
          contains('CREATE TABLE IF NOT EXISTS public.$table'),
          reason: 'Missing table public.$table',
        );
      }

      // Club tenant identifiers
      expect(sql, contains('slug text NOT NULL UNIQUE'));
      expect(sql, contains('join_code text NOT NULL UNIQUE'));

      // Composite tenant foreign keys prevent cross-club references
      expect(
        sql,
        contains('FOREIGN KEY (club_id, member_id) REFERENCES public.members (club_id, id)'),
      );
      expect(
        sql,
        contains('FOREIGN KEY (club_id, class_session_id) REFERENCES public.class_sessions (club_id, id)'),
      );
      expect(
        sql,
        contains('FOREIGN KEY (club_id, grade_id) REFERENCES public.grade_levels (club_id, id)'),
      );

      // Snapshot sync columns
      expect(sql, contains('updated_at timestamptz NOT NULL DEFAULT now()'));
      expect(sql, contains('deleted_at timestamptz'));
    });

    test('every domain table enables Row Level Security and enforces aal2 MFA for email/password sessions', () async {
      final sql = await File(migrationPath).readAsString();

      const rlsTables = [
        'clubs',
        'user_profiles',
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
      for (final table in rlsTables) {
        expect(
          sql,
          contains('ALTER TABLE public.$table ENABLE ROW LEVEL SECURITY;'),
          reason: 'RLS not enabled on public.$table',
        );
      }

      // MFA aal2 helper
      expect(sql, contains('CREATE OR REPLACE FUNCTION public.auth_satisfies_mfa()'));
      expect(sql, contains("'aal2'"));
      expect(sql, contains("'password'"));
      expect(sql, contains("'email'"));

      // Role & member access helpers + self-edit & last-admin triggers
      expect(sql, contains('CREATE OR REPLACE FUNCTION public.is_club_admin('));
      expect(sql, contains('CREATE OR REPLACE FUNCTION public.is_club_member('));
      expect(sql, contains('CREATE OR REPLACE FUNCTION public.has_member_access('));
      expect(sql, contains('prevent_removing_last_club_admin'));
      expect(sql, contains('enforce_member_self_edit_columns'));
    });

    test('private club-media Storage bucket and Storage RLS policies are configured', () async {
      final sql = await File(migrationPath).readAsString();
      expect(sql, contains("INSERT INTO storage.buckets"));
      expect(sql, contains("'club-media'"));
      expect(sql, contains('public.can_access_club_media(name)'));
      expect(sql, contains('public.can_admin_club_media(name)'));
      expect(sql, contains('ON storage.objects'));
    });

    test('SECURITY DEFINER RPCs harden search_path and restrict execution to authenticated role', () async {
      final sql = await File(migrationPath).readAsString();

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
          sql,
          contains('CREATE OR REPLACE FUNCTION public.$rpc('),
          reason: 'Missing RPC public.$rpc',
        );
        expect(
          sql,
          contains('REVOKE ALL ON FUNCTION public.$rpc('),
          reason: 'Missing REVOKE FROM PUBLIC on public.$rpc',
        );
        expect(
          sql,
          contains('GRANT EXECUTE ON FUNCTION public.$rpc('),
          reason: 'Missing GRANT EXECUTE TO authenticated on public.$rpc',
        );
      }

      expect(sql, contains("SET search_path = ''"));
      expect(sql, contains('SECURITY DEFINER'));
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

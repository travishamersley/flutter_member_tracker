import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Subfolder hosting bundle and server contracts (#8)', () {
    test('web/index.html sets Dojo Manager — Yoseikan Budo title and preserves FLUTTER_BASE_HREF', () async {
      final html = await File('web/index.html').readAsString();
      expect(html, contains(r'<base href="$FLUTTER_BASE_HREF">'));
      expect(html, contains('<title>Dojo Manager — Yoseikan Budo</title>'));
    });

    test('server/.htaccess disables parent rewrites and denies direct access to configs and SQL', () async {
      final htaccess = await File('server/.htaccess').readAsString();
      expect(htaccess, contains('RewriteEngine Off'));
      expect(htaccess, contains('dojo_config'));
      expect(htaccess, contains('Require all denied'));
    });

    test('server/api/auth.php checks out-of-webroot dojo_config.php before local config.php', () async {
      final authPhp = await File('server/api/auth.php').readAsString();
      expect(authPhp, contains('DOJO_CONFIG_PATH'));
      expect(authPhp, contains('dojo_config.php'));
    });

    test('scripts/build_web_bundle.sh exists and builds with configurable base-href defaulting to /dojo/', () async {
      final scriptFile = File('scripts/build_web_bundle.sh');
      expect(await scriptFile.exists(), isTrue);
      final script = await scriptFile.readAsString();
      expect(script, contains('--base-href'));
      expect(script, contains('/dojo/'));
      expect(script, contains('api'));
    });

    test('compose.yaml mounts /dojo/ web preview and PHP server', () async {
      final compose = await File('compose.yaml').readAsString();
      expect(compose, contains('dojo-server'));
      expect(compose, contains('dojo-web'));
    });
  });
}

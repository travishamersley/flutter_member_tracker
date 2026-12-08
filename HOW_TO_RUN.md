# How to Compile and Run Membership Tracker

This document provides instructions on how to run the local PHP + MySQL backend and compile/run the Membership Tracker Flutter application across Web, Desktop, and Android.

## Prerequisites

1. **Flutter SDK**: Ensure you have installed and set up the [Flutter SDK](https://docs.flutter.dev/get-started/install).
   - The project uses SDK version `>=3.10.8`.
   - Run `flutter doctor` to ensure your setup is complete.
2. **Docker / Podman Compose** (for running the backend locally):
   - Requires Docker with Compose v2 (`docker compose`) or Podman with `podman-compose`.
   - *(Note on Fedora / Ubuntu 24+ Python 3.12 hosts: legacy `docker-compose` v1 fails on Python 3.12 with `ModuleNotFoundError: No module named 'distutils'`. Install `docker-compose-plugin` or `podman-compose` instead.)*

## Running the Local Backend Server (PHP + MySQL)

A [compose.yaml](compose.yaml) stack is provided at the repository root. It mirrors production subfolder hosting alongside a public root website:
- **`db` (`mariadb:11`)**: Automatically creates the `dojo_tracker` database and imports [server/schema.sql](server/schema.sql) on first boot.
- **`web` ([server/Dockerfile](server/Dockerfile))**: Runs PHP 8.3 + Apache with `pdo_mysql`, serving a minimal public root placeholder at `http://localhost:8080/`, the built Flutter Web app at `http://localhost:8080/dojo/`, and the PHP backend at `http://localhost:8080/dojo/api/`.

### 1. Build the Web Bundle & Start the Server

First build the Flutter Web subfolder bundle (`build/web` and `dist/dojo/`), then start the containers:

```bash
./scripts/build_web_bundle.sh /dojo/
docker compose up --build -d
# Or, if using Podman with podman-compose:
podman-compose up --build -d
```

Verify the subfolder app and API respond once the database finishes initializing:

```bash
curl http://127.0.0.1:8080/dojo/api/oidc.php?action=providers
```

Then open **http://localhost:8080/dojo/** in your browser.

### 2. Local Configuration, Dev OIDC Simulator, & Default Admin Sign-In

Out of the box, [compose.yaml](compose.yaml) passes `DOJO_DB_DSN`, `DOJO_DB_USER`, and `DOJO_DB_PASS` into [server/config.example.php](server/config.example.php), and sets `DOJO_OIDC_DEV_MOCK=1` so the **Dev SSO Simulator** button is available locally without registering external OAuth credentials.

- **Default Admin Username:** `admin`
- **Default Admin Password:** `password`

> [!IMPORTANT]
> For production hosting, keep `DOJO_OIDC_DEV_MOCK` unset (`0`/disabled), and place your production config outside `public_html` as `dojo_config.php` (or inside your app folder as `config.php`—never committed to git) with strong DB credentials, Admin password hash, `oidc_state_secret`, and real OIDC credentials.

### 3. Configuring OIDC Providers for Hosted Subfolder Deployment

When deploying to a subfolder alongside your existing public website (for example `https://yoseikan.com.au/dojo/`):

1. Package the uploadable folder (this leaves your public root `index.html` untouched):
   ```bash
   ./scripts/build_web_bundle.sh /dojo/
   ```
   Upload `dist/dojo/` into `public_html/dojo/`. The included `.htaccess` isolates `/dojo/` and `/dojo/api/` from root CMS/WordPress rewrite rules and blocks direct HTTP access to config files and `.sql` schemas.
2. Register the following **Authorized Redirect / Callback URIs** with each OIDC provider:
   - **Google:** `https://yoseikan.com.au/dojo/api/oidc.php?action=callback&provider=google`
   - **Facebook:** `https://yoseikan.com.au/dojo/api/oidc.php?action=callback&provider=facebook`
   - **Apple** *(Sign in with Apple uses `form_post`)*: `https://yoseikan.com.au/dojo/api/oidc.php?action=callback&provider=apple`

### 4. Server URL on Native Clients

Web builds hosted at `/dojo/` resolve their relative `api/` endpoint automatically with no Server URL input. For native desktop/mobile clients connecting to your server:

| Client Platform | Local Compose URL | Production Hosted URL |
| :--- | :--- | :--- |
| **Linux / Windows / macOS Desktop / iOS Simulator** | `http://127.0.0.1:8080/dojo/api` | `https://yoseikan.com.au/dojo/api` |
| **Android Emulator** | `http://10.0.2.2:8080/dojo/api` | `https://yoseikan.com.au/dojo/api` |

### 5. Stopping & Resetting the Database

```bash
# Stop containers while preserving database data:
docker compose down

# Stop containers and wipe the database volume (re-runs schema.sql cleanly next start):
docker compose down -v

# View live Apache/PHP logs:
docker compose logs -f web
```

## Running the App in Development

For local development and testing, you can run the app directly via the command line or from an IDE like VS Code or Android Studio.

### 1. Fetch Dependencies

Before running the app for the first time, or whenever `pubspec.yaml` is updated, fetch the project's dependencies:

```bash
flutter pub get
```

### 2. Run the App

The main target for this app is the web. To launch the application in Chrome:

```bash
flutter run -d chrome
```

**Running in the Android Simulator (Emulator):**

If you want to run the app in an Android emulator:
1. List available emulators:
   ```bash
   flutter emulators
   ```
2. Launch the Android emulator (replace `<emulator_id>` with the ID from the listing):
   ```bash
   flutter emulators --launch <emulator_id>
   ```
3. Once the emulator is fully loaded, start the app:
   ```bash
   flutter run
   ```

**Running on a Physical Device via USB:**

If you want to run the app on a pchromehysical Android device:
1. Enable **Developer Options** and **USB Debugging** on your Android device (usually found in Settings > About phone > tap "Build number" 7 times).
2. Connect your device to your computer via USB.
3. If prompted on the device, tap "Allow USB debugging" to trust your computer.
4. Verify your device is connected and recognized by running:
   ```bash
   flutter devices
   ```
5. Run the app directly on the device (replace `<device_id>` with the device ID from the previous step):
   ```bash
   flutter run -d <device_id>
   ```

Alternatively, if you have multiple devices or emulators set up:

```bash
flutter run
```
And Flutter will prompt you to choose which device to run on.

*Note: If testing Google integration, make sure the local server port that Flutter uses for the web matches what you have set as an "Authorized JavaScript origin" in your Google Cloud platform credentials, or use a specific port:*
```bash
flutter run -d chrome --web-port=5000
```
Then, ensure `http://localhost:5000` is an authorized origin in Google Cloud console.

## Building for Production

When you are ready to deploy the application, you need to compile a release build.

### Building for the Web

To create a production release bundle for hosting on any web server or static CDN, run:

```bash
flutter build web
```

This will compile your Dart code to JavaScript and p lace the required assets inside the `build/web/` directory. You can then copy the contents of `build/web/` to your hosting provider.

### Building for Other Platforms

If you expand the app to other platforms (iOS, Android, Windows, macOS, Linux), you can build them using their respective sub-commands:

**Android APK:**

To build the APK, you can run the standard build command:
```bash
flutter build apk
```

> [!WARNING]
> **Data Loss Warning**: Do NOT use `flutter install` to deploy the app to your device if you want to keep your data. `flutter install` uninstalls the existing app first, which deletes all local data (since this is a local-first application). 

**Deploying to a Device (Preserving Data):**

*   **For Development**: Use `flutter run -d <device_id>`. This performs an in-place update with Hot Reload and preserves your local data.
*   **For Production/Release**: Use `adb` with the `-r` (replace) flag to install the APK you just built:
    ```bash
    adb install -r build/app/outputs/flutter-apk/app-release.apk
    ```

If you do not want to leave Developer Mode enabled on Windows (which is required by Flutter's Gradle plugin for symlink creation), you can use the provided PowerShell helper script. It automatically prompts for elevation, turns Developer Mode on, runs the build, and turns Developer Mode back off when finished:
```powershell
.\build_android.ps1
```


**iOS (Requires macOS):**
```bash
flutter build ios
```

For more details on Flutter's buildup and deployment steps, see the documentation at [flutter.dev/docs/deployment](https://docs.flutter.dev/deployment).
# PHP and MySQL Backend with Offline-First Native Sync

> _Superseded by [ADR-0003](0003-supabase-multi-tenant-architecture.md)._

The online backend uses PHP and MySQL because the club already pays for PHP/MySQL hosting. Domain entities are persisted in normalized relational MySQL tables rather than a single serialized JSON blob so concurrent updates do not overwrite the entire club state, and Consent Waiver media (signatures and photos) are stored as binary blobs (`LONGBLOB`) in MySQL to keep server-side persistence self-contained in the database while native apps continue caching media files on local storage. Native clients remain offline-first via a local Club Snapshot cache with background and manual synchronization, while the Flutter Web client reads and writes directly against the PHP JSON API.


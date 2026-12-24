# PHP-Brokered OIDC, Role-Based Access, and Offline Biometric Unlock

> _Superseded by [ADR-0003](0003-supabase-multi-tenant-architecture.md)._

Authentication is brokered by the PHP backend, which supports external OIDC identity providers alongside a bootstrap Default Admin account and issues bearer tokens to web and native clients. Authorization uses extensible named Roles (`Admin`, `Member`) rather than a boolean admin flag, paired with a many-to-many link between User Accounts and Members so a single login (such as a parent or guardian) can access multiple Members. Native clients persist the authenticated session token and cached User Account locally, gating offline app access behind device biometrics (`local_auth`) so instructors can unlock and run classes without internet connectivity.


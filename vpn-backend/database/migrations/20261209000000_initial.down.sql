-- Gormigrate runs the rollback and its version update in one transaction.
DROP TABLE vpn_sessions;
DROP TABLE log_entries;
DROP TABLE app_settings;
DROP TABLE app_routing;
DROP TABLE migration_flags;
DROP TABLE profiles;
PRAGMA user_version = 0;

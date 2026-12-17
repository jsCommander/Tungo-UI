# VPN Backend Rules

- Keep data contracts, storage, business logic and HTTP delivery in their owning layers.
- Use the public VPN library and keep application privilege IPC in this repository.
- Keep the backend unprivileged and database access exclusive to it.
- Migrate schema and legacy data transactionally.
- Return numeric error codes and publish confirmed VPN state.

## 1. Use only the public VPN library from Go code

Import `tungo/vpn`, not the core's `internal` packages. Keep VPN protocol, encryption, packet processing and native profile storage in Go/native code so the UI depends on application contracts rather than VPN internals.

## 2. Keep backend dependencies directed inward

Use the layer paths in the reference below. Models contain data contracts without defaults, validation or routing decisions. Services may depend on models and database; database must not depend on services. Neither layer depends on HTTP API or WebSocket. Reuse existing models instead of creating duplicates or catch-all `app/types` packages.

## 3. Separate HTTP coordination from WebSocket delivery

Keep routes, authorization and service coordination in `httpapi/`. Build public views from services without depending on platform implementations. The WebSocket handler delivers JSON events and does not call services or the database directly.

## 4. Use GORM for database operations

Keep SQL and persistence logic in `database/` rather than embedding queries in services or HTTP handlers. Keep private data out of SQL logging.

## 5. Change the schema with transactional Gormigrate migrations

Use immutable migration IDs, reject unknown IDs, and commit each schema change and its migration record in one transaction. Use versioned migrations instead of auto-syncing production tables from current models.

## 6. Import legacy JSON before constructing services

Preserve IDs and original files. Commit imported data and its completion marker together so a retry cannot partially repeat the import. Use legacy JSON as migration input only.

## 7. Keep the connection manager, HTTP server and database unprivileged

Only the unprivileged Go backend opens the database. Start the elevated desktop executable from `tunnel-process/` and keep Godot and the elevated process away from the database.

## 8. Keep the privilege-boundary protocol with the backend connection contract

The tunnel helper and backend share an application-specific protocol. Keep it here instead of moving it into the public VPN library.

## 9. Publish confirmed VPN state

Return the state confirmed by the backend through snapshots. Accepting a command does not by itself confirm connection, disconnection or cleanup.

## 10. Return only a numeric `code` in frontend-facing error objects

Return `{"code":501}`, with no error names, internal diagnostic details or user-facing text in the object. The frontend owns lookup and localization. Preserve published number assignments so users can match what they see with logs.

## Reference: Backend paths

| Path relative to `vpn-backend/` | Purpose |
| --- | --- |
| `models/` | Application data contracts |
| `database/` | SQLite, GORM and schema migrations |
| `services/` | Business logic for profiles, journal, routing, settings and vpnconnection |
| `httpapi/` | HTTP routes, authorization, public views and WebSocket delivery |
| `utils/` | Shared runtime file and backend instance lock |
| `tunnel-process/` | Elevated desktop entry point |

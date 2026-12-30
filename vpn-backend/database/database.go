// Package database owns SQLite, its schema and all persistent application data.
// Only the unprivileged backend opens the database.
package database

import (
	"context"
	"database/sql"
	"errors"
	"net/url"
	"os"
	"path/filepath"
	"time"

	"gorm.io/driver/sqlite"
	"gorm.io/gorm"
	"gorm.io/gorm/logger"
	_ "modernc.org/sqlite"
	"tungo-app/vpn-backend/models"
)

const Filename = "tungo.db"

type Database struct {
	db                *gorm.DB
	sql               *sql.DB
	read              *gorm.DB
	readPool          *sql.DB
	directory         string
	interruptedOnOpen bool
	recoveryProfileID string
}

func (d *Database) InterruptedOnOpen() bool { return d.interruptedOnOpen }

func (d *Database) RecoveryProfileOnOpen() string { return d.recoveryProfileID }

func Open(directory string) (*Database, error) {
	return OpenWithProgress(context.Background(), directory, nil)
}

// OpenWithProgress reports actual startup work before the journal is available.
func OpenWithProgress(ctx context.Context, directory string, progress func(string)) (*Database, error) {
	if progress != nil {
		progress("opening")
	}
	if !filepath.IsAbs(directory) {
		return nil, storageError()
	}
	if err := os.MkdirAll(directory, 0700); err != nil {
		return nil, storageError()
	}
	info, err := os.Lstat(directory)
	if err != nil || !info.IsDir() || info.Mode()&os.ModeSymlink != 0 {
		return nil, storageError()
	}
	if err := protectStorageDirectory(directory); err != nil {
		return nil, storageError()
	}
	path := filepath.Join(directory, Filename)
	// SQLite auxiliary files may contain the same secrets as the database.
	for _, name := range []string{path, path + "-wal", path + "-shm", path + "-journal"} {
		info, err := os.Lstat(name)
		if err == nil && (!info.Mode().IsRegular() || !privateProfileFile(info)) {
			return nil, models.NewError("storage", "database permissions must allow owner access only")
		}
		if err != nil && !errors.Is(err, os.ErrNotExist) {
			return nil, storageError()
		}
	}
	file, err := os.OpenFile(path, os.O_CREATE|os.O_RDWR, 0600)
	if err != nil {
		return nil, storageError()
	}
	if err := file.Close(); err != nil {
		return nil, storageError()
	}
	location := url.URL{Scheme: "file", Path: filepath.ToSlash(path)}
	// Keep the Windows drive letter in the URI path, not the host.
	if location.Path[0] != '/' {
		location.Path = "/" + location.Path
	}
	dsn := location.String() + "?_pragma=busy_timeout(1500)&_pragma=foreign_keys(1)"
	handle, err := sql.Open("sqlite", dsn)
	if err != nil {
		return nil, storageError()
	}
	handle.SetMaxOpenConns(1)
	handle.SetMaxIdleConns(1)
	orm, err := openORM(handle)
	if err != nil {
		handle.Close()
		return nil, storageError()
	}
	db := &Database{db: orm, sql: handle, directory: directory}
	if err := db.initialize(ctx, progress); err != nil {
		handle.Close()
		return nil, err
	}
	// Migrations and write transactions stay on the single writer. Independent
	// snapshots let the viewer read while exports and report collection run.
	readPool, err := sql.Open("sqlite", dsn+"&mode=ro&_pragma=query_only(1)")
	if err != nil {
		handle.Close()
		return nil, storageError()
	}
	readPool.SetMaxOpenConns(4)
	db.readPool = readPool
	db.read, err = openORM(readPool)
	if err != nil {
		db.Close()
		return nil, storageError()
	}
	return db, nil
}

func openORM(handle *sql.DB) (*gorm.DB, error) {
	// Use the existing modernc connection, not the dialector's default CGo driver.
	// SQL errors are mapped to application errors at the storage boundary; do not
	// let the ORM's default query logger print configurations or private keys.
	return gorm.Open(sqlite.New(sqlite.Config{DriverName: "sqlite", Conn: handle}), &gorm.Config{
		Logger:                 logger.Discard,
		SkipDefaultTransaction: true,
	})
}

func (d *Database) Close() error { return errors.Join(d.readPool.Close(), d.sql.Close()) }

func operation() (context.Context, context.CancelFunc) {
	return context.WithTimeout(context.Background(), 2*time.Second)
}

func storageError() error {
	return models.NewError("storage", "could not read or write app data")
}

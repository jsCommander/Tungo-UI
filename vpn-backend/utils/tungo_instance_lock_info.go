package utils

import (
	"encoding/json"
	"os"
	"path/filepath"
)

// TungoInstanceLockInfo contains the connection details published by the lock
// holder. The file is private to the local user. Send Token only as a bearer header.
type TungoInstanceLockInfo struct {
	Endpoint string `json:"endpoint"`
	Token    string `json:"token"`
}

// WriteTungoInstanceLockInfo requires the instance lock until cleanup.
func WriteTungoInstanceLockInfo(root string, instance TungoInstanceLockInfo) (func(), error) {
	data, err := json.Marshal(instance)
	if err != nil {
		return nil, err
	}
	file, err := os.CreateTemp(root, "tungo-instance-lock-*.json")
	if err != nil {
		return nil, err
	}
	defer os.Remove(file.Name())
	if err = file.Chmod(0600); err == nil {
		_, err = file.Write(data)
	}
	closeErr := file.Close()
	if err != nil {
		return nil, err
	}
	if closeErr != nil {
		return nil, closeErr
	}
	path := filepath.Join(root, "tungo-instance-lock.json")
	// Windows cannot rename over an existing file. Readers retry discovery
	// during this brief gap; the lock prevents another writer.
	if err = os.Remove(path); err != nil && !os.IsNotExist(err) {
		return nil, err
	}
	if err = os.Rename(file.Name(), path); err != nil {
		return nil, err
	}
	return func() { _ = os.Remove(path) }, nil
}

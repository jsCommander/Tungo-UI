package websocket

import (
	"encoding/json"
	"os"
	"path/filepath"
)

// PublishConnection requires LockInstance until its cleanup function is called.
func PublishConnection(root string, manifest Manifest) (func(), error) {
	data, err := json.Marshal(manifest)
	if err != nil {
		return nil, err
	}
	file, err := os.CreateTemp(root, "runtime-*.json")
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
	path := filepath.Join(root, "runtime.json")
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

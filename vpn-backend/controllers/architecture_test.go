package controllers_test

import (
	"go/parser"
	"go/token"
	"io/fs"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
)

// Keep the layer boundary executable: moving files alone is not sufficient.
func TestBackendLayerDependencies(t *testing.T) {
	allowed := map[string][]string{
		"models":      {"models"},
		"database":    {"models", "database"},
		"services":    {"models", "database", "services"},
		"controllers": {"models", "database", "services", "controllers"},
		"websocket":   {"models", "controllers", "websocket"},
	}
	const prefix = "tungo-app/vpn-backend/"
	for layer, dependencies := range allowed {
		err := filepath.WalkDir(filepath.Join("..", layer), func(path string, entry fs.DirEntry, walkErr error) error {
			if walkErr != nil {
				return walkErr
			}
			if entry.IsDir() || !strings.HasSuffix(path, ".go") || strings.HasSuffix(path, "_test.go") {
				return nil
			}
			file, err := parser.ParseFile(token.NewFileSet(), path, nil, parser.ImportsOnly)
			if err != nil {
				return err
			}
			for _, spec := range file.Imports {
				importPath, err := strconv.Unquote(spec.Path.Value)
				if err != nil {
					return err
				}
				if strings.HasPrefix(importPath, "tungo-app/platforms/") {
					t.Errorf("%s: backend layer cannot import a concrete platform: %s", path, importPath)
				}
				if layer != "database" && (importPath == "database/sql" ||
					strings.HasPrefix(importPath, "gorm.io/") ||
					strings.HasPrefix(importPath, "modernc.org/sqlite") ||
					strings.HasPrefix(importPath, "github.com/go-gormigrate/")) {
					t.Errorf("%s: database dependencies belong to database/: %s", path, importPath)
				}
				if !strings.HasPrefix(importPath, prefix) {
					continue
				}
				dependency := strings.Split(strings.TrimPrefix(importPath, prefix), "/")[0]
				found := false
				for _, permitted := range dependencies {
					found = found || dependency == permitted
				}
				if !found {
					t.Errorf("%s: %s cannot import %s", path, layer, importPath)
				}
			}
			return nil
		})
		if err != nil {
			t.Fatal(err)
		}
	}
}

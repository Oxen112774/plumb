// Package plumb's root file exposes the embedded demo fixture.
//
// It lives at the module root on purpose: //go:embed cannot reach parent
// directories, and the fixture lives at testdata/demo under the module root,
// so the embedding file has to be at or above it. Keeping a library package
// at the root alongside cmd/plumb is the standard layout for this.
package plumb

import (
	"embed"
	"io/fs"
	"os"
	"path/filepath"
)

//go:embed testdata/demo
var demoFS embed.FS

// DemoRoots materializes the embedded demo fixture into a temp directory and
// returns the cur and prev roots plus a cleanup func.
//
// It lets a standalone binary show a full real report on any platform with
// `plumb -demo`: no /proc required, no fixture to download separately. The
// temp tree holds regular files only — the fixture stores symlink targets as
// file contents, which probe.Root.ReadLink already understands, so no real
// symlinks are needed (and none can be created by an unprivileged Windows
// process anyway).
func DemoRoots() (cur, prev string, cleanup func(), err error) {
	dir, err := os.MkdirTemp("", "plumb-demo-*")
	if err != nil {
		return "", "", nil, err
	}
	cleanup = func() { _ = os.RemoveAll(dir) }

	sub, err := fs.Sub(demoFS, "testdata/demo")
	if err != nil {
		cleanup()
		return "", "", nil, err
	}
	if err := copyTree(dir, sub); err != nil {
		cleanup()
		return "", "", nil, err
	}
	return filepath.Join(dir, "cur"), filepath.Join(dir, "prev"), cleanup, nil
}

// copyTree writes an embedded fs tree onto the real filesystem.
func copyTree(dst string, src fs.FS) error {
	return fs.WalkDir(src, ".", func(path string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		target := filepath.Join(dst, filepath.FromSlash(path))
		if d.IsDir() {
			return os.MkdirAll(target, 0o755)
		}
		data, err := fs.ReadFile(src, path)
		if err != nil {
			return err
		}
		return os.WriteFile(target, data, 0o644)
	})
}

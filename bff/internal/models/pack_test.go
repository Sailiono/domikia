package models

import (
	"archive/zip"
	"bytes"
	"errors"
	"os"
	"testing"
)

func buildTestZip(t *testing.T, entries map[string]string) []byte {
	t.Helper()
	var buf bytes.Buffer
	zw := zip.NewWriter(&buf)
	for name, content := range entries {
		w, err := zw.Create(name)
		if err != nil {
			t.Fatalf("create zip entry %s: %v", name, err)
		}
		if _, err := w.Write([]byte(content)); err != nil {
			t.Fatalf("write zip entry %s: %v", name, err)
		}
	}
	if err := zw.Close(); err != nil {
		t.Fatalf("close zip: %v", err)
	}
	return buf.Bytes()
}

func TestImportResolveAndDeleteModelPack(t *testing.T) {
	reg, err := NewRegistry(t.TempDir())
	if err != nil {
		t.Fatalf("new registry: %v", err)
	}
	rawZip := buildTestZip(t, map[string]string{
		"generic-ev/model.json": `{
			"schemaVersion": 1,
			"id": "generic-ev",
			"name": "Generic EV",
			"version": "1.0.0",
			"category": "mobility",
			"preview": "preview.png",
			"formats": {
				"glb": "model.glb",
				"usdz": "model.usdz"
			}
		}`,
		"generic-ev/model.glb":   "GLB_BYTES",
		"generic-ev/model.usdz":  "USDZ_BYTES",
		"generic-ev/preview.png": "PNG_BYTES",
	})

	summary, err := reg.ImportZip(rawZip)
	if err != nil {
		t.Fatalf("import zip: %v", err)
	}
	if summary.ID != "generic-ev" || len(summary.AvailablePlatforms) != 3 {
		t.Fatalf("unexpected summary: %+v", summary)
	}
	if summary.AssetSize["glb"] != int64(len("GLB_BYTES")) || len(summary.AssetSHA256["glb"]) != 64 || len(summary.AssetSHA256["usdz"]) != 64 {
		t.Fatalf("expected asset size and sha256 digests, got size=%+v sha=%+v", summary.AssetSize, summary.AssetSHA256)
	}

	glbPath, glbMime, etag1, err := reg.ResolveAsset("generic-ev", "harmony", "")
	if err != nil {
		t.Fatalf("resolve harmony asset: %v", err)
	}
	if glbMime != "model/gltf-binary" || etag1 == "" {
		t.Fatalf("unexpected glb metadata: mime=%s etag=%s", glbMime, etag1)
	}
	if got, _ := os.ReadFile(glbPath); string(got) != "GLB_BYTES" {
		t.Fatalf("unexpected glb content: %q", string(got))
	}

	usdzPath, usdzMime, _, err := reg.ResolveAsset("generic-ev", "ios", "")
	if err != nil {
		t.Fatalf("resolve ios asset: %v", err)
	}
	if usdzMime != "model/vnd.usdz+zip" {
		t.Fatalf("unexpected usdz mime: %s", usdzMime)
	}
	if got, _ := os.ReadFile(usdzPath); string(got) != "USDZ_BYTES" {
		t.Fatalf("unexpected usdz content: %q", string(got))
	}

	prevPath, _, _, err := reg.ResolveAsset("generic-ev", "", "preview")
	if err != nil {
		t.Fatalf("resolve preview: %v", err)
	}
	if got, _ := os.ReadFile(prevPath); string(got) != "PNG_BYTES" {
		t.Fatalf("unexpected preview content: %q", string(got))
	}

	list, err := reg.List()
	if err != nil || len(list) != 1 {
		t.Fatalf("list packs failed: len=%d err=%v", len(list), err)
	}

	if err := reg.Delete("generic-ev"); err != nil {
		t.Fatalf("delete pack: %v", err)
	}
	if _, err := reg.Get("generic-ev"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("expected ErrNotFound after delete, got %v", err)
	}
}

func TestImportZipRejectsTraversalAndScripts(t *testing.T) {
	reg, err := NewRegistry(t.TempDir())
	if err != nil {
		t.Fatalf("new registry: %v", err)
	}

	badTraversal := buildTestZip(t, map[string]string{
		"model.json":  `{"schemaVersion":1,"id":"bad-pack","name":"Bad","version":"1","formats":{"glb":"../evil.glb"}}`,
		"../evil.glb": "x",
	})
	if _, err := reg.ImportZip(badTraversal); !errors.Is(err, ErrInvalidPack) {
		t.Fatalf("expected ErrInvalidPack for path traversal, got %v", err)
	}

	badScript := buildTestZip(t, map[string]string{
		"model.json": `{"schemaVersion":1,"id":"bad-script","name":"Bad","version":"1","formats":{"glb":"model.glb"}}`,
		"model.glb":  "ok",
		"run.sh":     "#!/bin/sh",
	})
	if _, err := reg.ImportZip(badScript); !errors.Is(err, ErrInvalidPack) {
		t.Fatalf("expected ErrInvalidPack for script file, got %v", err)
	}

	nonCanonical := buildTestZip(t, map[string]string{
		"./model.json": `{"schemaVersion":1,"id":"bad-alias","name":"Bad","version":"1","formats":{"glb":"model.glb"}}`,
		"model.glb":    "ok",
	})
	if _, err := reg.ImportZip(nonCanonical); !errors.Is(err, ErrInvalidPack) {
		t.Fatalf("expected ErrInvalidPack for noncanonical entry, got %v", err)
	}
}

func TestUpdateDoesNotDeleteSiblingBakPackAndRecoversBackup(t *testing.T) {
	dir := t.TempDir()
	reg, err := NewRegistry(dir)
	if err != nil {
		t.Fatalf("new registry: %v", err)
	}

	bakPack := buildTestZip(t, map[string]string{
		"model.json": `{"schemaVersion":1,"id":"foo.bak","name":"FooBak","version":"1.0.0","formats":{"glb":"m.glb"}}`,
		"m.glb":      "BAK_GLB",
	})
	if _, err := reg.ImportZip(bakPack); err != nil {
		t.Fatalf("import foo.bak: %v", err)
	}

	fooV1 := buildTestZip(t, map[string]string{
		"model.json": `{"schemaVersion":1,"id":"foo","name":"Foo","version":"1.0.0","formats":{"glb":"m.glb"}}`,
		"m.glb":      "FOO_V1",
	})
	if _, err := reg.ImportZip(fooV1); err != nil {
		t.Fatalf("import foo v1: %v", err)
	}

	fooV2 := buildTestZip(t, map[string]string{
		"model.json": `{"schemaVersion":1,"id":"foo","name":"Foo","version":"2.0.0","formats":{"glb":"m.glb"}}`,
		"m.glb":      "FOO_V2",
	})
	if _, err := reg.ImportZip(fooV2); err != nil {
		t.Fatalf("update foo v2: %v", err)
	}

	if _, err := reg.Get("foo.bak"); err != nil {
		t.Fatalf("expected foo.bak sibling pack to remain intact, got %v", err)
	}

	// Simulate interrupted rename: move foo -> .backup-12345 and re-open registry
	if err := os.Rename(dir+"/foo", dir+"/.backup-12345"); err != nil {
		t.Fatalf("simulate backup dir: %v", err)
	}
	reg2, err := NewRegistry(dir)
	if err != nil {
		t.Fatalf("reopen registry: %v", err)
	}
	got, err := reg2.Get("foo")
	if err != nil || got.Version != "2.0.0" {
		t.Fatalf("expected interrupted backup restored for foo v2, got %+v err=%v", got, err)
	}

	// Verify relative registry path ("./models") normalizes cleanly for safeJoin.
	oldWD, _ := os.Getwd()
	tmpWD := t.TempDir()
	if err := os.Chdir(tmpWD); err == nil {
		defer func() { _ = os.Chdir(oldWD) }()
		relReg, err := NewRegistry("./models")
		if err != nil {
			t.Fatalf("new relative registry: %v", err)
		}
		if _, err := relReg.ImportZip(fooV1); err != nil {
			t.Fatalf("import under relative ./models failed: %v", err)
		}
	}
}

package models

import (
	"archive/zip"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"mime"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
)

const (
	MaxZipBytes      = 64 << 20
	maxTotalBytes    = 96 << 20
	maxEntryBytes    = 64 << 20
	maxZipEntries    = 64
	manifestFileName = "model.json"
)

var (
	ErrNotFound    = errors.New("model pack not found")
	ErrInvalidPack = errors.New("invalid model pack")
	ErrNoFormat    = errors.New("requested platform format unavailable")

	idPattern   = regexp.MustCompile(`^[a-z0-9][a-z0-9._-]{1,63}$`)
	allowedExts = map[string]bool{
		".glb":  true,
		".usdz": true,
		".png":  true,
		".jpg":  true,
		".jpeg": true,
		".webp": true,
		".json": true,
	}
)

type Formats struct {
	GLB  string `json:"glb,omitempty"`
	USDZ string `json:"usdz,omitempty"`
}

type Camera struct {
	HeroYawDeg   float64 `json:"heroYawDeg,omitempty"`
	HeroPitchDeg float64 `json:"heroPitchDeg,omitempty"`
	HeroDistM    float64 `json:"heroDistM,omitempty"`
	TopYawDeg    float64 `json:"topYawDeg,omitempty"`
	TopPitchDeg  float64 `json:"topPitchDeg,omitempty"`
	TopDistM     float64 `json:"topDistM,omitempty"`
	TargetYM     float64 `json:"targetYM,omitempty"`
}

type Bounds struct {
	LengthM float64 `json:"lengthM,omitempty"`
	WidthM  float64 `json:"widthM,omitempty"`
	HeightM float64 `json:"heightM,omitempty"`
}

type Stage struct {
	AutoFloor         bool `json:"autoFloor,omitempty"`
	AutoSentryRing    bool `json:"autoSentryRing,omitempty"`
	AutoContactShadow bool `json:"autoContactShadow,omitempty"`
}

// Manifest describes a cross-platform Domikia 3D Model Pack.
type Manifest struct {
	SchemaVersion int               `json:"schemaVersion"`
	ID            string            `json:"id"`
	Name          string            `json:"name"`
	Version       string            `json:"version"`
	Category      string            `json:"category,omitempty"`
	Author        string            `json:"author,omitempty"`
	License       string            `json:"license,omitempty"`
	Preview       string            `json:"preview,omitempty"`
	Formats       Formats           `json:"formats"`
	Camera        *Camera           `json:"camera,omitempty"`
	Bounds        *Bounds           `json:"bounds,omitempty"`
	Stage         *Stage            `json:"stage,omitempty"`
	Parts         map[string]string `json:"parts,omitempty"`
}

// PackSummary exposes pack metadata and platform-neutral download paths.
type PackSummary struct {
	Manifest
	AvailablePlatforms []string          `json:"availablePlatforms"`
	AssetPath          string            `json:"assetPath"`
	PreviewPath        string            `json:"previewPath,omitempty"`
	AssetSHA256        map[string]string `json:"assetSha256,omitempty"`
	AssetSize          map[string]int64  `json:"assetSize,omitempty"`
}

// Registry manages installed cross-platform 3D model packs on disk.
type Registry struct {
	dir string
}

func NewRegistry(dir string) (*Registry, error) {
	dir = filepath.Clean(strings.TrimSpace(dir))
	if dir == "" || dir == "." {
		return nil, errors.New("models dir is required")
	}
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return nil, fmt.Errorf("create models dir: %w", err)
	}
	reg := &Registry{dir: dir}
	reg.recoverInterruptedOps()
	return reg, nil
}

func (r *Registry) recoverInterruptedOps() {
	entries, err := os.ReadDir(r.dir)
	if err != nil {
		return
	}
	for _, entry := range entries {
		if !entry.IsDir() {
			continue
		}
		name := entry.Name()
		full := filepath.Join(r.dir, name)
		if strings.HasPrefix(name, ".stage-") {
			_ = os.RemoveAll(full)
			continue
		}
		if !strings.HasPrefix(name, ".backup-") {
			continue
		}
		raw, err := os.ReadFile(filepath.Join(full, manifestFileName))
		if err != nil {
			_ = os.RemoveAll(full)
			continue
		}
		m, err := parseAndValidateManifest(raw)
		if err != nil {
			_ = os.RemoveAll(full)
			continue
		}
		liveDir, err := r.packDir(m.ID)
		if err != nil {
			_ = os.RemoveAll(full)
			continue
		}
		if _, err := os.Stat(liveDir); errors.Is(err, os.ErrNotExist) {
			_ = os.Rename(full, liveDir)
			continue
		}
		_ = os.RemoveAll(full)
	}
}

func (r *Registry) List() ([]PackSummary, error) {
	entries, err := os.ReadDir(r.dir)
	if err != nil {
		return nil, err
	}
	out := make([]PackSummary, 0, len(entries))
	for _, entry := range entries {
		if !entry.IsDir() || !idPattern.MatchString(entry.Name()) {
			continue
		}
		summary, err := r.Get(entry.Name())
		if err != nil {
			continue
		}
		out = append(out, summary)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].ID < out[j].ID })
	return out, nil
}

func (r *Registry) Get(id string) (PackSummary, error) {
	packDir, err := r.packDir(id)
	if err != nil {
		return PackSummary{}, err
	}
	raw, err := os.ReadFile(filepath.Join(packDir, manifestFileName))
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return PackSummary{}, ErrNotFound
		}
		return PackSummary{}, err
	}
	m, err := parseAndValidateManifest(raw)
	if err != nil {
		return PackSummary{}, err
	}
	if m.ID != id {
		return PackSummary{}, fmt.Errorf("%w: directory id %q mismatches manifest id %q", ErrInvalidPack, id, m.ID)
	}
	platforms := make([]string, 0, 3)
	assetSHA := make(map[string]string, 2)
	assetSize := make(map[string]int64, 2)
	if m.Formats.GLB != "" {
		sumHex, sz, err := fileSHA256AndSize(packDir, m.Formats.GLB)
		if err != nil {
			return PackSummary{}, fmt.Errorf("%w: unreadable glb asset: %v", ErrInvalidPack, err)
		}
		platforms = append(platforms, "harmony", "web")
		assetSHA["glb"] = sumHex
		assetSize["glb"] = sz
	}
	if m.Formats.USDZ != "" {
		sumHex, sz, err := fileSHA256AndSize(packDir, m.Formats.USDZ)
		if err != nil {
			return PackSummary{}, fmt.Errorf("%w: unreadable usdz asset: %v", ErrInvalidPack, err)
		}
		platforms = append(platforms, "ios")
		assetSHA["usdz"] = sumHex
		assetSize["usdz"] = sz
	}
	summary := PackSummary{
		Manifest:           m,
		AvailablePlatforms: platforms,
		AssetPath:          "/v1/models/" + m.ID + "/asset",
		AssetSHA256:        assetSHA,
		AssetSize:          assetSize,
	}
	if m.Preview != "" {
		summary.PreviewPath = "/v1/models/" + m.ID + "/asset?kind=preview"
	}
	return summary, nil
}

func fileSHA256AndSize(packDir, relPath string) (string, int64, error) {
	absPath, err := safeJoin(packDir, relPath)
	if err != nil {
		return "", 0, err
	}
	f, err := os.Open(absPath)
	if err != nil {
		return "", 0, err
	}
	defer f.Close()
	h := sha256.New()
	n, err := io.Copy(h, f)
	if err != nil {
		return "", 0, err
	}
	return hex.EncodeToString(h.Sum(nil)), n, nil
}

// ResolveAsset maps a unified model pack ID and client platform to the matching local file.
func (r *Registry) ResolveAsset(id, platform, kind string) (string, string, string, error) {
	summary, err := r.Get(id)
	if err != nil {
		return "", "", "", err
	}
	packDir, _ := r.packDir(id)

	relPath := ""
	contentType := ""
	switch {
	case kind == "preview":
		relPath = summary.Preview
	case strings.EqualFold(platform, "ios"):
		relPath = summary.Formats.USDZ
		contentType = "model/vnd.usdz+zip"
	case strings.EqualFold(platform, "harmony"), strings.EqualFold(platform, "web"), platform == "":
		relPath = summary.Formats.GLB
		contentType = "model/gltf-binary"
	default:
		return "", "", "", ErrNoFormat
	}
	if relPath == "" {
		return "", "", "", ErrNoFormat
	}
	absPath, err := safeJoin(packDir, relPath)
	if err != nil {
		return "", "", "", err
	}
	info, err := os.Stat(absPath)
	if err != nil || info.IsDir() {
		return "", "", "", ErrNoFormat
	}
	if contentType == "" {
		contentType = mime.TypeByExtension(strings.ToLower(filepath.Ext(absPath)))
		if contentType == "" {
			contentType = "application/octet-stream"
		}
	}
	sum := sha256.Sum256([]byte(fmt.Sprintf("%s:%s:%d:%d", summary.Version, relPath, info.Size(), info.ModTime().UnixNano())))
	return absPath, contentType, `"` + hex.EncodeToString(sum[:12]) + `"`, nil
}

// ImportZip validates and installs a zipped 3D Model Pack atomically with bounded disk streaming.
func (r *Registry) ImportZip(zipBytes []byte) (PackSummary, error) {
	if len(zipBytes) == 0 || len(zipBytes) > MaxZipBytes {
		return PackSummary{}, fmt.Errorf("%w: zip payload empty or exceeds limit", ErrInvalidPack)
	}
	zr, err := zip.NewReader(bytesReaderAt(zipBytes), int64(len(zipBytes)))
	if err != nil {
		return PackSummary{}, fmt.Errorf("%w: invalid zip: %v", ErrInvalidPack, err)
	}
	if len(zr.File) == 0 || len(zr.File) > maxZipEntries {
		return PackSummary{}, fmt.Errorf("%w: entry count out of range", ErrInvalidPack)
	}

	stageDir, err := os.MkdirTemp(r.dir, ".stage-*")
	if err != nil {
		return PackSummary{}, err
	}
	defer os.RemoveAll(stageDir)

	prefix := detectCommonRootPrefix(zr.File)
	seen := make(map[string]bool, len(zr.File))
	var totalBytes int64
	for _, f := range zr.File {
		if f.FileInfo().IsDir() || (f.Mode()&os.ModeSymlink) != 0 {
			continue
		}
		rawName := filepath.ToSlash(f.Name)
		if strings.HasPrefix(rawName, "__MACOSX/") {
			continue
		}
		rel := strings.TrimPrefix(rawName, prefix)
		if rel == "" {
			continue
		}
		if !isCanonicalSafeRelPath(rel) {
			return PackSummary{}, fmt.Errorf("%w: unsafe or noncanonical entry path %q", ErrInvalidPack, f.Name)
		}
		if seen[rel] {
			return PackSummary{}, fmt.Errorf("%w: duplicate entry %q", ErrInvalidPack, rel)
		}
		seen[rel] = true
		if !allowedExts[strings.ToLower(filepath.Ext(rel))] {
			return PackSummary{}, fmt.Errorf("%w: disallowed file type %q", ErrInvalidPack, rel)
		}
		if f.UncompressedSize64 > maxEntryBytes {
			return PackSummary{}, fmt.Errorf("%w: entry %q too large", ErrInvalidPack, rel)
		}
		dst, err := safeJoin(stageDir, rel)
		if err != nil {
			return PackSummary{}, err
		}
		if err := os.MkdirAll(filepath.Dir(dst), 0o755); err != nil {
			return PackSummary{}, err
		}
		written, err := copyZipEntryBounded(f, dst, maxEntryBytes, maxTotalBytes-totalBytes)
		if err != nil {
			return PackSummary{}, err
		}
		totalBytes += written
	}

	manifestPath, err := safeJoin(stageDir, manifestFileName)
	if err != nil {
		return PackSummary{}, err
	}
	if info, err := os.Stat(manifestPath); err != nil {
		return PackSummary{}, fmt.Errorf("%w: missing %s", ErrInvalidPack, manifestFileName)
	} else if info.Size() > 64*1024 {
		return PackSummary{}, fmt.Errorf("%w: %s exceeds 64KiB limit", ErrInvalidPack, manifestFileName)
	}
	rawManifest, err := os.ReadFile(manifestPath)
	if err != nil {
		return PackSummary{}, fmt.Errorf("%w: missing %s", ErrInvalidPack, manifestFileName)
	}
	m, err := parseAndValidateManifest(rawManifest)
	if err != nil {
		return PackSummary{}, err
	}
	for _, required := range []string{m.Formats.GLB, m.Formats.USDZ, m.Preview} {
		if required == "" {
			continue
		}
		p, err := safeJoin(stageDir, required)
		if err != nil {
			return PackSummary{}, err
		}
		info, err := os.Stat(p)
		if err != nil || info.IsDir() {
			return PackSummary{}, fmt.Errorf("%w: referenced asset %q missing in archive", ErrInvalidPack, required)
		}
	}

	targetDir, err := r.packDir(m.ID)
	if err != nil {
		return PackSummary{}, err
	}
	backupDir := ""
	if _, err := os.Stat(targetDir); err == nil {
		backupParent, err := os.MkdirTemp(r.dir, ".backup-*")
		if err != nil {
			return PackSummary{}, err
		}
		_ = os.RemoveAll(backupParent)
		backupDir = backupParent
		if err := os.Rename(targetDir, backupDir); err != nil {
			return PackSummary{}, err
		}
	}
	if err := os.Rename(stageDir, targetDir); err != nil {
		if backupDir != "" {
			_ = os.Rename(backupDir, targetDir)
		}
		return PackSummary{}, err
	}
	if backupDir != "" {
		_ = os.RemoveAll(backupDir)
	}
	return r.Get(m.ID)
}

func (r *Registry) Delete(id string) error {
	targetDir, err := r.packDir(id)
	if err != nil {
		return err
	}
	if _, err := os.Stat(targetDir); errors.Is(err, os.ErrNotExist) {
		return ErrNotFound
	}
	return os.RemoveAll(targetDir)
}

func (r *Registry) packDir(id string) (string, error) {
	if !idPattern.MatchString(id) {
		return "", fmt.Errorf("%w: invalid pack id", ErrInvalidPack)
	}
	return filepath.Join(r.dir, id), nil
}

func parseAndValidateManifest(raw []byte) (Manifest, error) {
	var m Manifest
	if err := json.Unmarshal(raw, &m); err != nil {
		return Manifest{}, fmt.Errorf("%w: invalid manifest json: %v", ErrInvalidPack, err)
	}
	if m.SchemaVersion != 1 {
		return Manifest{}, fmt.Errorf("%w: unsupported schemaVersion %d", ErrInvalidPack, m.SchemaVersion)
	}
	if !idPattern.MatchString(m.ID) || strings.TrimSpace(m.Name) == "" || strings.TrimSpace(m.Version) == "" {
		return Manifest{}, fmt.Errorf("%w: id, name, and version are required", ErrInvalidPack)
	}
	if m.Formats.GLB == "" && m.Formats.USDZ == "" {
		return Manifest{}, fmt.Errorf("%w: at least one of formats.glb or formats.usdz is required", ErrInvalidPack)
	}
	for _, rel := range []string{m.Formats.GLB, m.Formats.USDZ, m.Preview} {
		if rel != "" && !isCanonicalSafeRelPath(rel) {
			return Manifest{}, fmt.Errorf("%w: unsafe asset path %q", ErrInvalidPack, rel)
		}
	}
	return m, nil
}

func isCanonicalSafeRelPath(rel string) bool {
	if rel == "" || strings.HasPrefix(rel, "/") || strings.Contains(rel, `\`) {
		return false
	}
	clean := filepath.ToSlash(filepath.Clean(rel))
	return clean == rel && clean != "." && clean != ".." && !strings.HasPrefix(clean, "../")
}

func safeJoin(base, rel string) (string, error) {
	if !isCanonicalSafeRelPath(rel) {
		return "", fmt.Errorf("%w: unsafe path %q", ErrInvalidPack, rel)
	}
	cleanBase := filepath.Clean(base)
	full := filepath.Join(cleanBase, filepath.FromSlash(rel))
	if full != cleanBase && !strings.HasPrefix(full, cleanBase+string(filepath.Separator)) {
		return "", fmt.Errorf("%w: path escapes base dir", ErrInvalidPack)
	}
	return full, nil
}

func copyZipEntryBounded(f *zip.File, dst string, entryLimit, remainingTotal int64) (int64, error) {
	limit := entryLimit
	if remainingTotal < limit {
		limit = remainingTotal
	}
	if limit < 0 {
		return 0, fmt.Errorf("%w: total uncompressed size exceeds limit", ErrInvalidPack)
	}
	rc, err := f.Open()
	if err != nil {
		return 0, fmt.Errorf("%w: open entry %q: %v", ErrInvalidPack, f.Name, err)
	}
	defer rc.Close()

	out, err := os.OpenFile(dst, os.O_CREATE|os.O_WRONLY|os.O_TRUNC, 0o644)
	if err != nil {
		return 0, err
	}
	n, copyErr := io.Copy(out, io.LimitReader(rc, limit+1))
	closeErr := out.Close()
	if copyErr != nil {
		return 0, fmt.Errorf("%w: read entry %q failed", ErrInvalidPack, f.Name)
	}
	if closeErr != nil {
		return 0, closeErr
	}
	if n > limit {
		return 0, fmt.Errorf("%w: archive exceeds size limit", ErrInvalidPack)
	}
	return n, nil
}

func bytesReaderAt(b []byte) *bytesReader {
	return &bytesReader{b: b}
}

type bytesReader struct {
	b []byte
}

func (r *bytesReader) ReadAt(p []byte, off int64) (int, error) {
	if off < 0 || off >= int64(len(r.b)) {
		return 0, io.EOF
	}
	n := copy(p, r.b[off:])
	if n < len(p) {
		return n, io.EOF
	}
	return n, nil
}

func detectCommonRootPrefix(files []*zip.File) string {
	candidate := ""
	for _, f := range files {
		if f.FileInfo().IsDir() {
			continue
		}
		p := filepath.ToSlash(f.Name)
		if strings.HasPrefix(p, "__MACOSX/") {
			continue
		}
		if p == manifestFileName {
			return ""
		}
		if strings.HasSuffix(p, "/"+manifestFileName) && strings.Count(p, "/") == 1 {
			dir := strings.TrimSuffix(p, "/"+manifestFileName)
			if dir == "" || dir == "." || dir == ".." {
				return ""
			}
			candidate = dir + "/"
		}
	}
	if candidate == "" {
		return ""
	}
	for _, f := range files {
		if f.FileInfo().IsDir() {
			continue
		}
		p := filepath.ToSlash(f.Name)
		if strings.HasPrefix(p, "__MACOSX/") {
			continue
		}
		if !strings.HasPrefix(p, candidate) {
			return ""
		}
	}
	return candidate
}

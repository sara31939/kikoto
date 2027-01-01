package httpapi

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"github.com/yexca/kikoto/backend/internal/localfs"
	"net/http"
	"slices"
	"strings"

	"github.com/yexca/kikoto/backend/internal/library"
)

type registrationSelection struct {
	WorkID   int64    `json:"workId"`
	FolderID int64    `json:"folderId"`
	Code     string   `json:"code"`
	Root     string   `json:"root"`
	WorkIDs  []int64  `json:"workIds"`
	Codes    []string `json:"codes"`
	Confirm  bool     `json:"confirm"`
}

// Preview and removal resolve the same selection. A changed folder or edition
// set invalidates the confirmation. No filesystem job is created.
func (s *Server) workRegistration(w http.ResponseWriter, r *http.Request) {
	actor, ok := s.requirePermissions(w, r, "downloads:manage", "sources:write")
	if !ok {
		return
	}
	var req registrationSelection
	remove := r.PathValue("operation") == "remove"
	if (!remove && r.PathValue("operation") != "preview") || json.NewDecoder(http.MaxBytesReader(w, r.Body, 65536)).Decode(&req) != nil || req.WorkID <= 0 || req.FolderID <= 0 || req.Code == "" || req.Root == "" || remove && !req.Confirm {
		writeAPIError(w, http.StatusBadRequest, "invalid_request", "a valid selection and confirmation are required", false)
		return
	}
	ctx := r.Context()
	tx, err := beginTxWithDatabaseBusyRetry(ctx, s.db)
	if err != nil {
		writeError(w, err)
		return
	}
	defer func() { _ = tx.Rollback() }()
	conflict := func() {
		writeAPIError(w, http.StatusConflict, "registration_changed", "check the selected work, folders and editions", false)
	}
	family, err := resolveUnlinkedWorkFamily(ctx, tx, req.WorkID)
	if errors.Is(err, sql.ErrNoRows) {
		conflict()
		return
	}
	if err != nil {
		writeError(w, err)
		return
	}
	folder, err := library.RegistrationFolder(ctx, tx, family.WorkIDs, req.WorkID, req.FolderID)
	if errors.Is(err, sql.ErrNoRows) {
		conflict()
		return
	}
	if err != nil {
		writeError(w, err)
		return
	}
	if folder.Code != req.Code || folder.Root != req.Root || !slices.Contains(family.WorkIDs, family.CanonicalWorkID) {
		conflict()
		return
	}
	if !remove {
		req.WorkIDs, req.Codes, req.Confirm = family.WorkIDs, family.Codes, false
		writeJSON(w, http.StatusOK, req)
		return
	}
	if !slices.Equal(req.WorkIDs, family.WorkIDs) || !slices.Equal(req.Codes, family.Codes) {
		conflict()
		return
	}
	if err = library.SetScanExclusion(ctx, tx, folder, true); err != nil {
		writeError(w, err)
		return
	}
	result, err := deleteWorkFamiliesTx(ctx, tx, []unlinkedWorkFamily{family}, nil)
	if err != nil {
		writeError(w, err)
		return
	}
	if err = insertUnlinkedWorkDeleteAudit(ctx, tx, actor.ID, result, false, "work_registration.remove"); err != nil {
		writeError(w, err)
		return
	}
	if err = tx.Commit(); err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) scanExclusions(w http.ResponseWriter, r *http.Request) {
	if _, ok := s.requirePermissions(w, r, "downloads:manage", "sources:write"); !ok {
		return
	}
	ctx := r.Context()
	if r.Method == http.MethodGet {
		items, err := library.ScanExclusions(ctx, s.db)
		if err != nil {
			writeError(w, err)
			return
		}
		writeJSON(w, http.StatusOK, items)
		return
	}
	var item library.ScanExclusion
	if json.NewDecoder(http.MaxBytesReader(w, r.Body, 16384)).Decode(&item) != nil || item.SourceID <= 0 || item.Root == "" || item.Code == "" {
		writeAPIError(w, http.StatusBadRequest, "invalid_request", "invalid scan exclusion", false)
		return
	}
	tx, err := beginTxWithDatabaseBusyRetry(ctx, s.db)
	if err != nil {
		writeError(w, err)
		return
	}
	defer func() { _ = tx.Rollback() }()
	if err = library.SetScanExclusion(ctx, tx, item, false); err != nil {
		writeError(w, err)
		return
	}
	if err = tx.Commit(); err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

// Read exclusions in the same transaction as the scan writes so a scan
// already in progress cannot resurrect a registration removed meanwhile.
func includedScanFolders(ctx context.Context, tx *sql.Tx, sourceID int64, folders []localfs.WorkFolder) ([]localfs.WorkFolder, error) {
	exclusions, err := library.ScanExclusions(ctx, tx)
	if err != nil || len(exclusions) == 0 {
		return folders, err
	}
	skip := make(map[library.ScanExclusion]bool, len(exclusions))
	for _, item := range exclusions {
		skip[item] = true
	}
	return slices.DeleteFunc(slices.Clone(folders), func(f localfs.WorkFolder) bool {
		return skip[library.ScanExclusion{SourceID: sourceID, Code: strings.ToUpper(f.Code), Root: normalizeFolderRootPath(f.RelPath)}]
	}), nil
}

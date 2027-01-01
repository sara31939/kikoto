package library

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"slices"
	"strings"
)

// A local scan exclusion belongs to the folder, not the deleted work ID.
// Renaming the folder or putting a different work there permits discovery.
type ScanExclusion struct {
	SourceID int64  `json:"sourceId"`
	Code     string `json:"code"`
	Root     string `json:"root"`
}

type exclusionReader interface {
	QueryRowContext(context.Context, string, ...any) *sql.Row
}

func ScanExclusions(ctx context.Context, db exclusionReader) ([]ScanExclusion, error) {
	var raw string
	var items []ScanExclusion
	err := db.QueryRowContext(ctx, "SELECT value_json FROM app_setting WHERE key='local_scan_exclusions'").Scan(&raw)
	if errors.Is(err, sql.ErrNoRows) {
		return []ScanExclusion{}, nil
	}
	if err != nil {
		return nil, err
	}
	if err = json.Unmarshal([]byte(raw), &items); err != nil {
		return nil, err
	}
	return items, nil
}

func SetScanExclusion(ctx context.Context, tx *sql.Tx, item ScanExclusion, excluded bool) error {
	items, err := ScanExclusions(ctx, tx)
	if err != nil {
		return err
	}
	i := slices.Index(items, item)
	if excluded && i < 0 {
		items = append(items, item)
	} else if !excluded && i >= 0 {
		items = slices.Delete(items, i, i+1)
	} else {
		return nil
	}
	data, err := json.Marshal(items)
	if err != nil {
		return err
	}
	_, err = tx.ExecContext(ctx, `INSERT INTO app_setting(key,value_json) VALUES ('local_scan_exclusions',?)
        ON CONFLICT(key) DO UPDATE SET value_json=excluded.value_json,updated_at=CURRENT_TIMESTAMP`, string(data))
	return err
}

// Require exactly one active folder for the entire edition family. Never
// detach a second folder, a pending cleanup, or an independent local copy.
func RegistrationFolder(ctx context.Context, tx *sql.Tx, workIDs []int64, workID, folderID int64) (ScanExclusion, error) {
	var item ScanExclusion
	ids, err := json.Marshal(workIDs)
	if err != nil {
		return item, err
	}
	err = tx.QueryRowContext(ctx, `
        WITH family AS (SELECT value FROM json_each(?))
        SELECT f.file_source_id,w.primary_code,f.root_path
        FROM work_folder_location f JOIN work w ON w.id=f.work_id
        WHERE f.id=? AND f.work_id=? AND f.state='active' AND f.cleanup_run_id IS NULL
        AND f.work_id IN family
        AND NOT EXISTS (SELECT 1 FROM work_folder_location other
            WHERE other.work_id IN family AND other.id<>f.id)
        AND NOT EXISTS (SELECT 1 FROM work_source_presence p
            WHERE p.work_id IN family AND p.presence_type='local' AND p.availability='available'
            AND (p.work_id<>f.work_id OR p.file_source_id<>f.file_source_id OR p.source_url<>f.root_path))
        AND NOT EXISTS (SELECT 1 FROM media_file_location l JOIN media_item m ON m.id=l.media_item_id
            WHERE m.work_id IN family AND l.availability='available'
            AND (l.location_type='cache' OR (l.location_type='local' AND
                (m.work_id<>f.work_id OR l.file_source_id<>f.file_source_id OR instr(l.path,f.root_path||'/')<>1))))
    `, string(ids), folderID, workID).Scan(&item.SourceID, &item.Code, &item.Root)
	item.Code = strings.ToUpper(item.Code)
	return item, err
}

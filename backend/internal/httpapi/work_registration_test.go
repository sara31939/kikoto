package httpapi

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/yexca/kikoto/backend/internal/config"
	"github.com/yexca/kikoto/backend/internal/library"
	"github.com/yexca/kikoto/backend/internal/localfs"
)

func TestWorkRegistration(t *testing.T) {
	db := openMigratedTestDB(t)
	insertUnlinkedMaintenanceUser(t, db, 1)
	root := t.TempDir()
	path := filepath.Join(root, "RJ00000004", "track.mp3")
	if err := os.MkdirAll(filepath.Dir(path), 0755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte("synthetic media"), 0444); err != nil {
		t.Fatal(err)
	}
	if err := os.Chmod(filepath.Dir(path), 0555); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.Chmod(filepath.Dir(path), 0755) })
	exec := func(sql string) {
		t.Helper()
		if _, err := db.Exec(sql); err != nil {
			t.Fatal(err)
		}
	}
	exec(`
        INSERT INTO work (id,primary_code,title) VALUES (121,'RJ00000004','Original'),(122,'RJ00000005','Translation'),(123,'RJ00000006','Other');
        INSERT INTO logical_work(id,canonical_work_id,canonical_code) VALUES(21,121,'RJ00000004');
        INSERT INTO work_edition(work_id,logical_work_id,primary_code,base_code,is_canonical) VALUES
          (121,21,'RJ00000004','RJ00000004',1),(122,21,'RJ00000005','RJ00000004',0);
        INSERT INTO file_source(id,code,display_name,source_type) VALUES(21,'test_local','Test local','local_folder');
        INSERT INTO work_folder_location(id,work_id,file_source_id,root_path,role,state,is_primary)
          VALUES(41,121,21,'RJ00000004','external','active',1);
        INSERT INTO work_source_presence(work_id,file_source_id,presence_type,availability,source_url)
          VALUES(121,21,'local','available','RJ00000004');
        INSERT INTO media_item(id,work_id,kind,title) VALUES (211,121,'audio','track.mp3');
        INSERT INTO media_file_location(media_item_id,file_source_id,location_type,path,availability)
          VALUES(211,21,'local','RJ00000004/track.mp3','available');
    `)
	server := NewServer(db, config.Config{DataRoot: root})
	selection := registrationSelection{WorkID: 121, FolderID: 41, Code: "RJ00000004", Root: "RJ00000004"}
	call := func(op string, status int, permissions ...string) {
		t.Helper()
		raw, err := json.Marshal(selection)
		if err != nil {
			t.Fatal(err)
		}
		req := httptest.NewRequest(http.MethodPost, "/api/maintenance/work-registration/"+op, strings.NewReader(string(raw)))
		req.SetPathValue("operation", op)
		if permissions == nil {
			permissions = []string{"downloads:manage", "sources:write"}
		}
		req = req.WithContext(context.WithValue(req.Context(), currentUserKey, currentUser{ID: 1, Permissions: permissions}))
		res := httptest.NewRecorder()
		server.workRegistration(res, req)
		if res.Code != status {
			t.Fatalf("%s: %d %s", op, res.Code, res.Body.String())
		}
		if op == "preview" && status == 200 {
			if err := json.Unmarshal(res.Body.Bytes(), &selection); err != nil {
				t.Fatal(err)
			}
		}
	}
	call("preview", 200)
	if len(selection.Codes) != 2 {
		t.Fatal("missing editions")
	}
	call("remove", 400)
	selection.Confirm = true
	call("remove", 403, "downloads:manage")
	call("remove", 403, "sources:write")
	selection.Codes[1] = "RJ00000006"
	call("remove", 409)
	selection.Codes[1] = "RJ00000005"
	exec(`INSERT INTO work_folder_location(id,work_id,file_source_id,root_path,role,state,is_primary)
          VALUES(42,122,21,'RJ00000005','external','active',1)`)
	call("remove", 409)
	exec("DELETE FROM work_folder_location WHERE id=42")
	assertUnlinkedMaintenanceCount(t, db, "SELECT count(*) FROM work WHERE id IN (121,122,123)", 3)
	call("remove", 200)
	call("remove", 409)
	assertUnlinkedMaintenanceCount(t, db, "SELECT count(*) FROM work WHERE id IN (121,122)", 0)
	assertUnlinkedMaintenanceCount(t, db, "SELECT count(*) FROM work WHERE id=123", 1)
	assertUnlinkedMaintenanceCount(t, db, "SELECT count(*) FROM audit_log WHERE action='work_registration.remove' AND json_extract(detail_json,'$.media_files_deleted')=0", 1)
	if data, err := os.ReadFile(path); err != nil || string(data) != "synthetic media" {
		t.Fatal("media changed")
	}
	ctx := context.Background()
	folders := []localfs.WorkFolder{{Code: "RJ00000004", RelPath: "RJ00000004"}}
	kept, err := server.persistLocalScanFolderBatch(ctx, 21, folders, &localScanPersistState{}, map[string]bool{})
	if err != nil || len(kept) != 0 {
		t.Fatalf("excluded folder was scanned: %v", err)
	}
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = tx.Rollback() }()
	items, err := library.ScanExclusions(ctx, tx)
	if err != nil || len(items) != 1 {
		t.Fatalf("exclusions: %v %v", items, err)
	}
	if err = library.SetScanExclusion(ctx, tx, items[0], false); err != nil {
		t.Fatal(err)
	}
	kept, err = includedScanFolders(ctx, tx, 21, folders)
	if err != nil || len(kept) != 1 {
		t.Fatalf("restore: %v", err)
	}
}

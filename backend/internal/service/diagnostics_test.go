package service

import (
	"bytes"
	"encoding/json"
	"log/slog"
	"strings"
	"testing"
	"time"

	"pampunk.studio/tiktok/internal/tiktok"
)

const progressPath = postPath + "/progress"
const retryReport = `{"event":"retry","confirmed_bytes":0,"retries":1,"http_status":503}`

func TestProgressIsAuthenticatedAndAdvisory(t *testing.T) {
	f := newFixture(t)
	bearer, _ := f.login()
	f.call("POST", progressPath, "", retryReport, 401)
	f.call("POST", progressPath, bearer, retryReport, 404)
	f.call("POST", "/v1/posts", bearer, postBody, 200)
	original := f.provider.grant.OpenID
	f.provider.grant.OpenID = "another-account"
	other, _ := f.login()
	f.call("POST", progressPath, other, retryReport, 404)
	f.provider.grant.OpenID = original
	f.call("POST", "/v1/posts/short/progress", bearer, retryReport, 400)
	for _, body := range []string{
		`{"event":"progress"}`,
		`{"event":"progress","retries":-1}`,
		`{"event":"progress","retries":99999}`,
		`{"event":"completed","retries":0,"confirmed_bytes":-1}`,
		`{"event":"progress","retries":0,"confirmed_bytes":4000000001}`,
		`{"event":"retry","retries":1,"http_status":99}`,
		`{"event":"retry","retries":1,"http_status":600}`,
		`{"event":"interrupted","retries":1,"transport_error":"secret"}`,
		`{"event":"progress","retries":0,"caption":"secret"}`,
		`{"event":"sensitive data","retries":0}`,
	} {
		f.call("POST", progressPath, bearer, body, 400)
	}
	// Even when TikTok credentials need refreshing, diagnostics use only
	// the desktop session and never change what a later status poll sees.
	f.now = f.now.Add(2 * time.Hour)
	for _, event := range []string{"progress", "retry", "completed", "interrupted"} {
		f.call("POST", progressPath, bearer, `{"event":"`+event+`","retries":1}`, 200)
	}
	if f.provider.refreshes != 0 || f.provider.polls != 0 || len(f.provider.posts) != 1 {
		t.Fatal("a diagnostic event contacted TikTok")
	}
	if got := f.call("GET", postPath, bearer, "", 200); got["status"] != "PROCESSING_UPLOAD" {
		t.Fatal("a diagnostic event affected publication")
	}
	f.now = f.now.Add(24 * time.Hour)
	f.call("POST", progressPath, bearer, retryReport, 401)
}

func TestUploadLogCorrelatesEventsWithoutIdentifiers(t *testing.T) {
	f := newFixture(t)
	var log bytes.Buffer
	f.api.logger = slog.New(slog.NewJSONHandler(&log, nil))
	bearer, account := f.login()
	f.call("POST", "/v1/posts", bearer, postBody, 200)
	f.call("POST", progressPath, bearer, retryReport, 200)
	f.now = f.now.Add(5 * time.Second)
	f.call("POST", progressPath, bearer, `{"event":"progress","confirmed_bytes":45678,"retries":1}`, 200)
	f.call("POST", progressPath, bearer, `{"event":"interrupted","retries":1,"transport_error":"upload_timeout"}`, 200)
	f.provider.statusErr = &tiktok.Error{Code: "upstream_unavailable", HTTPStatus: 502}
	f.call("GET", postPath, bearer, "", 502)
	f.provider.statusErr = nil
	f.provider.result = tiktok.Result{Status: "FAILED", FailReason: "internal", UploadedBytes: new(int64(45678))}
	f.call("GET", postPath, bearer, "", 200)

	for _, secret := range []string{bearer, account, attemptID, "private-owner-id", "provider-id",
		"fake-access-value", "fake-refresh-value", "signed-test-token", "Private caption", "Authorization"} {
		if strings.Contains(log.String(), secret) {
			t.Fatal("the upload log disclosed sensitive data")
		}
	}
	var correlation string
	events := map[string]map[string]any{}
	for _, line := range bytes.Split(bytes.TrimSpace(log.Bytes()), []byte("\n")) {
		var entry map[string]any
		if err := json.Unmarshal(line, &entry); err != nil {
			t.Fatal(err)
		}
		if correlation == "" {
			correlation, _ = entry["attempt"].(string)
		}
		if correlation == "" || entry["attempt"] != correlation {
			t.Fatal("events cannot be correlated")
		}
		event, _ := entry["event"].(string)
		events[event] = entry
	}
	if events["init"]["video_size"] != float64(45678) || events["init"]["chunk_count"] != float64(1) ||
		events["retry"]["retries"] != float64(1) || events["retry"]["http_status"] != float64(503) ||
		events["retry"]["confirmed_bytes"] != float64(0) || events["progress"]["confirmed_bytes"] != float64(45678) ||
		events["progress"]["observed_at"] != f.now.UTC().Format(time.RFC3339Nano) ||
		events["interrupted"]["transport_error"] != "upload_timeout" ||
		events["status_error"]["http_status"] != float64(502) || events["status_error"]["error"] != "upstream_unavailable" ||
		events["status"]["status"] != "FAILED" || events["status"]["fail_reason"] != "internal" ||
		events["status"]["uploaded_bytes"] != float64(45678) {
		t.Fatalf("incomplete upload diagnostics: %v", events)
	}
}

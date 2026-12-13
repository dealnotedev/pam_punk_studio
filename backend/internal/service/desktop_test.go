package service

import (
	"context"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"testing"
	"time"
)

// Opt in on workstations with both toolchains. The real Flutter client talks
// to the real Go server. Only TikTok itself is substituted on each side.
func TestDesktopContract(t *testing.T) {
	if os.Getenv("PAM_TEST_DESKTOP") != "1" {
		t.Skip("set PAM_TEST_DESKTOP=1 to run Flutter against the Go API")
	}
	f := newFixture(t)
	f.provider.result.Status = "PUBLISH_COMPLETE"
	server := httptest.NewServer(f.api)
	defer server.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	defer cancel()
	cmd := exec.CommandContext(ctx, "flutter", "test", "--no-pub", "--reporter", "expanded",
		"--dart-define=PAM_TEST_GO_ORIGIN="+server.URL,
		"--plain-name", "Desktop API contract", "test/tiktok_client_test.dart")
	cmd.Dir = filepath.Join("..", "..", "..")
	out, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("Flutter test: %v\n%s", err, out)
	}
	server.Close()
	p := f.provider
	if p.starts != 2 || p.size != 64_000_001 || p.post.Title != "A clip" || p.post.PrivacyLevel != "SELF_ONLY" ||
		!p.post.BrandOrganicToggle || p.post.DisableComment || !p.post.DisableDuet ||
		!p.post.DisableStitch || p.polls != 2 || p.revoked != p.grant.AccessToken {
		t.Fatal("unexpected desktop request sequence")
	}
}

package service

import (
	"context"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"testing"
	"time"
)

// Opt in on workstations with both toolchains. The real Flutter client talks
// to the real Go server. Only TikTok itself is substituted on each side.
func TestDesktopContract(t *testing.T) {
	if os.Getenv("PAM_TEST_DESKTOP") != "1" {
		t.Skip("set PAM_TEST_DESKTOP=1 to run Flutter against the Go API")
	}
	t.Run("private", func(t *testing.T) { testDesktopContract(t, false) })
	t.Run("audited", func(t *testing.T) { testDesktopContract(t, true) })
}

func testDesktopContract(t *testing.T, audited bool) {
	f := newFixtureWithAudit(t, audited)
	f.provider.grant.Scope += ",video.upload"
	audience := "SELF_ONLY"
	if audited {
		audience = "PUBLIC_TO_EVERYONE"
		f.provider.creator.PrivacyLevelOptions = []string{audience, "MUTUAL_FOLLOW_FRIENDS", "SELF_ONLY"}
	}
	f.provider.result.Status = "PUBLISH_COMPLETE"
	server := httptest.NewServer(f.api)
	defer server.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	defer cancel()
	cmd := exec.CommandContext(ctx, "flutter", "test", "--no-pub", "--reporter", "expanded",
		"--dart-define=PAM_TEST_GO_ORIGIN="+server.URL,
		"--dart-define=PAM_TEST_AUDITED="+strconv.FormatBool(audited),
		"--plain-name", "Desktop API contract", "test/tiktok_client_test.dart")
	cmd.Dir = filepath.Join("..", "..", "..")
	out, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("Flutter test: %v\n%s", err, out)
	}
	server.Close()
	p := f.provider
	if len(p.posts) != 2 || p.size != 64_000_001 || p.drafts != 1 || p.draftSize != 5 ||
		p.polls != 3 || p.revoked != p.grant.AccessToken {
		t.Fatal("unexpected desktop request sequence")
	}
	for _, post := range p.posts {
		if post.Title != "A clip" || post.PrivacyLevel != audience || post.BrandContentToggle != audited ||
			!post.BrandOrganicToggle || post.DisableComment || !post.DisableDuet || !post.DisableStitch {
			t.Fatal("desktop post settings changed in transit")
		}
	}
}
